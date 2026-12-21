#!/usr/bin/env python3
"""把内核 olddefconfig 产生的新符号补进 OpenWrt 目标内核配置文件。

背景：内核小版本升级会新增 Kconfig 符号。CI 非交互 syncconfig 遇到 (NEW) 提示
没有 stdin 可读，直接 `Error 1`；`yes '' | make` 也不可靠（make -j 只把 stdin
交给其中一个子任务，内核 conf 仍拿到 EOF）。唯一稳定的解法是把新符号的默认值
写进目标内核配置文件，让下一轮 Kernel/Configure 不再有未决符号。

关键约束（踩过的坑）：内核 olddefconfig 生成的 .config 里混着大量**运行时探测
结果**，比如 CONFIG_CC_VERSION_TEXT / CONFIG_GCC_VERSION / CONFIG_LD_VERSION，
它们由编译器探测得出，绝不能写进 config-6.18 这类源文件——第一次实现就是这么
翻车的：一次写了 3910 个符号（几乎整份 .config），把目标配置污染，导致后续
package/install 阶段静默失败（run 50737641879）。

所以这里只补“真正的配置符号默认值”，并显式排除自动探测项。

用法：kernel-align.py <kernel .config> <目标内核配置文件> [更多目标配置...]

行为：
  * 只追加目标配置里完全没有出现过的符号（已有的一律不改）
  * 跳过编译器/链接器/工具链探测项
  * 幂等：重复执行不会重复追加
  * 退出码 10 表示"确实写入了新符号"，0 表示无需写入
"""

import os
import re
import sys

SYM_RE = re.compile(r"^(?:# )?(CONFIG_[A-Za-z0-9_]+)(?: is not set|=)")

# 这些前缀是 olddefconfig 依据当前编译环境探测出来的值，写回源配置文件会
# 污染后续构建（换了编译器/工具链版本就矛盾），必须整体排除。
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
    "CONFIG_CC_VERSION",
    "CONFIG_LOCALVERSION",
    "CONFIG_HEADER_ARCH",
)

EXIT_WROTE = 10


def read_symbols(path):
    syms = set()
    if not os.path.exists(path):
        return syms
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            m = SYM_RE.match(line)
            if m:
                syms.add(m.group(1))
    return syms


def should_skip(sym):
    return any(sym.startswith(p) for p in SKIP_PREFIXES)


def main():
    if len(sys.argv) < 3:
        sys.stderr.write("usage: kernel-align.py <.config> <target config> [...]\n")
        return 2

    kernel_conf = sys.argv[1]
    targets = [t for t in sys.argv[2:] if os.path.exists(t)]
    if not kernel_conf or not os.path.exists(kernel_conf):
        print("  [kernel-align] 跳过：内核 .config 不存在")
        return 0
    if not targets:
        print("  [kernel-align] 跳过：未找到可写的目标内核配置文件")
        return 0

    have = set()
    for t in targets:
        have |= read_symbols(t)

    adds = []
    skipped = 0
    with open(kernel_conf, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.rstrip("\n")
            m = SYM_RE.match(line)
            if not m:
                continue
            sym = m.group(1)
            if sym in have:
                continue
            if should_skip(sym):
                skipped += 1
                continue
            adds.append(line)

    if skipped:
        print("  [kernel-align] 已跳过 %d 个编译器/工具链探测项" % skipped)
    if not adds:
        print("  [kernel-align] 无新增符号，目标配置已覆盖全部符号")
        return 0

    # 安全阀：真正的新增符号通常只有几个到几十个。若数量级异常，说明
    # olddefconfig 的产物不是预期内容（例如整份 .config 被打包），
    # 此时宁可不写，也不要污染源配置文件。
    if len(adds) > 300:
        print(
            "  [kernel-align] 警告：待补符号 %d 个，数量异常偏大，"
            "判定为探测项污染，放弃写回（不影响编译，失败会在下一轮暴露）" % len(adds)
        )
        for line in adds[:5]:
            print("    %s" % line)
        return 0

    header = (
        "\n# [glowrt-ci] 内核新增符号按 olddefconfig 默认值固化"
        "（自动追加，可手工整理）\n"
    )
    for t in targets:
        with open(t, "a", encoding="utf-8") as fh:
            fh.write(header)
            fh.write("\n".join(adds) + "\n")

    print("  [kernel-align] 已固化 %d 个新符号 -> %s" % (len(adds), ", ".join(targets)))
    for line in adds:
        print("    %s" % line)
    return EXIT_WROTE


if __name__ == "__main__":
    sys.exit(main())
