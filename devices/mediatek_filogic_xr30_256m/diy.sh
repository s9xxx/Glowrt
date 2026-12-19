#!/bin/bash
# CMCC XR30 / RAX3000M NAND 256M / 250.5MB 硬改版机型注入。
# 复用 mediatek_filogic_cmcc_mt7981 配方的 DTS 与 4 机型注入 diy.sh（单一来源），
# 再把两台 NAND 设备的 ubi 分区与 IMAGE_SIZE 扩到 256M / 250.5MB。
# WiFi：沿用 cmcc 配方的 kmod-mt7915e + mt7981-firmware（在 .config 内）。
set -euo pipefail

SRC="devices/mediatek_filogic_cmcc_mt7981"
[ -f "$SRC/diy.sh" ] || { echo "::error::缺少 $SRC/diy.sh"; exit 1; }

# 1) 先落位 CMCC 配方的 DTS（diy/ 内是 target/linux/mediatek/dts 等覆盖文件）
if [ -d "$SRC/diy" ]; then
  cp -Rf "$SRC/diy/." ./ 2>/dev/null || true
fi
# 2) 注入 4 个 CMCC 设备块 / platform.sh / 02_network（含 WiFi DEVICE_PACKAGES）
/bin/bash "$SRC/diy.sh"

# 3) 扩分区到 256M / 250.5MB：DTS 的 ubi 分区 + filogic.mk 的 IMAGE_SIZE
python3 - <<'PYEOF'
import io, re
OLD = 'reg = <0x580000 0x7200000>;'   # 原厂 128M：ubi 114MB
NEW = 'reg = <0x580000 0xFA80000>;'
IMG_OLD = 'IMAGE_SIZE := 116736k'
IMG_NEW = 'IMAGE_SIZE := 250880k'

def load(p): return io.open(p, encoding='utf-8', newline='').read()
def save(p, s): io.open(p, 'w', encoding='utf-8', newline='').write(s)

for d in ('mt7981b-cmcc-rax3000m-nand-lede.dts', 'mt7981b-cmcc-xr30-nand.dts'):
    p = 'target/linux/mediatek/dts/' + d
    s = load(p)
    if NEW not in s:
        assert s.count(OLD) == 1, '%s ubi 锚点异常: %d' % (d, s.count(OLD))
        save(p, s.replace(OLD, NEW))
    assert NEW in load(p), '%s 扩展失败' % d
    print('OK %s: ubi -> %s' % (d, NEW))

p = 'target/linux/mediatek/image/filogic.mk'
s = load(p)
for dev in ('cmcc_rax3000m-nand', 'cmcc_xr30-nand'):
    m = re.search(r'define Device/%s\n(.*?)\nendef' % re.escape(dev), s, re.S)
    assert m, 'filogic.mk 找不到 %s 设备块' % dev
    b = m.group(1)
    if IMG_NEW not in b:
        assert b.count(IMG_OLD) == 1, '%s IMAGE_SIZE 锚点异常' % dev
        s = s[:m.start(1)] + b.replace(IMG_OLD, IMG_NEW) + s[m.end(1):]
save(p, s)
assert load(p).count(IMG_NEW) >= 2, 'IMAGE_SIZE 未全部改到位'
print('OK filogic.mk: IMAGE_SIZE -> %s' % IMG_NEW)
PYEOF

# 4) 强校验：分区与 WiFi 驱动必须到位（否则开机无无线/刷写失败）
grep -q 'reg = <0x580000 0xFA80000>;' target/linux/mediatek/dts/mt7981b-cmcc-xr30-nand.dts \
  || { echo "::error::XR30 NAND ubi 分区不是 256M / 250.5MB"; exit 1; }
grep -q 'IMAGE_SIZE := 250880k' target/linux/mediatek/image/filogic.mk \
  || { echo "::error::IMAGE_SIZE 不是 250880k"; exit 1; }
echo "[ok] XR30/RAX3000M NAND 分区已扩到 256M / 250.5MB，WiFi 驱动随 cmcc 配方注入"
