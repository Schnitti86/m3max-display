#!/bin/bash
# m3max: collect everything needed to evaluate a test boot into one report.
# Run after booting the linux-m3max entry:  sudo ./collect-logs.sh
set -uo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
OUT="$D/report-$(date +%Y%m%d-%H%M%S).txt"
[[ $EUID -eq 0 ]] || { echo "Bitte mit sudo starten: sudo $0"; exit 1; }

dt() { # print a DT property as text or hex
    local p=/proc/device-tree/$1
    if [[ -e $p ]]; then printf '%s = ' "$1"; tr '\0' ' ' <"$p" | cat -v | head -c 200; echo; else echo "$1 = (missing)"; fi
}

{
echo "== kernel"; uname -a; cat /proc/cmdline
echo; echo "== build"; cat "/usr/lib/modules/$(uname -r)/m3max-build-info" 2>/dev/null || echo "(kein m3max-build-info: Paket vor build.sh)"
echo; echo "== aura stage2 log (dcpext/dispext/T6034/atc)"
grep -aiE "dcpext|dispext|T6034|atcphy|alias|handoff|refus|bail|fail" /dev/mtd0ro | tail -80
echo; echo "== Bootloader auf der ESP"; . /usr/share/asahi-scripts/functions.sh; mount_sys_esp /run/.m3max-esp >/dev/null; sha256sum /run/.m3max-esp/m1n1/boot.bin "$D/staging/boot.bin"; umount /run/.m3max-esp
echo; echo "== DT: dcpext0 and friends"
for p in soc/dcp@306c00000/status soc/dcp@306c00000/compatible \
         soc/dcp@306c00000/apple,t6030-dcpext-memory-ready \
         soc/dcp@306c00000/memory-region-names soc/dcp@306c00000/apple,firmware-uuid \
         soc/dcp@306c00000/apple,firmware-compat soc/dcp@306c00000/scanout/status \
         soc/dcp@306c00000/piodma/status soc/iommu@305304000/status \
         soc/iommu@305304000/apple,t6030-dispext-handoff soc/iommu@30530c000/status \
         soc/mbox@306c08000/status soc/phy@1303000000/status soc/mux@130304c000/status \
         soc/mux@70304c000/status chosen/asahi,t6034-dispext; do dt "$p"; done
for r in /proc/device-tree/soc/dcp@306c00000/typec-routes/route@*; do dt "${r#/proc/device-tree/}/status"; done
echo; echo "== kernel log (display path)"
journalctl -k -b --no-pager | grep -iE "dcpext|dispext|display-gate|t6034-display|apple-dcp|appledrm|apple-drm|dcp-fabric|dpxbar|crossbar|atcphy|atc-phy|hdmi|hpd|m3max|pcon|306c00000|305304000|130304c000|1303000000|typec|tps6598|cd321x|sn201202x|genpd|unused power|FE domain" | grep -v "RTKit: syslog" | tail -250
echo; echo "== kernel warnings/oops"
journalctl -k -b --no-pager -p warning | grep -vE "RTKit: syslog" | tail -60
echo; echo "== DRM connectors"
for c in /sys/class/drm/card*-*; do echo "$(basename "$c"): $(cat "$c/status" 2>/dev/null) $(head -c 200 "$c/modes" 2>/dev/null | tr '\n' ' ')"; done
echo; echo "== hyprctl"
sudo -u "$REAL_USER" XDG_RUNTIME_DIR=/run/user/$REAL_UID hyprctl monitors all 2>/dev/null | grep -E "^Monitor|description|disabled|availableModes"
echo; echo "== debugfs dcp (if any)"
ls /sys/kernel/debug/dri 2>/dev/null; ls /sys/kernel/debug | grep -iE "dcp|apple" 2>/dev/null
} >"$OUT" 2>&1
chown "$REAL_USER:" "$OUT"
echo "Bericht gespeichert: $OUT"
