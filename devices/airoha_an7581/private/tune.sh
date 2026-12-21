#!/bin/bash
# =============================================================================
# Glowrt · Airoha AN7581 私有调优注入引擎
# -----------------------------------------------------------------------------
# 仅由 devices/airoha_an7581 的 airoha_tune=true 调用。
# 包含：PonWrt ONU 栈、NPU/CPU 超频、EIP93、CMA 16MB、PPE/FOE、
#       RPS、BBR/fq、conntrack 与 USB 脏页调优。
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
KCFG="$TOP/target/linux/airoha/an7581/config-6.18"

patch_ok() {
  patch -d "$TOP" --dry-run --batch --forward -p1 -F 3 < "$1" >/dev/null 2>&1
}

ensure_kernel_config() {
  [ -f "$KCFG" ] || die "找不到 AN7581 内核配置 $KCFG"
  python3 - "$KCFG" <<'PY'
import sys
p = sys.argv[1]
block = [
    'CONFIG_CMA=y',
    'CONFIG_DMA_CMA=y',
    'CONFIG_CMA_SIZE_MBYTES=16',
    'CONFIG_CMA_SIZE_SEL_MBYTES=y',
    '# CONFIG_CMA_SIZE_SEL_PERCENTAGE is not set',
    '# CONFIG_CMA_SIZE_SEL_MIN is not set',
    '# CONFIG_CMA_SIZE_SEL_MAX is not set',
    'CONFIG_CMA_ALIGNMENT=8',
    'CONFIG_CMA_AREAS=7',
    '# CONFIG_CMA_DEBUGFS is not set',
    '# CONFIG_CMA_SYSFS is not set',
    'CONFIG_BRIDGE=y',
    'CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y',
    '# CONFIG_CPU_FREQ_DEFAULT_GOV_ONDEMAND is not set',
]
keys = []
for line in block:
    s = line[2:] if line.startswith('# ') else line
    keys.append(s.split('=', 1)[0].removesuffix(' is not set'))
with open(p, encoding='utf-8') as f:
    old = f.readlines()
out = []
for line in old:
    stripped = line.strip()
    if any(stripped == k or stripped.startswith(k + '=') or stripped == '# ' + k + ' is not set' for k in keys):
        continue
    out.append(line)
if out and not out[-1].endswith('\n'):
    out[-1] += '\n'
if out and out[-1].strip():
    out.append('\n')
out.append('# === Glowrt AN7581: CMA 16MB + performance governor ===\n')
out.extend(line + '\n' for line in block)
with open(p, 'w', encoding='utf-8', newline='\n') as f:
    f.writelines(out)
PY
}

