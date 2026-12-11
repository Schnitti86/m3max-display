#!/bin/bash
# m3max: Pruefung vor einem Testboot mit linux-m3max. Aendert nichts.
#
#   sudo ./preflight.sh
#
# Prueft, ob der installierte Testkernel dem zuletzt gebauten entspricht, ob
# die Initramfs danach erzeugt wurde, ob der Limine-Eintrag und die
# Diagnose-Kommandozeile stimmen und ob der Rueckweg (linux-aurora als
# Standard, Original-Bootloader als boot.bin.old) da ist. Jede Zeile ist OK,
# WARN oder FEHLER; bei FEHLER nicht neu starten.
set -uo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
[[ $EUID -eq 0 ]] || { echo "Bitte mit sudo starten: sudo $0"; exit 1; }
. /usr/share/asahi-scripts/functions.sh

K=$(cat "$D/staging/KERNEL_RELEASE")
MODDIR=/usr/lib/modules/$K

echo "== Testkernel $K"
PKG=$(ls -t "$D"/packaging/linux-m3max/linux-m3max-*.pkg.tar.* 2>/dev/null | head -1)
built=$(basename "${PKG:-none}" | sed -E 's/^linux-m3max-(.*)-aarch64\.pkg\.tar\..*/\1/')
inst=$(pacman -Q linux-m3max 2>/dev/null | awk '{print $2}')
if [[ -z $inst ]]; then bad "Paket linux-m3max nicht installiert (sudo ./install-test.sh)"
elif [[ $inst == "$built" ]]; then ok "installiert = zuletzt gebaut ($inst)"
else bad "installiert $inst, gebaut $built: erst sudo ./install-test.sh"; fi

if [[ -f $MODDIR/m3max-build-info ]]; then
    ok "gebaut aus:"
    grep -E '^(built|kernel_head|kernel_patch|aura_head)=' "$MODDIR/m3max-build-info" | sed 's/^/           /'
else
    warn "Paket ohne m3max-build-info (vor build.sh gebaut): Herkunft unbekannt"
fi

src=$D/kernel/drivers/gpu/drm/apple/appledrm.ko
mod=$(find "$MODDIR" -name 'appledrm.ko*' 2>/dev/null | head -1)
if [[ -z $mod ]]; then bad "appledrm.ko fehlt in $MODDIR"
else
    params=$(modinfo -k "$K" -p appledrm 2>/dev/null)
    if grep -q '^m3max_hdmi_skip:' <<<"$params"; then ok "appledrm hat die m3max-Testschalter"
    else bad "appledrm ohne m3max_hdmi_skip: altes Modul installiert"; fi
    if grep -q '^m3max_heartbeat_ms:' <<<"$params"; then ok "appledrm hat Probe-Trace und Herzschlag (Test 6)"
    else bad "appledrm ohne m3max_heartbeat_ms: Paket von Test 6 nicht installiert"; fi
    if grep -q '^m3max_keep_bootfb:' <<<"$params"; then ok "appledrm hat m3max_keep_bootfb (Test 7)"
    else bad "appledrm ohne m3max_keep_bootfb: Paket von Test 7 nicht installiert"; fi
    [[ -f $src && $src -nt $mod ]] && warn "appledrm.ko im Build-Ordner ist neuer als das installierte: stage.sh + install-test.sh vergessen?"
fi

# Test 5: FE-Floor fuer dcpext0 (display-gate ist fest im Kernel)
if grep -aq 'm3max_fe_floor' "$MODDIR/vmlinuz" 2>/dev/null; then ok "Kernel hat den dcpext0-FE-Floor (Test 5)"
else bad "Kernel ohne m3max_fe_floor: altes Paket installiert (stage.sh + install-test.sh)"; fi

img=/boot/initramfs-linux-m3max.img
if [[ ! -f $img ]]; then bad "$img fehlt"
elif [[ -n $mod && $mod -nt $img ]]; then bad "Initramfs aelter als appledrm.ko: sudo limine-mkinitcpio linux-m3max"
else ok "Initramfs $(date -r "$img" '+%d.%m. %H:%M') ist aktuell"; fi

