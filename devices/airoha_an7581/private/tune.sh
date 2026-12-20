#!/bin/bash
# =============================================================================
# Glowrt · Airoha AN758x 私有性能调优注入引擎
# -----------------------------------------------------------------------------
# 来源：tvliving/ponwrt-040G-MD-040G-MF 的性能补丁与网络转发调优，
#       集中放在 devices/airoha_an7581/private/ 独立目录，仅在本机型
#       （通过 workflow 的 airoha_tune=true 开关）调用，不影响其他 target。
#
# 用法（在源码根目录执行）：
#   bash devices/airoha_an7581/private/tune.sh patches <源码根>   # 内核补丁（diy.sh 后）
#   bash devices/airoha_an7581/private/tune.sh files   <源码根>   # files overlay（zero-common config 后）
#   bash devices/airoha_an7581/private/tune.sh verify  <源码根>   # 校验
#
# 设计要点：
#   1) 补丁：ponwrt 基于 pbs05/ponwrt(6.18.67)，Glowrt 源码树可能不同
#      (akorshun/openwrt)。逐补丁用 patch --dry-run 探测，能干净应用才落地；
#      上下文不符的跳过并告警，绝不因补丁导致编译中断。
#   2) 上游已内置等价实现时跳过旧补丁（932 桥卸载 vs 960-964、182 vs 927），
#      避免 airoha_ppe.c 重复 hunk 冲突（HG5382A 已验证的同类问题）。
#   3) files overlay：纯 sysctl/hotplug/uci-defaults 调优，与内核 fork 无关，
#      直接铺进 files/，由构建系统编进 rootfs。幂等覆盖同名文件，
#      且不删除 zero-common 已生成的 zzz-zero-defaults。
# =============================================================================
set -uo pipefail

log()  { echo "[airoha-tune] $*"; }
warn() { echo "::warning::[airoha-tune] $*"; }
die()  { echo "::error::[airoha-tune] $*" >&2; exit 1; }

CMD="${1:-}"
TOP="$(cd "${2:-.}" 2>/dev/null && pwd)"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
PDIR="$HERE/patches"
FDIR="$HERE/files"
[ -d "$PDIR" ] || die "找不到私有补丁目录 $PDIR"
[ -d "$FDIR" ] || die "找不到私有 files 目录 $FDIR"

AIROHA_KP="$TOP/target/linux/airoha/patches-6.18"
GENERIC_KP="$TOP/target/linux/generic/hack-6.18"

# 探测某个补丁能否干净应用到源码根（无副作用）
patch_ok() {
  patch -d "$TOP" --dry-run --batch --forward -p1 -F 3 < "$1" >/dev/null 2>&1
}

case "$CMD" in
  patches)
    log "注入 Airoha 私有内核补丁（源码根: $TOP）"
    mkdir -p "$AIROHA_KP" "$GENERIC_KP"

    up_has_932=0
    ls "$AIROHA_KP"/932-*bridge-fdb-port-offload.patch >/dev/null 2>&1 && up_has_932=1
    up_has_182=0
    ls "$AIROHA_KP"/182-*rx-ring*.patch >/dev/null 2>&1 && up_has_182=1

    applied=0; skipped=0
    for p in "$PDIR"/*.patch; do
      [ -f "$p" ] || continue
      bn="$(basename "$p")"
      # 已落地同名补丁则跳过（幂等）
      if find "$TOP/target/linux" -type f -name "$bn" 2>/dev/null | grep -q .; then
        log "  跳过（已存在）: $bn"; skipped=$((skipped+1)); continue
      fi
      # 上游已内置等价实现时跳过旧补丁，避免重复 hunk 冲突
      case "$bn" in
        927-*)
          [ "$up_has_182" = "1" ] && { warn "上游已有 182 rx-ring 实现，跳过 $bn"; skipped=$((skipped+1)); continue; } ;;
        960-*|961-*|962-*|963-*|964-*)
          [ "$up_has_932" = "1" ] && { warn "上游已有 932 桥端口卸载，跳过 $bn"; skipped=$((skipped+1)); continue; } ;;
      esac
      # 目标目录：971 是 generic 闪存修复，其余是 airoha 驱动补丁
      case "$bn" in
        971-*) dest="$GENERIC_KP" ;;
        *)     dest="$AIROHA_KP" ;;
      esac
      if patch_ok "$p"; then
        cp -f "$p" "$dest/"
        log "  已加入内核补丁: $bn -> ${dest#$TOP/}"
        applied=$((applied+1))
      else
        warn "补丁 $bn 与当前源码上下文不符（fork 差异），跳过以免影响编译"
        skipped=$((skipped+1))
      fi
    done
    log "内核补丁：落地 $applied / 跳过 $skipped"
    ;;

  files)
    log "铺开 Airoha 私有调优 files overlay（源码根: $TOP）"
    # zero-common.sh config 已生成 files/etc/uci-defaults/zzz-zero-defaults，
    # 这里用 cp -a 合并，不删除已有文件。
    cp -a "$FDIR/." "$TOP/files/" || die "files overlay 铺开失败"
    chmod +x "$TOP/files/etc/hotplug.d/net/20-rps" \
             "$TOP/files/etc/init.d/offload-tune" \
             "$TOP/files/etc/uci-defaults/91-cpu-governor" \
             "$TOP/files/etc/uci-defaults/96-ppe-bind-rate" 2>/dev/null || true
    log "files overlay 已铺开：sysctl(4) / hotplug-rps / uci-defaults(2) / init.d / modprobe"
    ;;

  verify)
    log "校验 Airoha 私有调优是否就位"
    missing=0
    for f in \
      files/etc/sysctl.d/90-rps.conf \
      files/etc/sysctl.d/91-proxy-tuning.conf \
      files/etc/sysctl.d/92-packet-tuning.conf \
      files/etc/sysctl.d/99-offload.conf \
      files/etc/hotplug.d/net/20-rps \
      files/etc/uci-defaults/96-ppe-bind-rate \
      files/etc/init.d/offload-tune \
      files/etc/modprobe.d/nf_conntrack.conf; do
      [ -f "$TOP/$f" ] || { echo "::error::[airoha-tune] 缺失 $f"; missing=1; }
    done
    # zzz-zero-defaults 必须仍在（不能被私有 overlay 覆盖掉 Glowrt 通用配置）
    [ -f "$TOP/files/etc/uci-defaults/zzz-zero-defaults" ] || {
      echo "::error::[airoha-tune] Glowrt 通用 uci-defaults 丢失"; missing=1; }
    [ "$missing" -eq 0 ] || die "私有调优校验失败"
    log "✔ 私有调优校验通过"
    ;;

  *)
    echo "用法: $0 {patches|files|verify} <源码根>" >&2
    exit 2
    ;;
esac
