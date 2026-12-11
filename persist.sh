#!/bin/bash
# m3max: keep the patched bootloader across system updates.
#
# Every aura or kernel package update runs /usr/bin/update-m1n1 from a pacman
# hook (95-m1n1-install.hook), which rebuilds m1n1/boot.bin from the stock
# files: the external display is gone after the next reboot. update-m1n1 reads
# /etc/default/update-m1n1 first, and that file is a pacman backup file (local
# edits survive package updates). This script builds the tested boot.bin once
# and puts a marked block there that sets M1N1_UPDATE_DISABLED, so the hook
# leaves that boot.bin alone. Pointing M1N1/DTBS at our own files instead
# (first version, 2026-12-09) makes Omarchy's update check fail ("M1N1 ... is
# not owned by aura"); with M1N1_UPDATE_DISABLED its --boot-chain mode treats
# boot.bin as its owner's and skips it. Price: the bootloader no longer follows
# aura or kernel updates until "persist.sh off". A private copy of the tested
# parts is kept so the image can be rebuilt without the project folder.
#
#   sudo ./persist.sh on       copy the tested parts, add the block, rebuild boot.bin
#   sudo ./persist.sh off      remove block and copy, rebuild the stock boot.bin
#   ./persist.sh status        what is active (sudo: also compares the ESP)
#
# The copy lives outside the project folder, so the folder may move or go.
# Nothing here touches the kernel package or the boot menu.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
STORE=/usr/local/lib/m3max/boot
CONF=/etc/default/update-m1n1
BEGIN='# >>> m3max-display (persist.sh): patched bootloader for T6034 dcpext0 >>>'
END='# <<< m3max-display <<<'

need_root() { [[ $EUID -eq 0 ]] || { echo "Bitte mit sudo starten: sudo $0 $1"; exit 1; }; }
has_block() { grep -Fqx -- "$BEGIN" "$CONF" 2>/dev/null; }
drop_block() {
    has_block || return 0
    sed -i "\|^$BEGIN\$|,\|^$END\$|d" "$CONF"
}
esp_compare() {  # esp_compare FILE LABEL: is the ESP's boot.bin this file?
    . /usr/share/asahi-scripts/functions.sh
    mount_sys_esp /run/.m3max-esp >/dev/null
    if cmp -s "$1" /run/.m3max-esp/m1n1/boot.bin; then ok "boot.bin auf der ESP = $2"
    else warn "boot.bin auf der ESP weicht ab von: $2"; fi
    umount /run/.m3max-esp
}

