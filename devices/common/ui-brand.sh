#!/bin/bash
# Glowrt UI 品牌化：路由器登录图标 + 三处 OpenWrt 文案 + iStore 提到主菜单
# 在 OpenWrt 源码根目录执行；对树内 vendor 的 argon / iStore 包幂等修改。
set -euo pipefail
ROOT="$(cd "${1:-.}" && pwd)"
cd "$ROOT"
pick() { for d in "$@"; do [ -f "$d/Makefile" ] && { echo "$d"; return 0; }; done; return 1; }

THEME="$(pick package/luci-theme-argon package/feeds/kiddin9/luci-theme-argon)" || { echo "::warning::[ui-brand] 未找到 luci-theme-argon，跳过"; exit 0; }
STORE="$(pick package/luci-app-store package/feeds/kiddin9/luci-app-store)" || STORE=""

python3 - "$THEME" "$STORE" "$ROOT" <<'PY'
import io, os, sys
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
    s = s.replace('<a class="brand" href="#">{{ hostname }}</a>', '<a class="brand" href="#">Glowrt</a>')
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
echo "[ui-brand] 已应用：路由器图标 + Glowrt 文案 + iStore 主菜单"
