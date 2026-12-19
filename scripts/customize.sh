#!/bin/bash
# Glowrt 统一定制入口：argon + LuCI + 中文 + quickstart + IPK + 128M+ 扩展包
# 兼容 Kwrt 风格 workflow 的调用方式：bash scripts/customize.sh <源码根目录>
set -euo pipefail
ROOT="$(cd "${1:-.}" && pwd)"
cd "$ROOT"
if [ ! -f devices/common/zero-common.sh ] && [ -f "${GITHUB_WORKSPACE:-}/devices/common/zero-common.sh" ]; then
  mkdir -p devices
  cp -a "$GITHUB_WORKSPACE/devices/." devices/
fi
[ -f devices/common/zero-common.sh ] || {
  echo "::error::devices/common/zero-common.sh 缺失，请先复制 devices/common"
  exit 1
}
bash devices/common/zero-common.sh prepare .
bash devices/common/zero-common.sh config .config
bash devices/common/zero-common.sh force .config
echo "[done] Glowrt customize: argon + LuCI + 中文 + quickstart + IPK"
