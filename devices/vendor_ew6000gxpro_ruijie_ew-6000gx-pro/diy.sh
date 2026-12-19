#!/bin/bash
# Glowrt 私有机型 vendor_ew6000gxpro_ruijie_ew-6000gx-pro 配方入口。
# 私有资产注入（DTS/WiFi固件/驱动/kernel patch）由 glowrt-build.yml 通过
# devices/common/vendor-pack.sh 统一完成；界面（argon/quickstart/中文/
# iStore/背景/10.1.0.1/root/IPK）由 zero-common.sh 统一注入。
shopt -s extglob
SHELL_FOLDER=$(dirname $(readlink -f "$0"))
