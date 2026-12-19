#!/bin/bash
# Glowrt 通用定制：argon 主题 + LuCI + 中文 + quickstart 首页 + 128M+ 软件包
# 包格式统一为 IPK/opkg（不使用 APK）
#
# 用法（在 OpenWrt 源码根目录执行）：
#   bash devices/common/zero-common.sh prepare
#   bash devices/common/zero-common.sh config  .config
#   # make defconfig
#   bash devices/common/zero-common.sh force   .config
#   # make
#   bash devices/common/zero-common.sh verify  .config bin/targets/...
#
# 设计原则：
#   1. 所有 workflow 共用这一份脚本，避免“日志说有、镜像里没有”的假成功；
#   2. 小闪存机型只装基础 Web / 中文 / argon / 首页；ttyd / nginx / iStore 只对 >=128M 注入；
#   3. 强制中文用 uci-defaults 固定，不依赖 Kconfig 依赖链把语言包保留下来；
#   4. prepare 带标记，config 会在缺标记时自动补做，兼容旧 workflow 的调用顺序。

set -euo pipefail

CMD="${1:-}"
ARG2="${2:-.}"

# 兼容两种调用：
#   zero-common.sh config .config                 -> 源码根目录 = .，配置 = .config
#   zero-common.sh config <src-root> [.config]    -> 源码根目录 = <src-root>
case "$ARG2" in
  *.config|*/.config)
    TOP="."
    CFG="$ARG2"
    BIN="${3:-}"
    ;;
  *)
    TOP="$ARG2"
    CFG="${3:-.config}"
    BIN="${4:-}"
    ;;
esac

TOP="$(cd "$TOP" && pwd)"
cd "$TOP"

COMMON_DIR="$TOP/devices/common"
PACKAGES_COMMON="$COMMON_DIR/packages-common.txt"
MARKER="$TOP/.zero-vendor/.prepared"

log() { echo "[zero-common] $*"; }
die() { echo "::error::[zero-common] $*" >&2; exit 1; }

# ImmortalWrt/OpenWrt 的 make defconfig 会把 bool 关闭项规范化成
#   "# CONFIG_X is not set"（而不是 CONFIG_X=n），把 kmod/库规范化成 "=m"。
# 校验脚本必须同时识别这几种等价形式，否则会出现「编译成功但校验假失败」。
pkg_on() {
  grep -qE "^CONFIG_PACKAGE_${1}=[ym]$" "$CFG"
}
apk_off() {
  grep -qE '^CONFIG_USE_APK=n$' "$CFG" || grep -qE '^# CONFIG_USE_APK is not set$' "$CFG"
}

vendor_from() {
  local url="$1" branch="$2" cache="$3"
  shift 3
  local pkgs="$*"
  [ -n "$pkgs" ] || return 0
  if [ ! -d "$cache/.git" ]; then
    log "vendor 克隆 $url ($branch)"
    ok=0
    for i in 1 2 3; do
      rm -rf "$cache"
      if git clone -q --depth 1 --filter=blob:none --sparse -b "$branch" "$url" "$cache"; then ok=1; break; fi
      echo "::warning::[zero-common] vendor 克隆第 $i 次失败，重试"
      sleep 10
    done
    [ "$ok" -eq 1 ] || die "vendor 克隆 $url 连续失败"
  fi
  git -C "$cache" sparse-checkout set $pkgs >/dev/null 2>&1 || true
  for p in $pkgs; do
    local src=""
    if [ -d "$cache/$p" ]; then
      src="$cache/$p"
    elif [ -f "$cache/Makefile" ] && [ "$(basename "${url%.git}")" = "$p" ]; then
      # jerrykuku/luci-app-argon-config 这类仓库的包就在仓库根目录
      src="$cache"
    fi
    [ -n "$src" ] || continue
    rm -rf "package/feeds/istore/$p" "package/feeds/kiddin9/$p" \
           "package/feeds/luci/$p" "package/$p"
    mkdir -p package
    cp -a "$src" "package/$p"
  done
}