echo "== Startmenue"
conf=/boot/efi/limine.conf
if grep -q 'linux-m3max' "$conf" 2>/dev/null; then ok "Eintrag linux-m3max vorhanden"
else bad "kein Eintrag linux-m3max in $conf"; fi
# Omarchy: "/+Omarchy" is entry 1, its kernels follow as "//linux-…" (UKIs, no vmlinuz path)
first_kernel=$(grep -m1 -oE '^ *//linux-[a-z0-9]+' "$conf" 2>/dev/null | tr -d ' /')
default=$(sed -nE 's/^ *default_entry: *([0-9]+).*/\1/p' "$conf" | head -1)
if [[ $first_kernel == linux-aurora && ${default:-1} -le 2 ]]; then
    ok "linux-aurora ist Standard (default_entry ${default:-1})"
else
    warn "Standard ist evtl. nicht linux-aurora (erster Kernel ${first_kernel:-?}, default_entry ${default:-?})"
fi
if [[ -f /etc/limine-entry-tool.d/50-m3max-debug.conf ]]; then
    ok "Diagnose-Kommandozeile aktiv:"
    sed -n 's/^KERNEL_CMDLINE\[linux-m3max\]=//p' /etc/limine-entry-tool.d/50-m3max-debug.conf \
        | tr ' ' '\n' | grep -E '^(appledrm\.|apple_t6030_display\.|pd_ignore_unused|clk_ignore_unused|initcall_debug|fbcon)' | sed 's/^/           /'
else
    warn "keine Diagnose-Kommandozeile (sudo ./debug-boot.sh on): bei einem Reset sieht man nichts"
fi
timeout=$(sed -nE 's/^ *timeout: *([0-9]+).*/\1/p' "$conf" | head -1)
[[ ${timeout:-0} -ge 5 ]] && ok "Startmenue steht ${timeout} s" \
    || warn "Startmenue nur ${timeout:-?} s sichtbar (sudo ./boot-menu.sh on)"

DROPIN=/etc/limine-entry-tool.d/50-m3max-debug.conf
late=0
grep -qs 'm3max_late=1' "$DROPIN" && late=1
if ((late)); then
    echo "== Test 8 (spaetes Laden mit Flugschreiber)"
    if grep -q 'modprobe.blacklist=appledrm,aurora,apple_isp' "$DROPIN"; then ok "appledrm, aurora, apple_isp werden beim Start nicht geladen"
    else bad "m3max_late=1 ohne modprobe.blacklist: sudo ./late-load.sh on"; fi
    if [[ $(systemctl is-enabled m3max-late-load.service 2>/dev/null) == enabled ]]; then ok "m3max-late-load.service ist eingeschaltet"
    else bad "m3max-late-load.service fehlt: sudo ./late-load.sh on"; fi
    if grep -qs "ExecStart=$D/late-load.sh run" /etc/systemd/system/m3max-late-load.service &&
       grep -qs 'TimeoutStartSec=240' /etc/systemd/system/m3max-late-load.service; then ok "Unit zeigt auf dieses Projekt (Stand Test 8)"
    else bad "Unit ist alt oder zeigt woanders hin: sudo ./late-load.sh on"; fi
    if [[ -x $D/flight-recorder.py ]] && grep -q -- '--on' "$D/flight-recorder.py" &&
       "$D/flight-recorder.py" /run/.m3max-fr-test 0.1 --on x /dev/null=1 2>/dev/null &&
       [[ -s /run/.m3max-fr-test ]]; then ok "Flugschreiber startet und schreibt"
    else bad "flight-recorder.py startet nicht"; fi
    rm -f /run/.m3max-fr-test
    uki=$(find /boot/efi -iname '*m3max*.efi' 2>/dev/null | head -1)
    if [[ -n $uki ]]; then
        if grep -aq 'm3max_late=1' "$uki"; then ok "Startdatei enthaelt m3max_late=1"
        else bad "Startdatei ohne m3max_late=1: sudo ./late-load.sh on"; fi
    fi
