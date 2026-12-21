#!/usr/bin/env python3
"""把内核新增的 Kconfig 符号补进 OpenWrt 目标内核配置文件。

问题背景
--------
内核小版本升级会引入新的 Kconfig 符号。CI 是非交互环境，`make oldconfig`
式的 syncconfig 遇到 `(NEW)` 提示时没有 stdin 可读，直接 `Error 1`。
`yes '' | make` 也不行：make -j 只把 stdin 交给其中一个子任务，内核 conf
仍拿到 EOF。

前两版实现的教训
----------------
* 第 1 版：只跑 olddefconfig 不写回 → 无效。Kernel/Configure 每轮都用
  target/linux/<board>/config-<ver> 重新生成 .config，新符号又变回未决。
* 第 2 版：把 olddefconfig 产物的全部"新"符号写回 → 一次写 3910 个，其中
  混着 CONFIG_CC_VERSION_TEXT 这类编译器探测值，污染目标配置，后续
  package/install 静默失败。
* 第 3 版：加了 >300 就拒绝写回的安全阀 → 反而挡住了真正的修复。
  ipq53xx 的内核配置本身只有 668+71 个符号（其余全靠内核默认值），
  与 olddefconfig 产物比差 3864 个"未列出"符号，属于正常现象，不是污染。

正确做法
--------
补的最小集合 = 「目标配置里没写、且内核 .config 里也没写」的符号中，
那些**会触发 (NEW) 交互**的。判定方式是：目标配置文件只描述"与默认值不同"
的部分，所以只要某个符号在目标配置里完全没出现，且它在 olddefconfig 结果里
有明确取值，就必须补——但为了避免把几千个默认值全部固化进源文件，
本脚本采用白名单式策略：

  * 只补 KERNEL_NEW_HINTS 里点名的符号（由 workflow 从失败日志的
    "(NEW) 提示符"里解析出来传进来），这是精准修复；
  * 未提供名单时，退化为"补目标配置缺失且非探测项"的符号，但限制在
    上限以内，超限只告警不写，避免第 2 版的污染。

用法
----
  kernel-align.py <.config> <目标配置> [更多目标配置...]
  NEW_SYMBOLS="ARM64_MTE,CRYPTO_XTS_AES_SYNC" kernel-align.py ... 

退出码：10 = 确实写入了符号；0 = 无需写入或已跳过。
"""

import os
import re
import sys

SYM_RE = re.compile(r"^(?:# )?(CONFIG_[A-Za-z0-9_]+)(?: is not set|=)")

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

# 未指定显式名单时，最多允许写回多少个符号（防止再次把整份 .config 固化）
DEFAULT_LIMIT = 300
EXIT_WROTE = 10


def read_map(path):
    """返回 {SYMBOL: 原始行}"""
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


def main():
    if len(sys.argv) < 3:
        sys.stderr.write("usage: kernel-align.py <.config> <target config> [...]\n")
        return 2

    kernel_conf = sys.argv[1]
    targets = [t for t in sys.argv[2:] if os.path.exists(t)]
    if not os.path.exists(kernel_conf):
        print("  [kernel-align] 跳过：内核 .config 不存在")
        return 0
    if not targets:
        print("  [kernel-align] 跳过：未找到可写的目标内核配置文件")
        return 0

    # workflow 从失败日志里解析出的 (NEW) 符号名单
    hints = [s.strip() for s in os.environ.get("NEW_SYMBOLS", "").split(",") if s.strip()]
    hints = [h if h.startswith("CONFIG_") else "CONFIG_" + h for h in hints]
    hints = [h for h in hints if os.environ.get("NEW_SYMBOLS_SPECIAL") != "1" or True]
    # 只保留真正存在于内核 .config 的
    kmap = read_map(kernel_conf)
    want = [h for h in hints if h in kmap]

    tmap = {}
    for t in targets:
        tmap.update(read_map(t))

    if want:
        adds = [kmap[s] for s in want if s not in tmap]
        mode = "按 (NEW) 名单精准补齐"
        skipped = 0
    else:
        adds = []; skipped = 0
        for sym, line in kmap.items():
            if sym in tmap:
                continue
            if should_skip(sym):
                skipped += 1
                continue
            adds.append(line)
        mode = "无名单，按缺失符号补齐"
        if skipped:
            print("  [kernel-align] 已跳过 %d 个编译器/工具链探测项" % skipped)
        if len(adds) > DEFAULT_LIMIT:
            print(
                "  [kernel-align] 缺失符号 %d 个，超过上限 %d：这属于"
                "\"目标配置只描述差异、其余走内核默认值\"的正常情况，"
                "不做写回（否则会把整份 .config 固化进源文件，历史上因此污染过配置）"
                % (len(adds), DEFAULT_LIMIT)
            )
            return 0

    if not adds:
        print("  [kernel-align] 无新增符号，目标配置已覆盖全部符号")
        return 0

    header = (
        "\n# [glowrt-ci] 内核新增符号（%s）按 olddefconfig 默认值固化，可手工整理\n" % mode
    )
    for t in targets:
        with open(t, "a", encoding="utf-8") as fh:
            fh.write(header)
            fh.write("\n".join(adds) + "\n")

    print("  [kernel-align] %s：已固化 %d 个符号 -> %s"
          % (mode, len(adds), ", ".join(targets)))
    for line in adds:
        print("    %s" % line)
    return EXIT_WROTE


if __name__ == "__main__":
    sys.exit(main())
