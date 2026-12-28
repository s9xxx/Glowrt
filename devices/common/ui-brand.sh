#!/bin/bash
# Glowrt UI 品牌化：路由器登录图标 + 三处 OpenWrt 文案 + iStore 提到主菜单 + 无线品牌 SSID
# 在 OpenWrt 源码根目录执行；对树内 vendor 的 argon/iStore 包与 wifi-scripts 模板幂等修改。
set -euo pipefail
ROOT="$(cd "${1:-.}" && pwd)"
cd "$ROOT"

# ---- 1) 无线默认 SSID ----
# 25.12 首次启动由 wifi-scripts/lib/wifi/mac80211.uc 生成 /etc/config/wireless，
# 默认 SSID 写死 OpenWrt。这里按 band 注入品牌名：
#   2.4G -> Glowrt-2.4G ; 第一个 5G -> Glowrt-5G ; 第二个 5G -> Glowrt-5G2 ; 6G -> Glowrt-6G
# 名称来自 devices/common/ui-profile.conf（单一事实源）。
SSID_2G="Glowrt-2.4G"
SSID_5G="Glowrt-5G"
SSID_6G="Glowrt-6G"
PROFILE="$ROOT/devices/common/ui-profile.conf"
if [ -f "$PROFILE" ]; then
  . "$PROFILE"
  SSID_2G="${WIFI_SSID_2G:-$SSID_2G}"
  SSID_5G="${WIFI_SSID_5G:-$SSID_5G}"
  SSID_6G="${WIFI_SSID_6G:-$SSID_6G}"
fi
python3 - "$ROOT" "$SSID_2G" "$SSID_5G" "$SSID_6G" <<'PY'
import io, os, sys
root, s2, s5, s6 = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
cands = [
    os.path.join(root, 'package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc'),
    os.path.join(root, 'package/base-files/files/lib/wifi/mac80211.uc'),
]
p = next((x for x in cands if os.path.isfile(x)), None)
if not p:
    print('::warning::[ui-brand] 未找到 mac80211.uc，跳过 WiFi SSID 品牌化')
    raise SystemExit(0)
s = io.open(p, encoding='utf-8', errors='replace').read()
# 默认启用无线：25.12 模板里 disabled='${defaults ? 0 : 1}'，板子无 defaults 时为 1（禁用）。
# 改为固定 0，使刷机后 radio0/radio1 默认开启；不动 SSID 逻辑。
old_dis = "set ${si}.disabled='${defaults ? 0 : 1}'"
new_dis = "set ${si}.disabled='0'"
if old_dis in s:
    s = s.replace(old_dis, new_dis)
    print('[ui-brand] 无线默认启用：disabled=0')
elif new_dis not in s:
    print('::warning::[ui-brand] mac80211.uc 未匹配 disabled 行，无线默认启用未生效')
if 'glowrt_ssid' in s:
    io.open(p, 'w', encoding='utf-8', newline='\n').write(s)
    print('[ui-brand] WiFi SSID 品牌化已应用（幂等跳过）')
    raise SystemExit(0)
out, injected = [], False
for line in s.splitlines(True):
    if not injected and 'band_name = lc(band_name);' in line:
        ind = line[:len(line) - len(line.lstrip())]
        out += [line, '\n',
                ind + 'let glowrt_ssid = "Glowrt";\n',
                ind + 'if (band_name == "2g")\n',
                ind + '\tglowrt_ssid = "%s";\n' % s2,
                ind + 'else if (band_name == "5g") {\n',
                ind + '\tglowrt_5g++;\n',
                ind + '\tif (glowrt_5g == 1)\n',
                ind + '\t\tglowrt_ssid = "%s";\n' % s5,
                ind + '\telse\n',
                ind + '\t\tglowrt_ssid = "%s" + glowrt_5g;\n' % s5,
                ind + '}\n',
                ind + 'else if (band_name == "6g")\n',
                ind + '\tglowrt_ssid = "%s";\n' % s6]
        injected = True
    else:
        out.append(line)
s = ''.join(out)
if not injected:
    print('::warning::[ui-brand] mac80211.uc 未匹配 band_name 行，SSID 未改')
else:
    s = s.replace('let idx = 0;', 'let idx = 0;\nlet glowrt_5g = 0;', 1)
    old_cands = [
        "set ${si}.ssid='${defaults?.ssid || \"OpenWrt\"}'",
        "set ${si}.ssid='${defaults?.ssid || \"ImmortalWrt\"}'",
    ]
    new = "set ${si}.ssid='${defaults?.ssid || glowrt_ssid}'"
    if any(o in s for o in old_cands):
        for o in old_cands:
            s = s.replace(o, new)
    else:
        print('::warning::[ui-brand] mac80211.uc 未匹配默认 SSID 行，SSID 未改')
    print('[ui-brand] WiFi SSID 已设：2.4G=%s / 5G=%s / 5G2=%s / 6G=%s' % (s2, s5, s5 + '2', s6))