case "$CMD" in
  patches)
    log "注入 AN7581 私有内核补丁与 CMA 配置（源码根: $TOP）"
    mkdir -p "$AIROHA_KP" "$GENERIC_KP"

    up_has_932=0
    ls "$AIROHA_KP"/932-*bridge-fdb-port-offload.patch >/dev/null 2>&1 && up_has_932=1
    up_has_182=0
    ls "$AIROHA_KP"/182-*rx-ring*.patch >/dev/null 2>&1 && up_has_182=1
    up_has_foe32=0
    grep -qE 'PPE_DRAM_NUM_ENTRIES[[:space:]]+\(32[[:space:]]*\*[[:space:]]*1024\)' \
      "$TOP/drivers/net/ethernet/airoha/airoha_eth.h" 2>/dev/null && up_has_foe32=1

    applied=0; skipped=0
    for p in "$PDIR"/*.patch; do
      [ -f "$p" ] || continue
      bn="$(basename "$p")"
      if find "$TOP/target/linux" -type f -name "$bn" 2>/dev/null | grep -q .; then
        log "  跳过（已存在）: $bn"; skipped=$((skipped+1)); continue
      fi
      # 925/926/927 是 XG-140G-MF 专属 RX ring 修复；963 是 AN7583 64K FOE。
      # AN7581 使用 961 的 32K FOE，不能混入 963。
      case "$bn" in
        925-*|926-*|927-*|963-*)
          warn "$bn 不适用于 AN7581 040G-MD，跳过"; skipped=$((skipped+1)); continue ;;
      esac
      case "$bn" in
        927-*)
          [ "$up_has_182" = "1" ] && { warn "上游已有 182 rx-ring 实现，跳过 $bn"; skipped=$((skipped+1)); continue; } ;;
        962-*|964-*)
          [ "$up_has_932" = "1" ] && { warn "上游已有 932 桥端口卸载，跳过 $bn"; skipped=$((skipped+1)); continue; } ;;
        961-*)
          [ "$up_has_foe32" = "1" ] && { log "上游已有 FOE DRAM 32K，跳过 $bn"; skipped=$((skipped+1)); continue; } ;;
      esac
      case "$bn" in
        971-*) dest="$GENERIC_KP" ;;
        *)     dest="$AIROHA_KP" ;;
      esac
      if patch_ok "$p"; then
        cp -f "$p" "$dest/" || die "补丁拷贝失败: $bn"
        log "  已加入内核补丁: $bn -> ${dest#$TOP/}"
        applied=$((applied+1))
      else
        die "必需补丁 $bn 与当前源码上下文不符，停止构建以避免缺失功能"
      fi
    done
    ensure_kernel_config
    log "内核补丁：落地 $applied / 跳过 $skipped；CMA 16MB + performance governor 已写入"
    ;;

  files)
    log "铺开 AN7581 私有调优 files overlay（源码根: $TOP）"
    cp -a "$FDIR/." "$TOP/files/" || die "files overlay 铺开失败"
    chmod +x "$TOP/files/etc/hotplug.d/net/20-rps" \
             "$TOP/files/etc/init.d/offload-tune" \
             "$TOP/files/etc/uci-defaults/91-cpu-governor" \
             "$TOP/files/etc/uci-defaults/95-npu-offload" \
             "$TOP/files/etc/uci-defaults/96-ppe-bind-rate" 2>/dev/null || true
    log "files overlay 已铺开：sysctl / RPS / CPU governor / NPU 默认卸载 / PPE bind_rate"
    ;;

  verify)
    log "校验 AN7581 私有调优是否就位"
    missing=0
    for f in \
      files/etc/sysctl.d/90-rps.conf \
      files/etc/sysctl.d/91-proxy-tuning.conf \
      files/etc/sysctl.d/92-packet-tuning.conf \
      files/etc/sysctl.d/99-offload.conf \
      files/etc/hotplug.d/net/20-rps \
      files/etc/uci-defaults/91-cpu-governor \
      files/etc/uci-defaults/95-npu-offload \
      files/etc/uci-defaults/96-ppe-bind-rate \
      files/etc/init.d/offload-tune \
      files/etc/modprobe.d/nf_conntrack.conf; do
      [ -f "$TOP/$f" ] || { echo "::error::[airoha-tune] 缺失 $f"; missing=1; }
    done
    [ -f "$TOP/files/etc/uci-defaults/zzz-zero-defaults" ] || {
      echo "::error::[airoha-tune] Glowrt 通用 uci-defaults 丢失"; missing=1; }

    for p in luci-app-onu luci-app-pon-status airoha-ponctl airoha-pond \
             airoha-pon-debug luci-app-ontoneshot luci-app-airoha-npu \
             luci-i18n-airoha-npu-zh-cn luci-app-cpufreq \
             kmod-crypto-hw-eip93 kmod-cryptodev openssl-util libopenssl-devcrypto \
             kmod-nft-offload kmod-tcp-bbr kmod-nf-conntrack-bridge kmod-nft-bridge; do
      grep -q "^CONFIG_PACKAGE_${p}=y$" "$TOP/.config" || {
        echo "::error::[airoha-tune] .config 缺少包 $p"; missing=1; }
    done
    for k in CONFIG_BUSYBOX_CONFIG_DEVMEM=y CONFIG_KERNEL_DEVMEM=y CONFIG_KERNEL_DEBUG_FS=y; do
      grep -q "^${k}$" "$TOP/.config" || {
        echo "::error::[airoha-tune] .config 缺少 $k"; missing=1; }
    done
    for k in CONFIG_CMA=y CONFIG_DMA_CMA=y CONFIG_CMA_SIZE_MBYTES=16 \
             CONFIG_CMA_SIZE_SEL_MBYTES=y CONFIG_BRIDGE=y \
             CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y; do
      grep -q "^${k}$" "$KCFG" || {
        echo "::error::[airoha-tune] 内核配置缺少 $k"; missing=1; }
    done

    [ -f "$TOP/package/luci-app-ontoneshot/Makefile" ] || {
      echo "::error::[airoha-tune] ontoneshot 源码缺失"; missing=1; }
    [ -f "$TOP/package/luci-app-airoha-npu/Makefile" ] || {
      echo "::error::[airoha-tune] NPU 源码缺失"; missing=1; }
    grep -qF 'src-git pon_drivers https://github.com/pbs05/openwrt-pon-drivers.git' "$TOP/feeds.conf.default" || {
      echo "::error::[airoha-tune] pon_drivers feed 缺失"; missing=1; }
    grep -qF 'src-git onu https://github.com/naoki66/OpenWrt_ONU_CONFIG.git;main' "$TOP/feeds.conf.default" || {
      echo "::error::[airoha-tune] onu feed 缺失"; missing=1; }
    grep -q 'define KernelPackage/nf-conntrack-bridge' "$TOP/package/kernel/linux/modules/netfilter.mk" || {
      echo "::error::[airoha-tune] kmod-nf-conntrack-bridge 包定义缺失"; missing=1; }
    if grep -qE '^[^#]*nf_add,NFT_BRIDGE,CONFIG_NF_CONNTRACK_BRIDGE' "$TOP/include/netfilter.mk"; then
      echo "::error::[airoha-tune] NFT_BRIDGE 仍重复打包 nf_conntrack_bridge.ko"; missing=1
    fi

    # 补丁落地校验：必需项必须在；可由上游等价实现替代的项按上游特征放行。
    for bn in 931-* 960-* 971-*; do
      if ! find "$TOP/target/linux" -type f -name "$bn" 2>/dev/null | grep -q .; then
        echo "::error::[airoha-tune] 必需补丁未落地: $bn"; missing=1
      fi
    done
    if ! find "$TOP/target/linux" -type f -name '961-*' 2>/dev/null | grep -q . && \
       ! grep -qE 'PPE_DRAM_NUM_ENTRIES[[:space:]]+\(32[[:space:]]*\*[[:space:]]*1024\)' \
         "$TOP/drivers/net/ethernet/airoha/airoha_eth.h" 2>/dev/null; then
      echo "::error::[airoha-tune] FOE DRAM 32K 补丁或上游实现缺失"; missing=1
    fi
    if ! ls "$AIROHA_KP"/932-*bridge-fdb-port-offload.patch >/dev/null 2>&1; then
      for bn in 962-* 964-*; do
        if ! find "$TOP/target/linux" -type f -name "$bn" 2>/dev/null | grep -q .; then
          echo "::error::[airoha-tune] 桥接卸载补丁未落地: $bn"; missing=1
        fi
      done
    fi

    [ "$missing" -eq 0 ] || die "私有调优校验失败"
    log "✔ AN7581 ONU / NPU / EIP93 / CMA / 网络调优校验通过"
    ;;

  *)
    echo "用法: $0 {patches|files|verify} <源码根>" >&2
    exit 2
    ;;
esac
