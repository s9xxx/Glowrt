#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""给闪存 >= 128M 的设备注入 Glowrt 扩展包。

判定规则：
  - IMAGE_SIZE >= 128m -> 注入
  - 没有 IMAGE_SIZE（eMMC / UBI / NAND 大容量）-> 注入
  - IMAGE_SIZE < 128m -> 跳过
  - *-common 父定义跳过，避免小容量子机型继承大包

注入内容（DEVICE_PACKAGES）：
  luci-app-store / taskd / luci-lib-taskd / xz-utils  iStore 软件中心及守卫依赖
  luci-app-ttyd / luci-i18n-ttyd-zh-cn              Web 终端及中文
  luci-nginx                                        Nginx Web 后台
  -uhttpd -uhttpd-mod-ubus                          避免与 nginx 抢 80 端口
"""
import os
import re
import sys

BASE = [
    'luci-app-store', 'taskd', 'luci-lib-taskd', 'luci-lib-xterm', 'xz-utils',
    'luci-app-ttyd', 'luci-i18n-ttyd-zh-cn', 'luci-nginx',
    '-uhttpd', '-uhttpd-mod-ubus',
]
OPTIONAL = ['luci-i18n-store-zh-cn']

DEFINE_RE = re.compile(r'^define Device/([A-Za-z0-9_.\-]+)\s*$')
ENDEF_RE = re.compile(r'^endef\s*$')
SIZE_RE = re.compile(r'IMAGE_SIZE\s*:?=\s*(\S+)')
MIN_KB = 128 * 1024


def size_to_kb(value):
    m = re.match(r'\s*(\d+)\s*([kKmMgG])', value or '')
    if not m:
        return None
    return int(m.group(1)) * {'k': 1, 'm': 1024, 'g': 1024 * 1024}[m.group(2).lower()]


def optional_payload(root):
    have = []
    for base in ('feeds', 'package'):
        for dirpath, dirs, _ in os.walk(os.path.join(root, base)):
            for pkg in OPTIONAL:
                if pkg in dirs and pkg not in have:
                    have.append(pkg)
    return have


def process(path, root):
    with open(path, encoding='utf-8', errors='surrogateescape') as f:
        lines = f.read().split('\n')
    payload = BASE + optional_payload(root)
    out, injected, small, already = [], [], [], []
    i = 0
    while i < len(lines):
        m = DEFINE_RE.match(lines[i])
        if not m:
            out.append(lines[i])
            i += 1
            continue
        name = m.group(1)
        block = [lines[i]]
        i += 1
        while i < len(lines) and not ENDEF_RE.match(lines[i]):
            block.append(lines[i])
            i += 1
        endef = lines[i] if i < len(lines) else 'endef'
        i += 1
        body = '\n'.join(block)
        sm = SIZE_RE.search(body)
        kb = size_to_kb(sm.group(1)) if sm else None
        big = (kb is None) or (kb >= MIN_KB)
        skip = name.endswith('-common') or name.endswith('_common')
        if 'luci-app-store' in body or 'luci-nginx' in body:
            already.append(name)
        elif big and not skip:
            block.append('  DEVICE_PACKAGES += ' + ' '.join(payload))
            injected.append(name)
        elif big and skip:
            pass
        else:
            small.append('%s(%s)' % (name, sm.group(1) if sm else '?'))
        out.extend(block)
        out.append(endef)
    with open(path, 'w', encoding='utf-8', newline='\n', errors='surrogateescape') as f:
        f.write('\n'.join(out))
    print('[%s] >=128M 注入 %d 台' % (path, len(injected)))
    if already:
        print('  已存在，跳过 %d 台' % len(already))
    if small:
        print('  <128M 跳过 %d 台' % len(small))
    return True


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    root = os.getcwd()
    ok = True
    for path in argv[1:]:
        try:
            ok = process(path, root) and ok
        except Exception as e:
            print('::error::处理 %s 失败: %s' % (path, e))
            ok = False
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main(sys.argv))