io.open(p, 'w', encoding='utf-8', newline='\n').write(s)
PY

# ---- 2) 路由器登录图标 + Glowrt 文案 + iStore 主菜单 ----
pick() { for d in "$@"; do [ -f "$d/Makefile" ] && { echo "$d"; return 0; }; done; return 1; }

THEME="$(pick package/luci-theme-argon package/feeds/kiddin9/luci-theme-argon)" || { echo "::warning::[ui-brand] 未找到 luci-theme-argon，跳过主题部分"; exit 0; }
STORE="$(pick package/luci-app-store package/feeds/kiddin9/luci-app-store)" || STORE=""

python3 - "$THEME" "$STORE" "$ROOT" <<'PY'
import io, os, re, sys
theme, store, root = sys.argv[1], sys.argv[2], sys.argv[3]

def rw(p, fn):
    if not os.path.isfile(p):
        return False
    s = io.open(p, encoding='utf-8', errors='replace').read()
    n = fn(s)
    if n != s:
        io.open(p, 'w', encoding='utf-8', newline='\n').write(n)
    return True

def patch_sysauth(s):
    s = s.replace("const logo_url = branding.logo ? media + '/branding/' + branding.logo : media + '/img/argon.svg';",
                  "const logo_url = media + '/img/glowrt-router.svg';")
    return s.replace('<span class="brand-text">{{ hostname }}</span>', '<span class="brand-text">Glowrt</span>')

def patch_header(s):
    # 侧栏/顶栏品牌位加路由器图标（复用登录页 glowrt-router.svg）
    # 尺寸放大到 32px，与 Glowrt 字号更协调。
    icon = ('<img src="/luci-static/argon/img/glowrt-router.svg" alt="Glowrt" '
            'style="height:32px;width:32px;vertical-align:middle;margin-right:8px;">')
    brand = '<a class="brand" href="#">' + icon + 'Glowrt</a>'
    brand_title = '<a class="brand" href="#" title="Glowrt">' + icon + 'Glowrt</a>'
    # 先把已带图标但仍是旧尺寸（如 24px）的链接里的 img 统一替换，支持日后调大小
    s = re.sub(r'<img src="/luci-static/argon/img/glowrt-router\.svg"[^>]*>', icon, s)
    # 上游原版（含 hostname）与已品牌化版本都覆盖，保证幂等
    s = s.replace('<a class="brand" href="#">{{ hostname }}</a>', brand)
    s = s.replace('<a class="brand" href="#">Glowrt</a>', brand)
    s = s.replace('<a class="brand" href="#" title="{{ entityencode(hostname, true) }}">{{ hostname }}</a>', brand_title)
    s = s.replace('<a class="brand" href="#" title="Glowrt">{{ hostname }}</a>', brand_title)
    return s.replace('title="{{ entityencode(hostname, true) }}"', 'title="Glowrt"')
def patch_head_meta(s):
    s = s.replace('<title>{{ hostname }}{{', '<title>Glowrt{{')
    return s.replace('content="{{ hostname }} - LuCI"', 'content="Glowrt - LuCI"')

def patch_store(s):
    s = s.replace('local page_index = {"admin", "services", "store", "pages"}',
                  'local page_index = {"admin", "store", "pages"}')
    s = s.replace('entry({"admin", "services", "store"}, call("redirect_index"), _("iStore"), 31).dependent = true',
                  'entry({"admin", "store"}, call("redirect_index"), _("iStore"), 25).dependent = true')
    return s.replace('entry({"admin", "services", "store", "pages"}, call("store_index")).leaf = true',
                     'entry({"admin", "store", "pages"}, call("store_index")).leaf = true')

img_dir = os.path.join(theme, 'htdocs', 'luci-static', 'argon', 'img')
os.makedirs(img_dir, exist_ok=True)
src = os.path.join(root, 'devices/common/ui/glowrt-router.svg')
if os.path.isfile(src):
    io.open(os.path.join(img_dir, 'glowrt-router.svg'), 'wb').write(io.open(src, 'rb').read())

for rel, fn in [('ucode/template/themes/argon/sysauth.ut', patch_sysauth),
                ('ucode/template/themes/argon/header.ut', patch_header),
                ('ucode/template/themes/argon/head_meta.ut', patch_head_meta)]:
    p = os.path.join(theme, rel)
    if os.path.isfile(p):
        rw(p, fn)
    else:
        print('::warning::[ui-brand] 缺少 ' + p)

if store:
    rw(os.path.join(store, 'luasrc/controller/store.lua'), patch_store)
    for base, dirs, files in os.walk(store):
        for f in files:
            if f.endswith(('.htm', '.js', '.json', '.lua', '.uc')):
                rw(os.path.join(base, f), lambda s: s.replace('admin/services/store', 'admin/store'))
PY
echo "[ui-brand] 已应用：路由器图标 + Glowrt 文案 + iStore 主菜单 + WiFi 品牌 SSID"