cmd_patch_quickstart() {
  log "修正 quickstart 首页与中文"
  local ctrl="package/luci-app-quickstart/luasrc/controller/quickstart.lua"
  [ -f "$ctrl" ] || die "quickstart controller 缺失"
  python3 <<'PY'
import io, os, re
ctrl = 'package/luci-app-quickstart/luasrc/controller/quickstart.lua'
s = io.open(ctrl, encoding='utf-8', errors='replace').read()
s = s.replace('if luci.sys.call("pgrep quickstart >/dev/null") == 0 then', 'if true then', 1)
s = s.replace('luci.http.redirect(luci.dispatcher.build_url("admin", "status"))',
              'luci.template.render("quickstart/home")', 1)
s, n = re.subn(
    r'entry\(\{"admin", "quickstart"\}, template\("quickstart/home"\)[^\n]*?\)\.leaf = true',
    'entry({"admin", "quickstart"}, template("quickstart/home"), _("首页"), 1).leaf = true', s)
s = re.sub(r'i18n\.translate\(\s*["\']quickstart_vue_lang["\']\s*\)', '"zh-cn"', s)
s = s.replace('_("NetworkGuide")', '"网络向导"').replace('_("NetworkPort")', '"网口配置"')
s = s.replace('_("QuickStart")', '"快速启动"')
io.open(ctrl, 'w', encoding='utf-8', newline='\n').write(s)
if n == 0:
    print('::warning::[zero-common] quickstart controller entry 未匹配到，首页可能不生效')

for root, _, files in os.walk('package/luci-app-quickstart'):
    for fn in files:
        p = os.path.join(root, fn)
        if not (p.endswith('.htm') or p.endswith('.json')):
            continue
        try:
            t = io.open(p, encoding='utf-8', errors='replace').read()
        except Exception:
            continue
        old = t
        t = re.sub(r'i18n\.translate\(\s*["\']quickstart_vue_lang["\']\s*\)', '"zh-cn"', t)
        t = t.replace('"title": "QuickStart"', '"title": "快速启动"')
        t = t.replace('_("NetworkGuide")', '"网络向导"').replace('_("NetworkPort")', '"网口配置"')
        if t != old:
            io.open(p, 'w', encoding='utf-8', newline='\n').write(t)
PY
  grep -q 'template("quickstart/home"), _("首页"), 1' "$ctrl" \
    || die "quickstart 首页 entry 未生效"

  # 首页启动器加入 iStore 快捷入口
  local launcher
  launcher="$(find package -type f \( -path '*/quickstart/home-launcher.json' \
    -o -path '*/etc/quickstart/home-launcher.json' \) 2>/dev/null | head -n1 || true)"
  if [ -n "$launcher" ]; then
    python3 - "$launcher" <<'PY'
import json, sys
p = sys.argv[1]
try:
    with open(p, encoding='utf-8') as f:
        d = json.load(f)
except Exception as e:
    print('::warning::[zero-common] home-launcher.json 解析失败: %s' % e)
    sys.exit(0)
v = d.setdefault('value', {})
fav = v.setdefault('favorites', [])
links = v.setdefault('links', [])
lid = 'user-link:istore'
if lid not in fav:
    fav.insert(0, lid)
if not any(x.get('id') == lid for x in links):
    links.insert(0, {'id': lid, 'name': 'iStore 软件中心',
                     'url': 'http://localhost/cgi-bin/luci/admin/services/store',
                     'glyph': 'store'})
with open(p, 'w', encoding='utf-8', newline='\n') as f:
    json.dump(d, f, ensure_ascii=False, separators=(',', ':'))
PY
  fi
}

