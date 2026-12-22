#!/bin/bash

# 注意：本脚本被 workflow 以 `bash devices/$TARGET/diy.sh` 调用，外层是
# `set -euo pipefail`。这里显式不开 set -e（保持历史行为），但所有关键步骤
# 都自己判断成败，避免中途静默退出——之前 cec-core 注入放在文件后半段，
# 前面任一 wget/git_clone_path 返回非零就会在注入之前退出（run 50974782590
# 实测 diy 步骤只跑了 4 秒就结束，注入没执行，cec.ko 依赖照样报错）。
shopt -s extglob
SHELL_FOLDER=$(dirname $(readlink -f "$0"))

# ---------------------------------------------------------------------------
# cec-core 模块定义（必须在最前面做，不依赖后面的 clone/wget 是否成功）
#
# 背景：rockchip 的 drm-rockchip 来自 lede（下面 git_clone_path 会整体替换
# target/linux/rockchip），lede 的 modules.mk 里写的是
#   DEPENDS:=@TARGET_rockchip +kmod-backlight +kmod-cec-core ...
# 而 Glowrt 基座 package/kernel/linux/modules/video.mk 里没有 cec-core 定义，
# 于是 kmod-cec-core 成为无主依赖：cec.ko 被编译出来却没有归属包，
# kmod-drm-rockchip 引用其符号时库依赖校验失败：
#   Package kmod-drm-rockchip is missing dependencies for the following libraries:
#   cec.ko
#   make[3]: *** [target/linux/rockchip/modules.mk:52: .../kmod-drm-rockchip_....ipk] Error 1
#   ERROR: package/kernel/linux failed to build.
# 更早的日志也直接提示过：
#   WARNING: Makefile 'package/kernel/linux/Makefile' has a dependency on
#            'kmod-cec-core', which does not exist
# cec.ko（drivers/media/cec/core/cec.ko）随内核一起编译，这里只需补包定义。
# ---------------------------------------------------------------------------
GLOWRT_VIDEO_MK="package/kernel/linux/modules/video.mk"
# 判据用 $(eval $(call KernelPackage,cec-core)) 而不是 define 是否存在：
# 只写 define 而没有这一行 eval，宏不会展开、包不会注册，kmod-cec-core 依然
# 是"不存在的依赖"（run 50990502549 就是这么白注入了 —— 日志里明明打了
# "[ok] 已向 ... 注入 cec-core"，编译时 WARNING 却还在）。
# 用 eval 行做判据可自动修复"只注入了半截"的旧状态。
if [ -f "$GLOWRT_VIDEO_MK" ] && ! grep -qE '^\$\(eval \$\(call KernelPackage,cec-core\)\)$' "$GLOWRT_VIDEO_MK"; then
  if cat >> "$GLOWRT_VIDEO_MK" <<'CEOF'

# [glowrt] CEC framework —— lede 的 drm-rockchip 依赖 +kmod-cec-core，
# 基座 video.mk 缺此定义会导致 kmod-drm-rockchip 打包时库依赖校验失败
# （cec.ko 无归属）。定义照搬 coolsnowwolf/lede。
define KernelPackage/cec-core
  SUBMENU:=$(VIDEO_MENU)
  TITLE:=CEC framework
  HIDDEN:=1
  KCONFIG:=CONFIG_CEC_CORE
  FILES:=$(LINUX_DIR)/drivers/media/cec/core/cec.ko
  AUTOLOAD:=$(call AutoProbe,cec)
endef

define KernelPackage/cec-core/description
  CEC framework.
endef

$(eval $(call KernelPackage,cec-core))
CEOF
  then
    echo "[ok] 已向 $GLOWRT_VIDEO_MK 注入 cec-core 模块定义"
  else
    echo "::error::[rockchip] 注入 cec-core 失败（$GLOWRT_VIDEO_MK 不可写）"
  fi
elif [ -f "$GLOWRT_VIDEO_MK" ]; then
  echo "[ok] $GLOWRT_VIDEO_MK 已含 cec-core，跳过注入"
else
  echo "::warning::[rockchip] $GLOWRT_VIDEO_MK 不存在，无法注入 cec-core"
fi

#bash $SHELL_FOLDER/../common/kernel_6.6.sh

rm -rf package/boot target/linux/rockchip

