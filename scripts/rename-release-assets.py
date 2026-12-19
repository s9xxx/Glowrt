#!/usr/bin/env python3
"""统一 Release 固件文件名为 Glowrt-25.12.6-<设备名>-<YYYYMMDD>-<固件类型>.<ext>

用法: python3 rename-release-assets.py <目录> <日期YYYYMMDD> [默认设备名]

规则:
- 固件文件原文件名形如:
    Glowrt-mediatek-filogic-philips_hy3000-squashfs-sysupgrade.bin
    openwrt-ramips-mt7621-device-squashfs-factory.bin
    glowrt-xxx.bin
  解析出 <设备名> 与 <固件类型>（sysupgrade/factory/initramfs/...），
  重命名为 Glowrt-25.12.6-<设备名>-<日期>-<固件类型>.<ext>。
- 单设备 workflow 传 [默认设备名]；文件名里能解析出设备时优先用文件名的。
- 非固件文件（manifest / *.buildinfo / profiles.json / sha256sums* / packages*）保持不变。
- 幂等：已是 Glowrt-25.12.6- 前缀的跳过。
"""
import os, re, sys

VERSION = '25.12.6'
PREFIX = f'Glowrt-{VERSION}-'
# 固件类型关键字（出现在设备名之后、扩展名之前）
TYPE_WORDS = ('sysupgrade', 'squashfs-sysupgrade', 'squashfs-factory', 'factory',
              'initramfs-kernel', 'initramfs', 'kernel', 'rootfs', 'sdcard',
              'squashfs', 'ubi', 'trx', 'chk', 'webflash', 'stock', 'ubootmod')
FW_EXT = ('.bin', '.itb', '.img', '.gz', '.ubi', '.tar', '.vmdk', '.zip', '.trx', '.chk')

def keep_unchanged(name):
    return bool(re.search(r'(^sha256sums|buildinfo$|\.buildinfo$|\.manifest$|profiles\.json$|^packages)', name))

def main():
    if len(sys.argv) < 3:
        print('usage: rename-release-assets.py <dir> <YYYYMMDD> [default-device]', file=sys.stderr)
        sys.exit(2)
    d, date = sys.argv[1], sys.argv[2]
    default_dev = sys.argv[3] if len(sys.argv) > 3 else None

    for name in sorted(os.listdir(d)):
        src = os.path.join(d, name)
        if not os.path.isfile(src) or name.startswith(PREFIX) or keep_unchanged(name):
            continue
        stem, ext = os.path.splitext(name)
        # 复合扩展名: .img.gz / .tar.gz / .img.gz 等，作为整体后缀
        compound = False
        if stem.lower().endswith(('.img', '.tar', '.vmdk')) and ext.lower() in ('.gz', '.xz', '.zst', '.bz2'):
            base, second = os.path.splitext(stem)
            stem, ext = base, second + ext
            compound = True
        if ext.lower() not in FW_EXT and not compound:
            continue

        # 去掉发行版与目标前缀: Glowrt-mediatek-filogic-DEVICE-TYPE
        s = re.sub(r'^(?:openwrt|glowrt|immortalwrt|lede)-', '', stem, flags=re.I)
        # 去掉常见 target/子目标段（ mediatek-filogic, ramips-mt7621, x86-64 等）
        s = re.sub(r'^(?:mediatek|ramips|qualcommax|qualcommbe|ipq806x|ath79|armsr|amlogic|rockchip|sunxi|mvebu|airoha|x86)[-_][\w-]*?-', '', s, flags=re.I)

        # 从尾部识别固件类型
        fwtype = ''
        devpart = s
        for tw in sorted(TYPE_WORDS, key=len, reverse=True):
            if s.endswith('-' + tw):
                fwtype = tw
                devpart = s[:-(len(tw) + 1)]
                break
        device = devpart or (default_dev or 'device')
        device = re.sub(r'[^\w.-]', '_', device)

        new = f'{PREFIX}{device}-{date}' + (f'-{fwtype}' if fwtype else '') + ext
        dst = os.path.join(d, new)
        if dst == src:
            continue
        if os.path.exists(dst):
            os.remove(dst)
        os.rename(src, dst)
        print(f'RENAME {name} -> {new}')

if __name__ == '__main__':
    main()
