#!/bin/bash
# Glowrt 兼容 vendor.sh：所有子命令统一委托 devices/common/zero-common.sh。
# 保留旧 workflow 的调用接口，但主题固定 argon、中文强制 zh_cn、首页 quickstart。
set -euo pipefail

CMD="${1:-}"
ROOT="$(pwd)"
ZERO="$ROOT/devices/common/zero-common.sh"

if [ ! -f "$ZERO" ] && [ -f "${GITHUB_WORKSPACE:-}/devices/common/zero-common.sh" ]; then
  mkdir -p "$ROOT/devices"
  cp -a "$GITHUB_WORKSPACE/devices/." "$ROOT/devices/"
fi

case "$CMD" in
  feed)
    # 旧 workflow 在 feeds update 之前调用 feed；这里只做树内 vendor，不改 feeds.conf。
    [ -f "$ZERO" ] || { echo "::error::$ZERO 缺失"; exit 1; }
    bash "$ZERO" prepare "$ROOT"
    echo "[zero-vendor] feed: argon/quickstart/iStore/nginx 已 vendor"
    ;;
  store)
    [ -f "$ROOT/package/luci-app-store/Makefile" ] \
      || { echo "::error::iStore 尚未 vendor，请先执行 zero-common.sh prepare"; exit 1; }
    echo "[zero-vendor] store: luci-app-store 就绪"
    ;;
  theme)
    echo argon > "$ROOT/.theme"
    echo "[zero-vendor] theme: argon"
    ;;
  collections)
    echo "[zero-vendor] collections: 由 zero-common.sh 统一处理"
    ;;
  config)
    [ -f "$ZERO" ] || { echo "::error::$ZERO 缺失"; exit 1; }
    bash "$ZERO" config "$ROOT" "${2:-$ROOT/.config}"
    ;;
  wifi)
    echo "[zero-vendor] wifi: 由设备 DTS + per-device rootfs 保证，无需额外注入"
    ;;
  uci-defaults)
    [ -f "$ZERO" ] || { echo "::error::$ZERO 缺失"; exit 1; }
    bash "$ZERO" force "$ROOT" "${2:-$ROOT/.config}"
    ;;
  verify)
    [ -f "$ZERO" ] || { echo "::error::$ZERO 缺失"; exit 1; }
    bash "$ZERO" verify "$ROOT" "${2:-$ROOT/.config}" "${3:-}"
    ;;
  *)
    echo "用法: $0 {feed|store|theme|collections|config <file>|wifi|uci-defaults|verify <file> <bin>}" >&2
    exit 2
    ;;
esac
