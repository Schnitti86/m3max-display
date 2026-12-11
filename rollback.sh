#!/bin/bash
# m3max rollback: stock bootloader (rebuilt from the installed aura package
# exactly as pacman would) and removal of the test kernel package.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
[[ $EUID -eq 0 ]] || { echo "Bitte mit sudo starten: sudo $0"; exit 1; }
echo "== Standard-Bootloader wiederherstellen"
"$D/persist.sh" off --no-rebuild >/dev/null   # sonst baut update-m1n1 wieder den Test-Bootloader
update-m1n1
echo "== Testkernel entfernen"
# Kernel releases this project installs, as exact names (never a pattern):
# the published build, the staged build the PKGBUILD packs
# (staging/KERNEL_RELEASE) and whatever the installed package owns, asked
# before pacman removes it. pacman removes the package's own files; below
# only what it leaves (files it does not own, e.g. a "build" link) or a loose
# copy from an earlier manual install goes.
rels=("7.3.0-m3max+")
if [[ -r $D/staging/KERNEL_RELEASE ]]; then rels+=("$(<"$D/staging/KERNEL_RELEASE")"); fi
if pacman -Qq linux-m3max &>/dev/null; then
    while IFS= read -r p; do
        p=${p#/usr/lib/modules/}
        rels+=("${p%/}")
    done < <(pacman -Qlq linux-m3max | grep -E '^/usr/lib/modules/[^/]+/$' || true)
    pacman -R --noconfirm linux-m3max
fi
relre='^[0-9][0-9A-Za-z._-]*-m3max[+]?$'
for rel in "${rels[@]}"; do
    [[ -n $rel ]] || continue
    [[ $rel =~ $relre ]] || { warn "unerwarteter Kernelname '$rel', bleibt"; continue; }
    dir=/usr/lib/modules/$rel
    [[ -d $dir && ! -L $dir ]] || continue
    if owner=$(pacman -Qoq "$dir/" 2>/dev/null); then
        warn "$dir gehoert zum Paket ${owner//$'\n'/ }, bleibt"
        continue
    fi
    if [[ -f $dir/pkgbase && $(<"$dir/pkgbase") != linux-m3max ]]; then
        warn "$dir ist nicht von linux-m3max (pkgbase), bleibt"
        continue
    fi
    rm -rf -- "$dir"
    ok "Reste entfernt: $dir"
done
rm -f /etc/mkinitcpio.d/linux-m3max.preset /boot/vmlinuz-linux-m3max \
      /boot/initramfs-linux-m3max.img /boot/initramfs-linux-m3max-fallback.img
limine-mkinitcpio
"$D/boot-menu.sh" off
# m3max: Test 8 und Test 9 (spaetes Laden, Flugschreiber) ausbauen
systemctl disable m3max-late-load.service >/dev/null 2>&1 || true
rm -f /etc/systemd/system/m3max-late-load.service \
      /etc/initcpio/install/m3max-flight /etc/mkinitcpio.conf.d/99-m3max-flight.conf \
      /usr/local/lib/m3max/m3max-flight /usr/local/lib/m3max/m3max-flight.service
rmdir /usr/local/lib/m3max 2>/dev/null || true
"$D/debug-boot.sh" off --no-regen >/dev/null 2>&1 || rm -f /etc/limine-entry-tool.d/50-m3max-debug.conf
m3max_checkpoint "m3max: Testkernel und Test-Bootloader entfernt (rollback)"
echo "FERTIG: alles wie vorher."