git_clone_path master https://github.com/coolsnowwolf/lede target/linux/rockchip package/boot

git_clone_path main https://github.com/SlAlot/ImmortalWrt_Photonicat1 package/luci-app-swrt-power package/swrt-pcat-manager  package/wlmb-server  package/luci-app-wlmbstart

wget -N https://github.com/istoreos/istoreos/raw/refs/heads/istoreos-23.05/target/linux/rockchip/patches-5.15/305-r2s-pwm-fan.patch -P target/linux/rockchip/patches-6.12/

wget -N https://github.com/coolsnowwolf/lede/raw/refs/heads/master/target/linux/generic/backport-6.12/203-v6.15-drivers-base-component-add-function-to-query-the-bound.patch -P target/linux/generic/backport-6.12/

wget -N https://github.com/coolsnowwolf/lede/raw/refs/heads/master/target/linux/generic/backport-6.12/180-v6.14-compiler.h-add-const_true.patch -P target/linux/generic/backport-6.12/

# 恢复 SlAlot 官方 photonicat-before.dts：它是光影猫固件 950/990 电源管理补丁的基准 DTS，
# 与 lede 官方 DTS 内容不同（950 补丁删 gpio-poweroff/vcc5v0_boost、加 pcat-pm/aux-pwren 都基于它）。
# 它依赖内核的 &xpcs 与 &gmac0_xpcsclk，已由 112 适配版补丁在 rk356x.dtsi 补上。
wget -O target/linux/rockchip/files/arch/arm64/boot/dts/rockchip/rk3568-photonicat.dts https://github.com/SlAlot/ImmortalWrt_Photonicat1/raw/refs/heads/main/tests/fixtures/photonicat-before.dts

wget -N https://github.com/SlAlot/ImmortalWrt_Photonicat1/raw/refs/heads/main/patches/rockchip/950-swrt-photonicat-keep-aux-power.patch -P target/linux/rockchip/patches-6.12/

wget -N https://github.com/SlAlot/ImmortalWrt_Photonicat1/raw/refs/heads/main/patches/rockchip/990-photonicat-pm-add-driver.patch -P target/linux/rockchip/patches-6.12/

wget -N https://github.com/immortalwrt/immortalwrt/raw/refs/heads/master/target/linux/rockchip/armv8/base-files/etc/init.d/reload-sdio-wifi -P target/linux/rockchip/armv8/base-files/etc/init.d/

sed -i "/KernelPackage,ptp/d" package/kernel/linux/modules/other.mk


rm -rf target/linux/rockchip/armv8/base-files/etc/uci-defaults/13_opkg_update package/feeds/kiddin9/*_QMI_WWAN

sed -i -e 's,kmod-r8168,kmod-r8169,g' target/linux/rockchip/image/armv8.mk
sed -i -e 's,wpad-openssl,wpad-basic-mbedtls,g' target/linux/rockchip/image/armv8.mk

sed -i -e '/KERNEL_TESTING_PATCHVER/d' -e 's/DEFAULT_PACKAGES +=/DEFAULT_PACKAGES += fdisk lsblk kmod-drm-rockchip luci-app-diskman/' -e 's/autocore-arm/autocore/' target/linux/rockchip/Makefile

sed -i 's/Ariaboard/光影猫/' target/linux/rockchip/image/armv8.mk
sed -i 's/\bpcat-firmware pcat-manager\b/swrt-pcat-manager luci-app-swrt-power wlmb-server luci-app-wlmbstart ath10k-firmware-qca9377-sdio kmod-usb-net-cdc-mbim kmod-usb-net-qmi-wwan kmod-usb-serial-option uqmi/g' target/linux/rockchip/image/armv8.mk

sed -i -e 's/6.18/6.12/' \
	   target/linux/rockchip/Makefile

echo "
CONFIG_PHOTONICAT_PM=y
CONFIG_SERIAL_DEV_BUS=y
CONFIG_SERIAL_DEV_CTRL_TTYPORT=y
CONFIG_SERIAL_8250=y
CONFIG_SERIAL_8250_DW=y
CONFIG_STAGING=y
CONFIG_POWER_RESET=y
CONFIG_RTC_CLASS=y
CONFIG_HWMON=y
CONFIG_POWER_SUPPLY=y
CONFIG_THERMAL=y
" >>target/linux/rockchip/armv8/config-6.12

