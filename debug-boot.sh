#!/bin/bash
# m3max: Diagnose-Start fuer den Testkernel linux-m3max.
#
# Der Testkernel mit eingeschaltetem dcpext0 (Paket vom 9.12. 17:22) startet bis
# zum Omarchy-Splash und setzt die Maschine dann zurueck, noch vor der
# Passwortabfrage. Der Splash und "quiet" verdecken, woran er haengt.
# Dieser Eintrag zeigt stattdessen jede Kernelmeldung in grosser Schrift, dazu
# die Debug-Meldungen der Display-, PMP- und Power-Treiber. Die letzten Zeilen
# vor dem Neustart bleiben einige Sekunden stehen: abfotografieren/filmen.
#
#   sudo ./debug-boot.sh on    linux-m3max startet mit Diagnose-Ausgabe
#   sudo ./debug-boot.sh off   linux-m3max wieder mit der normalen Kommandozeile
#
#   sudo ./debug-boot.sh on --verbose   zusaetzlich initcall_debug und alle
#                                        appledrm-Debugmeldungen (viel Text, die
#                                        dcpext0-Zeilen rollen dann schnell weg)
#   sudo ./debug-boot.sh on m3max_hdmi_skip=0   weitere appledrm-Parameter, z. B.
#                                        welche HDMI-Startschritte ausgelassen werden
#                                        (Maske: 1 Ausschalten ohne Monitor,
#                                        2 HPD-Interrupt, 4 HPD lesen; Standard 1)
#   sudo ./debug-boot.sh on pd_ignore_unused    keine ungenutzte Stromdomaene abschalten
#   sudo ./debug-boot.sh on apple_t6030_display.m3max_fe_floor=0
#                                        FE-Floor fuer dcpext0 aus (A/B zu Test 5)
#
# Test 6: ausserdem meldet appledrm jede Probe-Stufe nach den HDMI-Schritten
# ("m3max: probe: ...", 300 ms Pause) und schreibt 60 s lang jede Sekunde
# "m3max: heartbeat N" aus einem Timer. Bleibt der Herzschlag stehen, haengt
# der ganze SoC; laeuft er weiter, wartet nur die Probe.
#
# Test 7: appledrm.m3max_keep_bootfb=1 (Standard) laesst den Boot-Framebuffer
# (simpledrm) stehen. In Test 6 endete die Ausgabe bei "evict boot framebuffer":
# danach hat die Konsole bis zum appledrm-fbdev keinen Bildschirm, der Haenger
# dahinter war unsichtbar. Mit dem Schalter bleibt die Konsole auf simpledrm.
# Gegenprobe: sudo ./debug-boot.sh on m3max_keep_bootfb=0
#
# Standard: jeder HDMI-Startschritt von dcpext0 wird mit "m3max: step N" vor und
# nach dem Schritt gemeldet, mit 300 ms Pause, damit die Zeile vor dem Schritt
# sicher auf dem Bildschirm steht.
#
# linux-aurora (Standard) ist davon nicht betroffen.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
DROPIN=/etc/limine-entry-tool.d/50-m3max-debug.conf
[[ $EUID -eq 0 ]] || { echo "Bitte mit sudo starten: sudo $0 ${1:-on}"; exit 1; }

mode=${1:-on}
shift || true
verbose=0
regen=1
extra=()
for a in "$@"; do
    case $a in
        --verbose) verbose=1 ;;
        --no-regen) regen=0 ;;   # rollback.sh: Paket ist schon weg
        appledrm.*|apple_t6030_display.*) extra+=("$a") ;;
        # Test 5b: Linux schaltet keine ungenutzte Stromdomaene ab
        pd_ignore_unused|clk_ignore_unused) extra+=("$a") ;;
        # Test 8 (late-load.sh): appledrm erst nach der Passwortabfrage laden
        modprobe.blacklist=*|m3max_late=*|m3max_delay=*) extra+=("$a") ;;
        # Test 9 (flight.sh): Flugschreiber im Initramfs
        m3max_flight=*) extra+=("$a") ;;
        *=*) extra+=("appledrm.$a") ;;
        *) echo "Unbekannte Option: $a"; exit 1 ;;
    esac
done

case $mode in
on)
    base=$(sed -n 's/^KERNEL_CMDLINE\[default\]=//p' /etc/default/limine | tail -1)
    base=${base#\"}; base=${base%\"}
    [[ $base == *root=* ]] || { echo "FEHLER: keine Basis-Kommandozeile in /etc/default/limine"; exit 1; }
    keep=()
    for w in $base; do
        case $w in
            quiet|splash|loglevel=*|systemd.show_status=*|rd.udev.log_level=*|\
            vt.global_cursor_default=*|plymouth.*) ;;
            *) keep+=("$w") ;;
        esac
    done
    # Test 3 (9.12. 18:10): appledrm.dyndbg=+p fuellte den Bildschirm mit
    # Meldungen des internen Displays, von dcpext0 war nur die letzte Zeile zu
    # sehen. Deshalb nur noch mit --verbose.
    dbg=(
        loglevel=8 ignore_loglevel printk.devkmsg=on
        fbcon=font:TER16x32 consoleblank=0 plymouth.enable=0
        systemd.show_status=1 rd.systemd.show_status=1
        dcp_fabric_core.dyndbg=+p
        pmp_report.dyndbg=+p apple_pmp.dyndbg=+p pmgr_pwrstate.dyndbg=+p
        mux_apple_display_crossbar.dyndbg=+p
        appledrm.m3max_hdmi_trace_ms=300
        appledrm.m3max_probe_trace_ms=300 appledrm.m3max_heartbeat_ms=1000
        appledrm.m3max_keep_bootfb=1
    )
    ((verbose)) && dbg+=(initcall_debug appledrm.dyndbg=+p)
    dbg+=("${extra[@]}")
    mkdir -p "$(dirname "$DROPIN")"
    {
        echo "# m3max: Diagnose-Start, angelegt von $D/debug-boot.sh (entfernen: debug-boot.sh off)"
        echo "KERNEL_CMDLINE[linux-m3max]=${keep[*]} ${dbg[*]}"
    } >"$DROPIN"
    echo "Diagnose-Kommandozeile fuer linux-m3max:"
    sed -n 's/^KERNEL_CMDLINE\[linux-m3max\]=//p' "$DROPIN" | fold -s -w 100 | sed 's/^/  /'
    ;;
off)
    rm -f "$DROPIN"
    echo "Diagnose-Kommandozeile entfernt."
    ;;
*) echo "Aufruf: sudo $0 on [--verbose] [param=wert ...] | off"; exit 1 ;;
esac

((regen)) || exit 0
if [[ $mode == on ]]; then
    m3max_checkpoint "m3max: Diagnose-Start an${extra[*]:+ (${extra[*]})}"
else
    m3max_checkpoint "m3max: Diagnose-Start aus"
fi

echo
echo "== Starteintrag linux-m3max neu erzeugen"
limine-mkinitcpio linux-m3max

echo
echo "== Pruefen"
uki=$(find /boot/efi -iname '*m3max*.efi' 2>/dev/null | head -1)
if [[ -n $uki ]]; then
    if grep -aq 'm3max_hdmi_trace_ms' "$uki"; then state=Diagnose; else state=normal; fi
    echo "Startdatei $uki: Kommandozeile = $state"
else
    grep -n -A6 -i "m3max" /boot/efi/limine.conf | grep -iE "m3max|cmdline|path" | sed 's/^/  /'
fi
[[ $mode == on ]] && "$D/boot-menu.sh" on >/dev/null && echo "Startmenue steht 15 s."
true
