#!/usr/bin/env python3
"""把内核新增的 Kconfig 符号补进 OpenWrt 目标内核配置文件。

问题
----
内核小版本升级会引入新的 Kconfig 符号。CI 非交互，syncconfig 遇到
`(NEW)` 提示时没有 stdin 可读，直接 `Error 1`。`yes '' | make` 也不行：
make -j 只把 stdin 交给其中一个子任务，内核 conf 仍拿到 EOF。

踩过的坑（每一版都留在这里，避免再走回头路）
--------------------------------------------
1. 只跑 olddefconfig 不回写 → 无效。Kernel/Configure 每轮都用
   target/linux/<board>/config-<ver> 重新生成 .config，新符号又变回未决。
2. 把 olddefconfig 产物的"目标配置未列出"符号全写回 → 一次 3910 个，
   混进 CONFIG_CC_VERSION_TEXT 这类编译器探测值，污染目标配置，
   后续 package/install 静默失败。
3. 加"超过 300 就拒绝"的安全阀 → 把真修复也挡掉了（run 50751423290）：
   ipq53xx 内核有 3900+ 符号，目标配置只列 668+71 个差异项是正常设计，
   差值恒为三千多，安全阀永远触发，等于永久放弃修复。
4. 从 build.log 解析 "(NAME) [...] (NEW)" → 也没用（run 50776417638）：
   并行编译时这些提示被 make 的 -O 目标缓冲吞掉，build.log 里查不到；
   它们只出现在失败后 `make -j1 V=s` 复现的尾部，而那时补配置已经做过了。

本版做法：不猜、不看日志，直接做差集
----------------------------------
在跑 olddefconfig **之前**先把内核 .config 的符号快照存下来，跑完再比：
olddefconfig 新引入的符号，就是 syncconfig 之前无法确定、必须显式写出的
那批。对每个这样的符号取 olddefconfig 的结果写进目标配置文件。

这样得到的集合极小（实测 ipq53xx 就是 ARM64_MTE 一个），既不会漏，
也不会把几千个"本就走默认值"的符号固化进源文件。

用法
----
  kernel-align.py --snapshot <.config>            # olddefconfig 之前调用
  kernel-align.py <.config> <目标配置> [...]       # olddefconfig 之后调用

退出码：10 = 确实写入了符号；0 = 无需写入。
"""

import os
import re
import sys

SYM_RE = re.compile(r"^(?:# )?(CONFIG_[A-Za-z0-9_]+)(?: is not set|=)")
SNAP_SUFFIX = ".glowrt-snapshot"

# 编译器/链接器/工具链探测项：由当前构建环境实测得出，写进源配置文件会在
# 换编译器后自相矛盾，必须排除。
SKIP_PREFIXES = (
    "CONFIG_CC_",
    "CONFIG_GCC_",
    "CONFIG_CLANG_",
    "CONFIG_AS_",
    "CONFIG_LD_",
    "CONFIG_LLD_",
    "CONFIG_RUSTC_",
    "CONFIG_PAHOLE_",
    "CONFIG_TOOLS_SUPPORT_",
    "CONFIG_LOCALVERSION",
    "CONFIG_HEADER_ARCH",
)

EXIT_WROTE = 10


def read_map(path):
    out = {}
    if not os.path.exists(path):
        return out
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.rstrip("\n")
            m = SYM_RE.match(line)
            if m:
                out[m.group(1)] = line
    return out


def should_skip(sym):
    return any(sym.startswith(p) for p in SKIP_PREFIXES)


def do_snapshot(conf):
    snap = conf + SNAP_SUFFIX
    if os.path.exists(conf):
        with open(conf, encoding="utf-8", errors="replace") as fh, \
             open(snap, "w", encoding="utf-8") as out:
            out.writelines(fh.readlines())
        print("  [kernel-align] 已记录 olddefconfig 前的符号快照: %d 个"
              % len(read_map(snap)))
    else:
        print("  [kernel-align] 跳过快照：内核 .config 不存在")
    return 0


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--snapshot":
        return do_snapshot(sys.argv[2])
    if len(sys.argv) < 3:
        sys.stderr.write(
            "usage: kernel-align.py <.config> <target config> [...]\n"
            "       kernel-align.py --snapshot <.config>\n"
        )
        return 2

    kernel_conf = sys.argv[1]
    targets = [t for t in sys.argv[2:] if os.path.exists(t)]
    if not os.path.exists(kernel_conf):
        print("  [kernel-align] 跳过：内核 .config 不存在")
        return 0
    if not targets:
        print("  [kernel-align] 跳过：未找到可写的目标内核配置文件")
        return 0

    after = read_map(kernel_conf)
    snap_path = kernel_conf + SNAP_SUFFIX
    before = read_map(snap_path)

    if before:
        # 只有 olddefconfig 新引入的符号才可能是 (NEW) 的根因
        new_syms = [s for s in after if s not in before]
        candidates = [after[s] for s in new_syms if not should_skip(s)]
        skipped = sum(1 for s in new_syms if should_skip(s))
        reason = "olddefconfig 新引入的符号"
        if skipped:
            print("  [kernel-align] 已跳过 %d 个编译器/工具链探测项" % skipped)
    else:
        print("  [kernel-align] 警告：无符号快照，退化为补目标配置缺失项（限 300 个）")
        tmap_all = {}
        for t in targets:
            tmap_all.update(read_map(t))
        candidates = [v for s, v in after.items()
                      if s not in tmap_all and not should_skip(s)]
        reason = "目标配置缺失的符号"
        if len(candidates) > 300:
            print("  [kernel-align] 缺失 %d 个符号，超过上限 300，判定为"
                  "\"目标配置只描述差异\"的正常情况，不做写回" % len(candidates))
            return 0

    tmap = {}
    for t in targets:
        tmap.update(read_map(t))
    adds = []
    for line in candidates:
        m = SYM_RE.match(line)
        if not m or m.group(1) in tmap:
            continue
        adds.append(line)

    if not adds:
        print("  [kernel-align] 无需要补齐的符号（%s 为空或已覆盖）" % reason)
        return 0

    header = "\n# [glowrt-ci] 内核新增符号（%s）按 olddefconfig 结果固化，可手工整理\n" % reason
    for t in targets:
        with open(t, "a", encoding="utf-8") as fh:
            fh.write(header)
            fh.write("\n".join(adds) + "\n")

    print("  [kernel-align] %s：已固化 %d 个符号 -> %s"
          % (reason, len(adds), ", ".join(targets)))
    for line in adds:
        print("    %s" % line)
    return EXIT_WROTE


if __name__ == "__main__":
    sys.exit(main())
