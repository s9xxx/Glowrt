#!/bin/bash

set -euo pipefail
shopt -s extglob

rm -rf target/linux/generic target/linux/airoha package/kernel package/firmware package/boot

# airoha 相关目录改用 pbs05/ponwrt，而不是 akorshun/openwrt。
# 原因：airoha-xpon / airoha-pon-* 这些 PON 驱动依赖 include/linux/airoha-eth.h，
# 该头文件由 ponwrt 的 target/linux/airoha/patches-6.18/922-net-airoha-add-AN7581-
# PON-data-and-control-paths.patch 引入（配套还有 9xx/3xx 系列 80 多个补丁，
# 补丁链彼此依赖，单独摘一个打不上）。akorshun 的 airoha 目录只有 164 个补丁，
# 缺这 83 个，实测报：
#   airoha-xpon-main.c:4:10: fatal error: linux/airoha-eth.h: No such file or directory
#   ERROR: package/feeds/pon_drivers/airoha-xpon failed to build
#（run 50833553288/50844393931/50859959923/50940443599 均失败在这里）
git_clone_path master https://github.com/pbs05/ponwrt target/linux/generic target/linux/airoha package/kernel package/firmware package/boot

# 内核 6.18.64 引入 ARM64_MTE 新符号；非交互 syncconfig 遇到 (NEW) 提示会直接 Error 1。
# 并行 make 会吞掉 (NEW) 输出，kernel-align 兜底解析不到，故在 clone 源码后直接固化到内核配置。
# akorshun 分支 config-6.18 缺该符号，重跑会 rm -rf 重新 clone，必须写在这里才持久。
AIROHA_KCFG="target/linux/airoha/an7581/config-6.18"
if [ -f "$AIROHA_KCFG" ] && ! grep -qE '^CONFIG_ARM64_MTE=' "$AIROHA_KCFG"; then
  echo 'CONFIG_ARM64_MTE=y' >> "$AIROHA_KCFG"
  echo "[ok] $AIROHA_KCFG 固化 CONFIG_ARM64_MTE=y"

# 关键的另一半：generic/config-6.18 里有 "# CONFIG_ARM64_MTE is not set"，
# 它是 kconfig.pl 合成链的 cfg1；an7581 .cfg 的 =y 在某些排序下会被冲掉。
# 直接把 generic 里的 not set 改成 =y，保证合成结果一定带该符号。
AIROHA_GENERIC_MTE="target/linux/generic/config-6.18"
if [ -f "$AIROHA_GENERIC_MTE" ] && grep -qE '^# CONFIG_ARM64_MTE is not set' "$AIROHA_GENERIC_MTE"; then
  sed -i 's/^# CONFIG_ARM64_MTE is not set$/CONFIG_ARM64_MTE=y/' "$AIROHA_GENERIC_MTE"
  echo "[ok] $AIROHA_GENERIC_MTE 将 ARM64_MTE 由 not set 改为 =y"
fi
fi

# hack-6.18 只认 lede 的版本。注意 git_clone_path 用的是 cp -rn（不覆盖已有文件），
# 上面第 17 行已经把 ponwrt 的 hack-6.18 复制进来了，所以这里 clone lede 只会
# **追加**同名不同名的补丁，不会替换 ponwrt 那份。两边对同一批 netfilter 源码
# 各有一个 952 补丁：
#   ponwrt: 952-net-conntrack-events-support-multiple-registrant.patch
#   lede  : 952-add-net-conntrack-events-support-multiple-registrant.patch
# 两个都会被执行，第二个面对已被第一个改过的源码必然 hunk FAILED：
#   Hunk #2 FAILED at 76. ... Patch failed! Please fix .../952-net-conntrack-....
#   make[3]: *** [.../linux-6.18.67/.prepared] Error 1
#   ERROR: toolchain/kernel-headers failed to build.
#（run 50970903601）先清掉 ponwrt 那份再拉 lede 的。
rm -rf target/linux/generic/hack-6.18
git_clone_path master https://github.com/coolsnowwolf/lede target/linux/generic/hack-6.18
# 双保险：清掉 ponwrt 特有的 952-net-* 命名（若上游改名或残留）
rm -f target/linux/generic/hack-6.18/952-net-conntrack-events-support-multiple-registrant.patch

# ponwrt 的 hack-6.18 里还有一批 lede 没有的补丁（830~835 drm/video 模块化、
# 906~908 dma_buf、921 bootargs、951 tcp-bbr3 等），它们依赖 ponwrt 自己的
# 内核改动，在 lede 的 hack 集上不成立，已随上面的 rm -rf 一并去掉。
# 若后续发现 airoha 功能依赖其中某个，再单独按需补回。

# kernel.mk / netfilter.mk 与上面 clone 的 airoha 目录必须同源，否则内核
# 构建参数与补丁期望不一致（ponwrt 的 airoha 补丁按它自己的 include 写的）。
wget -N https://github.com/pbs05/ponwrt/raw/refs/heads/master/include/kernel.mk -P include/
wget -N https://github.com/pbs05/ponwrt/raw/refs/heads/master/include/netfilter.mk -P include/
wget -N https://raw.githubusercontent.com/coolsnowwolf/lede/master/target/linux/generic/pending-6.18/613-netfilter_optional_tcp_window_check.patch -P target/linux/generic/pending-6.18/

rm -rf package/feeds/kiddin9/{quectel_QMI_WWAN,simcom_QMI_WWAN,fibocom_QMI_WWAN,quectel_MHI,rkp-ipid} package/feeds/packages/{v4l2loopback,libpfring,xtables-addons}

