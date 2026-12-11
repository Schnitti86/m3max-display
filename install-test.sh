#!/bin/bash
# m3max test install: installs the test kernel as the pacman package linux-m3max
# (so Limine gets an EXTRA entry; linux-aurora stays the default) and the
# patched aura bootloader. The ESP's m1n1/boot.bin.old always stays the
# ORIGINAL bootloader (see NOTFALL.md). Undo: rollback.sh
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
K=$(cat "$D/staging/KERNEL_RELEASE")
PKG=$(ls -t "$D"/packaging/linux-m3max/linux-m3max-*.pkg.tar.* | head -1)
[[ $EUID -eq 0 ]] || { echo "Bitte mit sudo starten: sudo $0"; exit 1; }
. /usr/share/asahi-scripts/functions.sh

echo "== 1/4 Sicherung des Original-Bootloaders"
mkdir -p "$D/backup"
if [[ ! -s "$D/backup/boot.bin.orig" ]]; then
    mount_sys_esp /run/.m3max-esp
    cp /run/.m3max-esp/m1n1/boot.bin "$D/backup/boot.bin.orig"
    umount /run/.m3max-esp
fi
sha256sum "$D/backup/boot.bin.orig"

echo "== 2/4 Testkernel $K als Paket installieren"
pacman -Qq linux-m3max &>/dev/null || rm -rf "/usr/lib/modules/$K"   # loose copy from an earlier run
pacman -U --noconfirm "$PKG"

echo "== 3/4 Limine-Eintrag pruefen"
limine-mkinitcpio linux-m3max
grep -q "linux-m3max" /boot/efi/limine.conf && echo "OK: Eintrag linux-m3max ist im Startmenue" \
    || { echo "FEHLER: kein Eintrag linux-m3max in limine.conf"; exit 1; }

echo "== 4/4 Gepatchten Bootloader installieren"
env M1N1="$D/aura/build/aura.bin" DTBS="$D/staging/dtbs/*.dtb" \
    CONFIG="$D/staging/m1n1.conf" update-m1n1
mount_sys_esp /run/.m3max-esp
cp "$D/backup/boot.bin.orig" /run/.m3max-esp/m1n1/boot.bin.old   # emergency copy = original
cmp -s "$D/staging/boot.bin" /run/.m3max-esp/m1n1/boot.bin && echo "OK: Test-Bootloader aktiv" \
    || echo "HINWEIS: boot.bin weicht vom Testpaket ab (Groesse $(stat -c %s /run/.m3max-esp/m1n1/boot.bin))"
umount /run/.m3max-esp

echo
"$D/boot-menu.sh" on
echo
m3max_checkpoint "m3max: Testkernel $(pacman -Q linux-m3max | cut -d" " -f2) + Test-Bootloader installiert"
echo
echo "FERTIG. Neu starten: das Startmenue steht jetzt 15 s, dort linux-m3max waehlen."
