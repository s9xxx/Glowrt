#!/bin/bash
# HONOR FUR-602 / FUR-603: bind MAC addresses to Factory partition, fix eth0/wifi MAC drift.
# Run from src source root (after baseline checkout, before build).
set -euo pipefail

ROOT="$(pwd)"
NET="$ROOT/target/linux/mediatek/filogic/base-files/etc/board.d/02_network"
UCI_DIR="$ROOT/files/etc/uci-defaults"

[ -f "$NET" ] || { echo "::error::[fur602-mac] missing $NET"; exit 1; }

python3 - "$NET" <<'PY'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding='utf-8', errors='replace').read()

old = '''\thonor,fur-602)
\t\tlan_mac=$(mtd_get_mac_ascii Factory lanMac)
\t\twan_mac=$(macaddr_add "$lan_mac" 1)
\t\tlabel_mac=$wan_mac
'''
new = '''\thonor,fur-602)
\t\t# Factory 0x04=2.4G WiFi MAC(label+2), 0x0a=5G WiFi MAC(label+3).
\t\t# The old ASCII lookup (mtd_get_mac_ascii Factory lanMac) returns empty on
\t\t# this device, so base_mac falls back to random eth0 and MACs drift.
\t\tlabel_mac=$(macaddr_add "$(mtd_get_mac_binary Factory 0x4)" -2)
\t\twan_mac=$label_mac
\t\tlan_mac=$(macaddr_add "$label_mac" 1)
'''
if old not in s:
    raise SystemExit('::error::[fur602-mac] honor,fur-602 block not matched')
s = s.replace(old, new, 1)

old2 = '''\tif [ -f ${b0dat} ] && ! grep -q "MacAddress=" ${b0dat}; then
\t\t\tlocal b0mac="$(macaddr_add "$base_mac" 3)"
\t\t\techo "MacAddress=$b0mac" >> ${b0dat}
\t\tfi
\tif [ -f ${b1dat} ] && ! grep -q "MacAddress=" ${b1dat}; then
\t\t\tlocal b1mac="$(macaddr_add "$base_mac" 4)"
\t\t\techo "MacAddress=$b1mac" >> ${b1dat}
\t\tfi
'''
new2 = '''\t# FUR-602: use the MACs burned into Factory instead of random base_mac.
\tif [ "$board" = "honor,fur-602" ]; then
\t\tb0mac_fix="$(mtd_get_mac_binary Factory 0x4)"
\t\tb1mac_fix="$(mtd_get_mac_binary Factory 0xa)"
\tfi
\tif [ -f ${b0dat} ] && ! grep -q "MacAddress=" ${b0dat}; then
\t\t\tlocal b0mac="${b0mac_fix:-$(macaddr_add "$base_mac" 3)}"
\t\t\techo "MacAddress=$b0mac" >> ${b0dat}
\t\tfi
\tif [ -f ${b1dat} ] && ! grep -q "MacAddress=" ${b1dat}; then
\t\t\tlocal b1mac="${b1mac_fix:-$(macaddr_add "$base_mac" 4)}"
\t\t\techo "MacAddress=$b1mac" >> ${b1dat}
\t\tfi
'''
if old2 not in s:
    raise SystemExit('::error::[fur602-mac] MacAddress block not matched')
s = s.replace(old2, new2, 1)
io.open(p, 'w', encoding='utf-8', newline='\n').write(s)
print('[fur602-mac] 02_network patched to use Factory binary MACs')
PY

mkdir -p "$UCI_DIR"
cat > "$UCI_DIR/zzz-fur602-mac" <<'EOF'
#!/bin/sh
# HONOR FUR-602: pin DSA CPU port eth0 MAC from Factory.
# label MAC = Factory(0x04) - 2; eth0 = label + 1 (LAN port MAC).
. /lib/functions.sh
. /lib/functions/system.sh

board="$(board_name 2>/dev/null)"
[ "$board" = "honor,fur-602" ] || exit 0

base="$(mtd_get_mac_binary Factory 0x4 2>/dev/null)"
[ -n "$base" ] || exit 0
mac="$(macaddr_add "$base" -1)"
[ -n "$mac" ] || exit 0

uci -q delete network.fur602_eth0
uci set network.fur602_eth0=device
uci set network.fur602_eth0.name='eth0'
uci set network.fur602_eth0.macaddr="$mac"
uci commit network

# apply immediately on first boot; netifd will reapply from config on reload
ip link set dev eth0 address "$mac" 2>/dev/null || true
exit 0
EOF
chmod 755 "$UCI_DIR/zzz-fur602-mac"
echo "[fur602-mac] wrote $UCI_DIR/zzz-fur602-mac (eth0 = Factory(0x04)-1)"