# AN7581 专属 feeds：只改当前 runner 的 feeds.conf.default，不影响其他 target。
grep -qF 'src-git pon_drivers https://github.com/pbs05/openwrt-pon-drivers.git' feeds.conf.default || \
  echo 'src-git pon_drivers https://github.com/pbs05/openwrt-pon-drivers.git' >> feeds.conf.default
grep -qF 'src-git onu https://github.com/naoki66/OpenWrt_ONU_CONFIG.git;main' feeds.conf.default || \
  echo 'src-git onu https://github.com/naoki66/OpenWrt_ONU_CONFIG.git;main' >> feeds.conf.default

# luci-app-ontoneshot：上网 / IPTV / IPv6 一键配置，关闭总开关恢复基线。
OT_DIR="$PWD/package/luci-app-ontoneshot"
if [ ! -f "$OT_DIR/Makefile" ]; then
  tmp_ot="$(mktemp -d)"
  git clone --depth 1 https://github.com/Wenjw28/luci-app-ontoneshot.git "$tmp_ot/src"
  mkdir -p "$OT_DIR"
  cp -a "$tmp_ot/src/." "$OT_DIR/"
  rm -rf "$tmp_ot"
fi
grep -q 'luci-app-ontoneshot' "$OT_DIR/Makefile" || { echo "::error::ontoneshot 源码不完整"; exit 1; }

# luci-app-airoha-npu：NPU 状态 + CPU PLL 500-1600MHz 超频 + 中文。
NPU_DIR="$PWD/package/luci-app-airoha-npu"
tmp_npu="$(mktemp -d)"
git clone --depth 1 https://github.com/rchen14b/luci-app-airoha-npu.git "$tmp_npu/src"
rm -rf "$NPU_DIR"
mkdir -p "$NPU_DIR"
cp -a "$tmp_npu/src/." "$NPU_DIR/"
rm -rf "$tmp_npu"
grep -q 'AIROHA_OC_MAX_MHZ' "$NPU_DIR/root/usr/libexec/rpcd/luci.airoha_npu" || {
  echo "::error::NPU 插件缺少 PLL 超频上限实现"; exit 1; }
grep -q 'devmem' "$NPU_DIR/root/usr/libexec/rpcd/luci.airoha_npu" || {
  echo "::error::NPU 插件缺少 devmem 超频路径"; exit 1; }
mkdir -p "$NPU_DIR/po/zh_Hans" "$NPU_DIR/luci-app-airoha-npu/po/zh_Hans"
cp "$PWD/devices/airoha_an7581/private/npu-zh.po" "$NPU_DIR/po/zh_Hans/luci-app-airoha-npu.po"
cp "$PWD/devices/airoha_an7581/private/npu-zh.po" "$NPU_DIR/luci-app-airoha-npu/po/zh_Hans/luci-app-airoha-npu.po"
grep -q 'msgstr "CPU 频率"' "$NPU_DIR/po/zh_Hans/luci-app-airoha-npu.po" || {
  echo "::error::NPU 中文翻译注入失败"; exit 1; }

# ONU feed 依赖独立 kmod-nf-conntrack-bridge；akorshun 分支只有 nft-bridge
# 内的聚合定义。这里补独立包，并从 NFT_BRIDGE 聚合组移除同一模块，避免 IPK 冲突。
python3 - <<'PY'
from pathlib import Path

p = Path("package/kernel/linux/modules/netfilter.mk")
s = p.read_text(encoding="utf-8")
if "define KernelPackage/nf-conntrack-bridge" not in s:
    block = """define KernelPackage/nf-conntrack-bridge
  SUBMENU:=$(NF_MENU)
  TITLE:=IPv4/IPv6 bridge connection tracking support
  DEPENDS:=+kmod-nf-conntrack
  FILES:=$(LINUX_DIR)/net/bridge/netfilter/nf_conntrack_bridge.ko
  KCONFIG:=CONFIG_NF_CONNTRACK_BRIDGE
  AUTOLOAD:=$(call AutoProbe,nf_conntrack_bridge)
endef

define KernelPackage/nf-conntrack-bridge/description
Native bridge connection tracking for nftables flow offload.
endef

$(eval $(call KernelPackage,nf-conntrack-bridge))

"""
    marker = "define KernelPackage/nf-conntrack-netlink"
    if marker in s:
        s = s.replace(marker, block + marker, 1)
    else:
        s = s.rstrip() + "\n\n" + block
    p.write_text(s, encoding="utf-8")

inc = Path("include/netfilter.mk")
lines = inc.read_text(encoding="utf-8").splitlines()
out = []
changed = False
for line in lines:
    if "nf_add,NFT_BRIDGE,CONFIG_NF_CONNTRACK_BRIDGE" in line and not line.lstrip().startswith("#"):
        out.append("# " + line)
        changed = True
    else:
        out.append(line)
if changed:
    inc.write_text("\n".join(out) + "\n", encoding="utf-8")
PY

grep -q 'define KernelPackage/nf-conntrack-bridge' package/kernel/linux/modules/netfilter.mk || {
  echo "::error::kmod-nf-conntrack-bridge 包定义注入失败"; exit 1; }
if grep -qE '^[^#]*nf_add,NFT_BRIDGE,CONFIG_NF_CONNTRACK_BRIDGE' include/netfilter.mk; then
  echo "::error::NFT_BRIDGE 仍重复打包 nf_conntrack_bridge.ko"; exit 1
fi

echo "[ok] AN7581 ONU / ontoneshot / NPU / bridge-conntrack 私有包与 feeds 已就位"
