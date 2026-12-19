#!/bin/bash
# =============================================================================
# Glowrt · 私有设备包（Kwrt/lede devices-pack）注入引擎
# -----------------------------------------------------------------------------
# 把 devices-pack/<slug> 里的私有资产叠加到原生 OpenWrt 源码树：
#   1) apply-pack.py：铺开私有 DTS / files(网口映射+WiFi固件) / filogic.mk 设备定义
#   2) rtl837x / 私有 kernel patch（可选，来自 devices/vendor-patches/）
#   3) config.fragment：机型选择 + WiFi 包（kmod-mt79xx / wpad / wifi-scripts）
#
# 用法（源码根目录执行）：
#   bash devices/common/vendor-pack.sh inject <源码根> <slug> [patch级别]
#   bash devices/common/vendor-pack.sh wifi-check <源码根> <slug> <.config>
#
# 注入后仍由 devices/common/ui.sh（zero-common.sh）统一注入 argon/quickstart/
# 中文/iStore/背景/10.1.0.1/root/IPK，界面风格与 Glowrt 其他机型完全一致。
# =============================================================================
set -euo pipefail

log() { echo "[vendor-pack] $*"; }
die() { echo "::error::[vendor-pack] $*" >&2; exit 1; }

CMD="${1:-}"
case "$CMD" in
  inject)
    TOP="$(cd "${2:-.}" && pwd)"
    SLUG="${3:-}"
    PATCH_LEVEL="${4:-none}"   # none | minimal | all
    [ -n "$SLUG" ] || die "缺少 slug"
    COMMON="$TOP/devices/common"
    PACK="$TOP/devices-pack/$SLUG"
    [ -d "$PACK" ] || die "找不到 devices-pack/$SLUG"
    [ -f "$COMMON/apply-pack.py" ] || die "找不到 devices/common/apply-pack.py"

    # 1) 主注入：DTS + mk.fragment + files overlay
    log "注入设备包 $SLUG"
    python3 "$COMMON/apply-pack.py" "$TOP" "$SLUG"

    # 2) 私有 kernel patch（按需，默认 none 不动已验证主线）
    if [ "$PATCH_LEVEL" != "none" ]; then
      PDIR="$TOP/devices/vendor-patches/mt7981"
      if [ -d "$PDIR" ]; then
        n=0
        for p in "$PDIR"/*.patch; do
          [ -f "$p" ] || continue
          # 幂等：目标树已有同名 patch 则跳过
          bn="$(basename "$p")"
          if find "$TOP/target/linux" -type f -name "$bn" 2>/dev/null | grep -q .; then
            continue
          fi
          # 非 MT7981 专用 patch（如 RTL8261N / ies_present）按 minimal 级别跳过
          case "$bn" in
            *RTL8261N*|*reset-before-reading*|*ies_present*|*SMCC*|*hwrng*)
              [ "$PATCH_LEVEL" = "all" ] || continue ;;
          esac
          cp -f "$p" "$TOP/target/linux/mediatek/patches-6.12/"
          n=$((n+1))
        done
        log "已注入 $n 个 lede 私有 kernel patch（级别=$PATCH_LEVEL）"
      fi
    else
      log "PATCH_LEVEL=none，跳过私有 kernel patch（保留已验证主线）"
    fi

    # 3) 私有驱动（rtl837x-dsa 等）：pack/packages/ -> package/kernel/
    if [ -d "$PACK/packages" ]; then
      log "注入私有驱动包 $(find "$PACK/packages" -maxdepth 1 -mindepth 1 -type d | wc -l) 个"
      cp -r "$PACK/packages"/* "$TOP/package/kernel/" 2>/dev/null || true
    fi
    log "注入完成：$SLUG"
    ;;

  wifi-check)
    TOP="$(cd "${2:-.}" && pwd)"
    SLUG="${3:-}"
    CFG="${4:-$TOP/.config}"
    FRAG="$TOP/devices-pack/$SLUG/config.fragment"
    [ -f "$FRAG" ] || die "找不到 $FRAG"
    log "校验 WiFi 包（来自 $SLUG/config.fragment）"
    missing=0
    # 从 config.fragment 提取实际 WiFi 相关包（跟随仓库配置，不在脚本写死）
    # config.fragment 可能是 CRLF 行尾，先 tr -d '\r' 再匹配，否则符号带 \r 导致误判
    syms="$(tr -d '\r' < "$FRAG" \
            | grep -hoE '^CONFIG_PACKAGE_(wifi-scripts|wireless-regdb|iwinfo|wpad-[a-z0-9-]+|kmod-mt[0-9a-z-]+|mt79[0-9a-z-]*-wo-firmware)=y$' \
            | sed -e 's/^CONFIG_PACKAGE_//' -e 's/=y$//' | sort -u)"
    [ -n "$syms" ] || die "$SLUG/config.fragment 未声明任何 WiFi 包"
    for s in $syms; do
      grep -qE "^CONFIG_PACKAGE_${s}=[ym]$" "$CFG" \
        || { echo "::error::[vendor-pack] ${s} 未进 .config，刷机后可能无无线"; missing=1; }
    done
    [ "$missing" -eq 0 ] || die "WiFi 包校验失败"
    log "✔ WiFi 校验通过：$syms"
    ;;

  *)
    echo "用法: $0 {inject|wifi-check} <源码根> <slug> [参数]" >&2
    exit 2
    ;;
esac