case ${1:-status} in
on)
    need_root on
    for f in "$D/aura/build/aura.bin" "$D/staging/m1n1.conf" "$D/staging/boot.bin" \
             "$D/staging/dtbs/t6034-j514m.dtb"; do
        [[ -s $f ]] || { echo "FEHLER: $f fehlt (erst ./build.sh)"; exit 1; }
    done
    [[ -f $CONF ]] || { echo "FEHLER: $CONF fehlt (kein Omarchy-Mac-Bootpaket?)"; exit 1; }

    echo "== 1/3 Getestete Bootloader-Teile nach $STORE kopieren"
    rm -rf "$STORE"
    install -d "$STORE/dtbs"
    install -m644 "$D/aura/build/aura.bin" "$STORE/aura.bin"
    install -m644 "$D"/staging/dtbs/*.dtb "$STORE/dtbs/"
    install -m644 "$D/staging/m1n1.conf" "$STORE/m1n1.conf"
    [[ -f $D/staging/BUILD_INFO ]] && install -m644 "$D/staging/BUILD_INFO" "$STORE/BUILD_INFO"
    # Sourced by update-m1n1 (sh) through the block below. Only takes over when
    # the copy is complete; otherwise update-m1n1 builds the stock image.
    cat >"$STORE/update-m1n1.conf" <<EOF
# m3max-display: written by persist.sh, removed by "persist.sh off".
if [ -s $STORE/aura.bin ] && [ -s $STORE/dtbs/t6034-j514m.dtb ] && [ -s $STORE/m1n1.conf ]; then
    M1N1_UPDATE_DISABLED=1
fi
EOF

    echo "== 2/3 boot.bin aus der Kopie bauen (wie install-test.sh)"
    drop_block   # sonst steigt update-m1n1 sofort aus
    env M1N1="$STORE/aura.bin" DTBS="$STORE/dtbs/*.dtb" CONFIG="$STORE/m1n1.conf" update-m1n1

    echo "== 3/3 Block in $CONF eintragen (Update-Hook laesst boot.bin in Ruhe)"
    [[ -z $(tail -c1 "$CONF") ]] || echo >>"$CONF"
    cat >>"$CONF" <<EOF
$BEGIN
if [ -r $STORE/update-m1n1.conf ]; then
    . $STORE/update-m1n1.conf
fi
$END
EOF

    esp_compare "$D/staging/boot.bin" "getestetes Testpaket (staging/boot.bin)"
    # Emergency copy on the ESP stays the ORIGINAL bootloader (NOTFALL.md).
    if [[ -s $D/backup/boot.bin.orig ]]; then
        . /usr/share/asahi-scripts/functions.sh
        mount_sys_esp /run/.m3max-esp >/dev/null
        cp "$D/backup/boot.bin.orig" /run/.m3max-esp/m1n1/boot.bin.old
        umount /run/.m3max-esp
        ok "Notfallkopie boot.bin.old = Original"
    fi
    m3max_checkpoint "m3max: Test-Bootloader update-fest eingetragen (persist on)"
    echo
    echo "FERTIG. Ein Update von aura oder linux-aurora laesst diesen Bootloader jetzt unberuehrt."
    echo "Pruefen, was Omarchys Update-Kontrolle dazu sagt (liest nur):"
    echo "  sudo omarchy-apple-silicon-boot-check --boot-chain"
    ;;
off)
    need_root off
    drop_block
    rm -rf "$STORE"
    rmdir /usr/local/lib/m3max 2>/dev/null || true
    if [[ ${2:-} != --no-rebuild ]]; then
        update-m1n1
        echo "OK: Standard-Bootloader steht wieder auf der ESP."
    fi
    m3max_checkpoint "m3max: update-fester Test-Bootloader ausgetragen (persist off)"
    ;;
status)
    if has_block; then ok "Block in $CONF vorhanden"; else warn "kein Block in $CONF: ein Update setzt den Bootloader zurueck"; fi
    if [[ -s $STORE/aura.bin && -s $STORE/dtbs/t6034-j514m.dtb ]]; then
        ok "Kopie in $STORE ($(sed -n 's/^pkgrel=//p' "$STORE/BUILD_INFO" 2>/dev/null || echo '?'))"
        cmp -s "$STORE/aura.bin" "$D/aura/build/aura.bin" 2>/dev/null || warn "Kopie ist nicht der aktuelle Build (aura.bin): nach build.sh erneut 'persist.sh on'"
        cmp -s "$STORE/dtbs/t6034-j514m.dtb" "$D/staging/dtbs/t6034-j514m.dtb" 2>/dev/null || warn "Kopie ist nicht der aktuelle Build (Device-Tree): erneut 'persist.sh on'"
    else
        warn "keine Kopie in $STORE"
    fi
    ls /etc/default/update-m1n1.pacnew >/dev/null 2>&1 && warn "$CONF.pacnew liegt vor: Omarchy hat die Datei geaendert, bitte abgleichen"
    if [[ $EUID -eq 0 && -s $D/staging/boot.bin ]]; then
        esp_compare "$D/staging/boot.bin" "getestetes Testpaket (staging/boot.bin)"
    fi
    ;;
*) echo "Aufruf: sudo $0 on|off   oder   $0 status"; exit 1 ;;
esac