elif [[ $(systemctl is-enabled m3max-late-load.service 2>/dev/null) == enabled ]]; then
    echo "== Test 8"
    warn "m3max-late-load.service ist an, die Kommandozeile hat aber kein m3max_late=1 (Unit laeuft dann nicht)"
fi

flight=0
grep -qs 'm3max_flight=1' "$DROPIN" && flight=1
if ((flight)); then
    echo "== Test 9 (Flugschreiber im Initramfs)"
    listing=$(m3max_initrd_listing || true)
    if grep -q '^usr/bin/m3max-flight$' <<<"$listing" &&
       grep -q 'sysinit.target.wants/m3max-flight.service' <<<"$listing"; then ok "Flugschreiber steckt im Initramfs"
    else bad "Flugschreiber fehlt im Initramfs: sudo ./flight.sh on"; fi
    uki=$(find /boot/efi -iname '*m3max*.efi' 2>/dev/null | head -1)
    if [[ -n $uki ]]; then
        if grep -aq 'm3max_flight=1' "$uki"; then ok "Startdatei enthaelt m3max_flight=1"
        else bad "Startdatei ohne m3max_flight=1: sudo ./flight.sh on"; fi
    fi
    if [[ -d /boot/m3max-flight ]]; then ok "Logs landen in /boot/m3max-flight"
    else bad "/boot/m3max-flight fehlt: sudo ./flight.sh on"; fi
fi

echo "== Rueckweg"
mount_sys_esp /run/.m3max-pre >/dev/null 2>&1
if [[ -f /run/.m3max-pre/m1n1/boot.bin.old ]] && cmp -s /run/.m3max-pre/m1n1/boot.bin.old "$D/backup/boot.bin.orig"; then
    ok "m1n1/boot.bin.old = Original-Bootloader (NOTFALL.md)"
else
    bad "m1n1/boot.bin.old fehlt oder ist nicht das Original"
fi
if cmp -s /run/.m3max-pre/m1n1/boot.bin "$D/staging/boot.bin"; then ok "Test-Bootloader aktiv"
else warn "aktiver Bootloader ist nicht der aus staging/ (Systemupdate?): sudo ./install-test.sh"; fi
umount /run/.m3max-pre 2>/dev/null

echo
if ((fail)); then echo "NICHT neu starten: erst die FEHLER-Zeilen beheben."; exit 1; fi
if ((flight)); then cat <<'EOF'
Bereit fuer Test 9. Ablauf:
  1. Alle Kabel ab. Neustart, im Menue linux-m3max waehlen. Nicht filmen.
  2. Passwortabfrage kommt: einloggen. Bleibt er stehen: 60 s warten
     (startet meist von selbst neu), sonst Einschaltknopf gedrueckt halten.
  3. Mit dem Standardeintrag (linux-aurora) starten.
  4. Im Projektordner: ./flight.sh show
EOF
exit 0; fi
if ((late)); then cat <<'EOF'
Bereit fuer Test 8. Ablauf:
  1. Alle Kabel ab (auch Dell und HDMI). Neustart, im Menue linux-m3max waehlen.
  2. Passwort eingeben. Danach laedt die Maschine appledrm von selbst; der
     Bildschirm bleibt dabei bis zu 1 Minute still (kein Text). Nichts tun.
  3a. Reset (Apple-Logo): im Menue linux-aurora starten lassen (Standard).
  3b. Anmeldebildschirm erscheint: anmelden, 1 Minute warten, dann neu starten
      in linux-aurora.
  4. Im Projektordner: ./late-load.sh show   (Filmen ist nicht noetig)
EOF
exit 0; fi
cat <<'EOF'
Bereit. Ablauf:
  1. Alle Kabel ab. Neustart, im Menue linux-m3max waehlen.
  2. Handy bereit: bei einem Reset die letzten Zeilen fotografieren
     (wichtig: alle Zeilen mit "m3max: step").
  3. Passwortabfrage erscheint -> anmelden, dann TB-Kabel zum Dell, dann HDMI.
  4. sudo ./collect-logs.sh (im Projektordner)
EOF
