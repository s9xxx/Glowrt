#!/usr/bin/env python3
"""把内核 olddefconfig 产生的新符号回写进 OpenWrt 目标内核配置文件。

背景：内核小版本升级会新增 Kconfig 符号。CI 非交互 syncconfig 遇到 (NEW) 提示
没有 stdin 可读，直接 `Error 1`；`yes '' | make` 也不可靠（make -j 只把 stdin
交给其中一个子任务，内核 conf 仍拿到 EOF）。

因此唯一稳定的解法是：先在内核源码目录跑 `make ARCH=<arch> olddefconfig`
取默认值，再把**目标配置里还没有的符号**追加进 target/linux/<board>/config-<ver>
（或子目标 config-default / config-<ver>）。这样下一轮 Kernel/Configure 由
目标配置重新生成 .config 时就不会再有未决符号。

用法：kernel-align.py <kernel .config> <目标内核配置文件> [更多目标配置...]

行为：
  * 只追加、不改写已有行（已有符号保持仓库里的取值）
  * 幂等：重复执行不会重复追加
  * 没有任何新符号时不做任何写入
"""

import os
import re
import sys

SYM_RE = re.compile(r"^(?:# )?(CONFIG_[A-Za-z0-9_]+)(?: is not set|=)")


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
    with open(kernel_conf, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.rstrip("\n")
            m = SYM_RE.match(line)
            if not m or m.group(1) in have:
                continue
            adds.append(line)

    if not adds:
        print("  [kernel-align] 无新增符号，目标配置已覆盖全部符号")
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
    for line in adds[:20]:
        print("    %s" % line)
    if len(adds) > 20:
        print("    ... 其余 %d 个" % (len(adds) - 20))
    # 退出码 10 = 确实写入了新符号，调用方据此决定是否值得重跑整轮编译。
    # 不能靠 `git status -- target/linux` 判断：多个机型的 diy.sh 会整体
    # rm -rf 再 clone 这些目录，工作区本来就是脏的，那个判断永远为真。
    return 10


if __name__ == "__main__":
    sys.exit(main())