cmd_uci_defaults() {
  log "写入默认主题/中文/quickstart uci-defaults"
  mkdir -p files/etc/uci-defaults
  cat > files/etc/uci-defaults/zzz-zero-defaults <<'SH'
#!/bin/sh
# Glowrt 通用首启：argon 主题 + 简体中文 + quickstart 首页
uci -q batch <<-EOT
	set luci.main.lang='zh_cn'
	set luci.main.mediaurlbase='/luci-static/argon'
	set luci.themes.Argon='/luci-static/argon'
	set luci.languages.zh_cn='简体中文 (Simplified Chinese)'
	commit luci
EOT
[ -x /etc/init.d/taskd ] && {
	/etc/init.d/taskd enable
	/etc/init.d/taskd start >/dev/null 2>&1 || true
}
[ -x /etc/init.d/quickstart ] && {
	/etc/init.d/quickstart enable
	/etc/init.d/quickstart start >/dev/null 2>&1 || true
}
exit 0
SH
  chmod 755 files/etc/uci-defaults/zzz-zero-defaults
  # 清掉旧 vantage 主题强制脚本，避免覆盖 argon
  rm -f files/etc/uci-defaults/99-luci-theme-vantage \
        files/etc/uci-defaults/99-default-theme \
        files/usr/share/luci/menu.d/zzz-kwrt-homepage.json
}

