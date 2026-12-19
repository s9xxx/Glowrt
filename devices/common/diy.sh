#!/bin/bash
# Glowrt 通用定制入口（由机型 workflow 在源码根目录调用）
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "$HERE/../../devices/common/zero-common.sh" ]; then
  ROOT="$(cd "$HERE/../.." && pwd)"
elif [ -f "$HERE/zero-common.sh" ]; then
  ROOT="$HERE"
else
  echo "::error::devices/common/zero-common.sh 缺失，无法载入 Glowrt 定制" >&2
  exit 1
fi
cd "$ROOT"
bash devices/common/zero-common.sh prepare .
if [ -f devices/common/istore-zh.sh ]; then
  if [ -f feeds/luci/luci.mk ]; then
    bash devices/common/istore-zh.sh
  else
    echo "::warning::feeds/luci/luci.mk 缺失，跳过 iStore 中文内嵌补丁"
  fi
fi
echo "[done] Glowrt common diy: argon + LuCI + 中文 + quickstart + IPK + 128M+ 扩展包"
