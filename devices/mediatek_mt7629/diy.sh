#!/bin/bash
# Glowrt · mediatek_mt7629 机型配方入口
# 通用界面配置（argon/中文/quickstart/iStore/背景/IPK）由
# devices/common/ui.sh（zero-common.sh）统一注入，本脚本仅放该机型专属补丁。
shopt -s extglob
SHELL_FOLDER=$(dirname $(readlink -f "$0"))
# 在此追加 mt7629 专属 sed / patch，例如：
# sed -i 's/foo/bar/' target/linux/mediatek/dts/*mt7629*.dts