cmd_prepare() {
  [ -f "$MARKER" ] && { log "prepare 已执行，跳过"; return 0; }
  log "准备 argon / quickstart / iStore / nginx 依赖包"
  mkdir -p "$TOP/.zero-vendor"

  # kiddin9 提供 argon、quickstart、iStore、nginx；jerrykuku 提供 argon-config 兼容包
  KIDDEN9_PKGS="luci-theme-argon luci-app-store luci-lib-taskd luci-lib-xterm taskd luci-app-quickstart quickstart luci-nginx luci-i18n-store-zh-cn"
  JERRY_PKGS="luci-app-argon-config"

  vendor_from "https://github.com/kiddin9/op-packages.git" "main" \
    "$TOP/.zero-vendor/kiddin9-op-packages" $KIDDEN9_PKGS
  vendor_from "https://github.com/jerrykuku/luci-app-argon-config.git" "master" \
    "$TOP/.zero-vendor/luci-app-argon-config" $JERRY_PKGS

  for p in luci-theme-argon quickstart luci-app-quickstart luci-nginx \
           luci-app-store luci-app-argon-config taskd luci-lib-taskd; do
    [ -f "package/$p/Makefile" ] || die "$p vendor 失败"
  done

  # 自定义 Argon 登录背景图：argon 的 ucode 会扫描 background/ 下的
  # jpg/png/webp 随机选一张做登录页背景。把仓库内置背景图放进去。
  local bg_src="$COMMON_DIR/background"
  local bg_dir="package/luci-theme-argon/htdocs/luci-static/argon/background"
  if [ -d "$bg_src" ]; then
    mkdir -p "$bg_dir"
    local f
    for f in "$bg_src"/*.png "$bg_src"/*.jpg "$bg_src"/*.jpeg \
             "$bg_src"/*.webp "$bg_src"/*.gif; do
      [ -f "$f" ] || continue
      cp -f "$f" "$bg_dir/"
    done
    log "已安装 $(find "$bg_dir" -maxdepth 1 -type f \( -name '*.png' -o -name '*.jpg' -o -name '*.webp' \) | wc -l) 张自定义登录背景图"
  fi

  # iStore 的 Makefile 带 @(x86_64||aarch64) 架构约束，defconfig 会静默丢包
  sed -i 's#@(x86_64||aarch64) ##' package/luci-app-store/Makefile
  grep -q '@(x86_64||aarch64)' package/luci-app-store/Makefile \
    && die "iStore 架构约束未去掉"

  # 0.18.0-r1-r53 这种双 -r 版本号在 APK/IPK 下都不合法，统一成 0.18.0
  sed -i 's/^\(PKG_VERSION:=\).*-r1$/\10.18.0/' package/luci-app-quickstart/Makefile
  grep -qE '^PKG_VERSION:=0\.18\.0$' package/luci-app-quickstart/Makefile \
    || die "luci-app-quickstart 版本号未修正"

  # quickstart 依赖 shadow-useradd，25.12 只有 shadow-utils 子包
  sed -i 's/+shadow-useradd //' package/quickstart/Makefile 2>/dev/null || true

  cmd_patch_quickstart

  # >=128M 机型注入 iStore / ttyd / nginx（按 DEVICE_PACKAGES，避免小闪存撑爆）
  local mks
  mks="$(find target/linux -type f -path '*/image/*.mk' 2>/dev/null | sort | tr '\n' ' ')"
  [ -n "$mks" ] || die "没有找到 target/linux/*/image/*.mk"
  python3 devices/common/inject-extra-128m.py $mks

  cmd_uci_defaults
  mkdir -p "$(dirname "$MARKER")"
  : > "$MARKER"
  log "prepare 完成"
}

cmd_prebuild_lmo_tools() {
  # 独立中文包由 luci.mk 生成，po2lmo/jsmin 必须可用
  [ -x staging_dir/host/bin/po2lmo ] && return 0
  local lbsrc=""
  local d
  for d in feeds/kiddin9/luci-base/src feeds/luci/modules/luci-base/src; do
    [ -f "$d/Makefile" ] && [ -f "$d/po2lmo.c" ] && { lbsrc="$d"; break; }
  done
  [ -n "$lbsrc" ] || return 0
  log "预编译 po2lmo / jsmin: $lbsrc"
  make -C "$lbsrc" clean po2lmo jsmin >/dev/null 2>&1 || true
  if [ -f "$lbsrc/po2lmo" ] && [ -f "$lbsrc/jsmin" ]; then
    mkdir -p staging_dir/host/bin
    cp -f "$lbsrc/po2lmo" "$lbsrc/jsmin" staging_dir/host/bin/
    chmod +x staging_dir/host/bin/po2lmo staging_dir/host/bin/jsmin
  fi
}

cmd_config() {
  [ -f "$MARKER" ] || cmd_prepare
  log "写入通用软件包配置到 $CFG"
  mkdir -p "$(dirname "$CFG")"
  touch "$CFG"
  if [ -f "$PACKAGES_COMMON" ]; then
    while IFS= read -r pkg || [ -n "$pkg" ]; do
      pkg="$(printf '%s' "$pkg" | tr -d '\r' | sed 's/[[:space:]]*$//')"
      case "$pkg" in ''|'#'*) continue ;; esac
      case "$pkg" in -*)
        grep -qxF "${pkg}=y" "$CFG" || echo "${pkg}=y" >> "$CFG"
        continue
        ;;
      esac
      grep -qE "^CONFIG_PACKAGE_${pkg}=[ym]$" "$CFG" || echo "CONFIG_PACKAGE_${pkg}=y" >> "$CFG"
    done < "$PACKAGES_COMMON"
  fi
  grep -qE '^CONFIG_LUCI_LANG_zh_Hans=y$' "$CFG" || echo 'CONFIG_LUCI_LANG_zh_Hans=y' >> "$CFG"
  # 统一 IPK/opkg：关闭 APK 并确保 opkg 包选中
  sed -i 's/^CONFIG_USE_APK=y$/CONFIG_USE_APK=n/' "$CFG"
  grep -qE '^CONFIG_USE_APK=n$' "$CFG" || echo 'CONFIG_USE_APK=n' >> "$CFG"
  grep -qE '^CONFIG_PACKAGE_opkg=y$' "$CFG" || echo 'CONFIG_PACKAGE_opkg=y' >> "$CFG"
  # 全量中文包候选，Kconfig 会只保留已选应用的语言包
  if [ -f tmp/.config-package.in ]; then
    awk '/^[[:space:]]*config PACKAGE_luci-i18n-.+-zh-cn$/{print "CONFIG_"$2"=y"}' \
      tmp/.config-package.in >> "$CFG"
  fi
  cmd_prebuild_lmo_tools
}

force_on() {
  local p="$1" k="CONFIG_PACKAGE_$1"
  grep -qE "^${k}=y$" "$CFG" && return 0
  if [ -f tmp/.config-package.in ] \
     && ! grep -qE "^[[:space:]]*config ${k}$" tmp/.config-package.in 2>/dev/null; then
    return 0
  fi
  sed -i "s|^# ${k} is not set$|${k}=y|" "$CFG"
  grep -qE "^${k}=y$" "$CFG" || echo "${k}=y" >> "$CFG"
}

cmd_force() {
  log "defconfig 后强制写回核心包"
  local p
  for p in luci luci-base luci-compat luci-mod-admin-full \
           rpcd uhttpd uhttpd-mod-ubus luci-theme-argon luci-app-argon-config \
           luci-app-quickstart quickstart luci-lua-runtime; do
    force_on "$p"
  done
  for p in luci-i18n-base-zh-cn luci-i18n-argon-config-zh-cn luci-i18n-ttyd-zh-cn; do
    force_on "$p"
  done
  # IPK：确保 opkg 在、APK 关
  sed -i 's/^CONFIG_USE_APK=y$/CONFIG_USE_APK=n/' "$CFG"
  grep -qE '^CONFIG_USE_APK=n$' "$CFG" || echo 'CONFIG_USE_APK=n' >> "$CFG"
  force_on opkg
  grep -qE '^CONFIG_LUCI_LANG_zh_Hans=y$' "$CFG" || echo 'CONFIG_LUCI_LANG_zh_Hans=y' >> "$CFG"
  cmd_uci_defaults
}

# mtk798x（mediatek filogic / mt798x）WiFi 必选包：配置层强制校验，杜绝「编译绿但没无线」
check_mtk798x_wifi() {
  local target_mtk=0 p
  grep -qE '^CONFIG_TARGET_mediatek_filogic=y$' "$CFG" && target_mtk=1
  grep -qE '^CONFIG_TARGET_mediatek_mt798x=y$' "$CFG" && target_mtk=1
  [ "$target_mtk" -eq 1 ] || return 0
  # 闭源 mt_wifi 栈（S20 这类）与开源 mt76 栈二选一，满足其一即可
  if pkg_on kmod-mt_wifi || pkg_on luci-app-mtwifi-cfg; then
    log "mtk798x WiFi：使用闭源 mt_wifi 栈"
    for p in wifi-scripts wireless-regdb; do
      pkg_on "$p" \
        || { echo "::error::[zero-common] mtk798x 闭源 WiFi 缺 ${p}"; missing=1; }
    done
    return 0
  fi
  # 驱动/固件/脚本可以是 =m（内核模块），只要选中即可，不要求 =y
  for p in kmod-mt7915e wifi-scripts wireless-regdb; do
    pkg_on "$p" \
      || { echo "::error::[zero-common] mtk798x WiFi 必需包 ${p} 未进 .config，刷机后无无线"; missing=1; }
  done
  # iwinfo 只影响 LuCI 状态页的无线信息展示，新版常由 luci 依赖带入而不显式出现在 .config；
  # 驱动与 wpad 均已就位，缺它不影响无线启用，故降级为 warning，避免误判整机构建失败。
  pkg_on iwinfo || echo "::warning::[zero-common] iwinfo 未选中（无线功能不受影响）"
  grep -qE '^CONFIG_PACKAGE_(wpad-basic-mbedtls|wpad-openssl|wpad-wolfssl|hostapd)=[ym]$' "$CFG" \
    || { echo "::error::[zero-common] mtk798x 缺 wpad/hostapd，WiFi 无法启用"; missing=1; }
  log "mtk798x WiFi：开源 mt76 栈校验通过"
}

cmd_verify() {
  log "校验配置与产物"
  local missing=0 p
  for p in luci luci-base luci-compat luci-mod-admin-full rpcd uhttpd uhttpd-mod-ubus \
           luci-theme-argon luci-app-argon-config luci-app-quickstart quickstart luci-lua-runtime; do
    grep -qE "^CONFIG_PACKAGE_${p}=y$" "$CFG" || { echo "::error::[zero-common] ${p} 未进 .config"; missing=1; }
  done
  grep -qE '^CONFIG_LUCI_LANG_zh_Hans=y$' "$CFG" || { echo "::error::[zero-common] 中文开关未生效"; missing=1; }
  # IPK 强校验：APK 必须关、opkg 必须在
  apk_off || { echo "::error::[zero-common] CONFIG_USE_APK 未关闭（仍在用 APK）"; missing=1; }
  grep -qE '^CONFIG_PACKAGE_opkg=y$' "$CFG" || { echo "::error::[zero-common] opkg 未选中，不会有 ipk 包"; missing=1; }
  [ -f files/etc/uci-defaults/zzz-zero-defaults ] || { echo "::error::[zero-common] zzz-zero-defaults 缺失"; missing=1; }
  grep -q 'luci-static/argon' files/etc/uci-defaults/zzz-zero-defaults || { echo "::error::[zero-common] 默认主题不是 argon"; missing=1; }
  grep -q 'luci.main.lang' files/etc/uci-defaults/zzz-zero-defaults || { echo "::error::[zero-common] 强制中文缺失"; missing=1; }
  # Argon 自定义登录背景（若仓库提供了背景图，应已随 prepare 安装）
  if [ -d "$COMMON_DIR/background" ] && ls "$COMMON_DIR/background"/*.png "$COMMON_DIR/background"/*.jpg >/dev/null 2>&1; then
    [ -f "package/luci-theme-argon/htdocs/luci-static/argon/background/glowrt-login.png" ] \
      || [ -f "package/luci-theme-argon/htdocs/luci-static/argon/background/glowrt-login.jpg" ] \
      || { echo "::warning::[zero-common] 自定义登录背景未安装到 argon background 目录"; }
  fi
  check_mtk798x_wifi
  if [ -n "$BIN" ] && [ -d "$BIN" ]; then
    local mans
    mans="$(find "$BIN" -maxdepth 1 -type f -name '*.manifest' 2>/dev/null | head -8 | tr '\n' ' ')"
    if [ -n "$mans" ]; then
      grep -qs '^luci-theme-argon ' $mans || { echo "::error::[zero-common] manifest 里没有 argon 主题"; missing=1; }
      grep -qs '^luci-app-quickstart ' $mans || { echo "::error::[zero-common] manifest 里没有 quickstart"; missing=1; }
      grep -qs '^luci-compat ' $mans || echo "::warning::[zero-common] manifest 里未见 luci-compat（架构/依赖原因）"
      grep -qs '^opkg ' $mans || { echo "::error::[zero-common] manifest 里没有 opkg（包格式不是 ipk）"; missing=1; }
      if grep -qs '^apk-mbedtls ' $mans; then
        echo "::error::[zero-common] manifest 里仍有 apk-mbedtls，包格式未切成 ipk"; missing=1
      fi
    fi
  fi
  [ "$missing" -eq 0 ] || die "校验失败"
  log "校验通过：argon + LuCI + 中文 + quickstart + IPK 已落地"
}

case "$CMD" in
  prepare) cmd_prepare ;;
  config)  cmd_config ;;
  force)   cmd_force ;;
  verify)  cmd_verify ;;
  *) echo "用法: $0 {prepare|config|force|verify} [源码根目录] [.config] [bin目录]" >&2; exit 2 ;;
esac
