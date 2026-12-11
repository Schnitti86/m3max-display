#!/bin/bash
# m3max: Test 9, Flugschreiber im Initramfs.
#
# Der Testkernel bleibt vor der Passwortabfrage stehen. Dort ist die Systemplatte
# noch gesperrt, deshalb gab es bisher kein Log, nur Videos. Die Boot-Partition
# (/boot, ext4) ist aber nicht verschluesselt und ab 0,6 s nach dem Start da.
# Dieser Weg packt ein kleines Programm ins Initramfs von linux-m3max, das jede
# Kernelzeile nach /boot/m3max-flight/flight-NNN.log schreibt (mit fsync).
#
# Der Start laeuft sonst genau wie Test 7a (appledrm wird normal geladen,
# Boot-Framebuffer bleibt). Vor der bekannten Haengerstelle schaltet der
# Flugschreiber Debugmeldungen und eine Pause je Zeile ein; steht die Probe,
# schreibt er die Stacks aller blockierten Tasks und CPUs.
#
#   sudo ./flight.sh on [debug-boot-Optionen]   einrichten
#   sudo ./flight.sh off                        Flugschreiber wieder ausbauen
#   ./flight.sh show [N]                        letztes (oder N-tes) Log auswerten
#
# linux-aurora (Standard) ist nicht betroffen: Der Hook wird nur fuer den
# Kernel *m3max* eingebaut, die Unit laeuft nur mit m3max_flight=1.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
LIB=/usr/local/lib/m3max
HOOK=/etc/initcpio/install/m3max-flight
CONF=/etc/mkinitcpio.conf.d/99-m3max-flight.conf
LOGDIR=${M3MAX_FLIGHT_DIR:-/boot/m3max-flight}
IMG=/boot/initramfs-linux-m3max.img

need_root() { [[ $EUID -eq 0 ]] || { echo "Bitte mit sudo starten: sudo $0 $*"; exit 1; }; }

case ${1:-} in
on)
    need_root "$@"; shift
    uuid=$(findmnt -no UUID /boot)
    fstype=$(findmnt -no FSTYPE /boot)
    [[ -n $uuid && $fstype == ext4 ]] ||
        { echo "FEHLER: /boot ist keine eigene ext4-Partition ($fstype), Flugschreiber passt hier nicht."; exit 1; }
    echo "== Flugschreiber bauen"
    gcc -O2 -Wall -static -o "$D/flight/m3max-flight" "$D/flight/m3max-flight.c"
    chown --reference="$D" "$D/flight/m3max-flight"
    install -D -m755 "$D/flight/m3max-flight" "$LIB/m3max-flight"
    cat >"$LIB/m3max-flight.service" <<UNIT
# m3max: Test 9, angelegt von $D/flight.sh (entfernen: flight.sh off)
[Unit]
Description=m3max: Flugschreiber (Kernel-Log auf die Boot-Partition)
DefaultDependencies=no
ConditionKernelCommandLine=m3max_flight=1

[Service]
Type=simple
ExecStart=/usr/bin/m3max-flight $uuid 25
StandardOutput=null
StandardError=null
UNIT
    install -D -m644 "$D/flight/m3max-flight.hook" "$HOOK"
    cat >"$CONF" <<'DROPIN'
# m3max: Test 9, angelegt von flight.sh (entfernen: flight.sh off).
# Flugschreiber nur ins Initramfs des Testkernels.
[[ ${KERNELVERSION:-} != *m3max* ]] || HOOKS+=(m3max-flight)
DROPIN
    mkdir -p "$LOGDIR"; chmod 755 "$LOGDIR"

    # Test 8 (spaetes Laden) zurueckbauen: Der Start blieb damit schon vor der
    # Passwortabfrage stehen.
    systemctl disable m3max-late-load.service 2>/dev/null || true
    rm -f /etc/systemd/system/m3max-late-load.service
    systemctl daemon-reload

    "$D/debug-boot.sh" on m3max_flight=1 "$@"

    echo
    echo "== Pruefen: steckt der Flugschreiber im Initramfs?"
    listing=$(m3max_initrd_listing || true)
    if grep -q '^usr/bin/m3max-flight$' <<<"$listing" &&
       grep -q 'sysinit.target.wants/m3max-flight.service' <<<"$listing"; then
        ok "Programm und Unit stecken in der Startdatei (UKI)"
    else
        bad "Flugschreiber fehlt in der Startdatei (UKI). NICHT testen, Ausgabe oben sichern und zur Analyse weitergeben."
    fi
    if grep -qs 'm3max_flight=1' /etc/limine-entry-tool.d/50-m3max-debug.conf &&
       ! grep -qs 'modprobe.blacklist' /etc/limine-entry-tool.d/50-m3max-debug.conf; then
        ok "Kommandozeile: m3max_flight=1, appledrm wird normal geladen"
    else
        bad "Kommandozeile passt nicht (m3max_flight=1 fehlt oder Blacklist von Test 8 ist noch da)"
    fi
    echo "  Selbsttest (schreibt 3 s lang nach $LOGDIR/selbsttest):"
    rm -rf "$LOGDIR/selbsttest"; mkdir -p "$LOGDIR/selbsttest"
    timeout -s TERM 3 unshare -m sh -c "mount -t tmpfs t /run && exec $LIB/m3max-flight $LOGDIR/selbsttest" || true
    n=$(grep -c '^\[' "$LOGDIR/selbsttest/m3max-flight/flight-001.log" 2>/dev/null) || n=${n:-0}
    if ((n > 100)); then ok "Selbsttest: $n Kernelzeilen auf /boot geschrieben"
    else bad "Selbsttest: nur $n Zeilen. NICHT testen, Ausgabe sichern und zur Analyse weitergeben."; fi
    rm -rf "$LOGDIR/selbsttest"
    m3max_checkpoint "m3max: Flugschreiber im Initramfs von linux-m3max (Test 9)"
    echo
    if ((fail)); then echo "NICHT BEREIT, siehe FEHLER oben."; exit 1; fi
    cat <<TXT
Bereit fuer Test 9. Ablauf:
  1. Neustart, im Startmenue "linux-m3max" waehlen. Kein Kabel anstecken.
  2. Nichts filmen. Kommt die Passwortabfrage: einloggen.
     Bleibt er stehen: 60 Sekunden warten (er startet meist von selbst neu),
     sonst Einschaltknopf gedrueckt halten.
  3. Mit dem Standardeintrag (Omarchy / linux-aurora) starten.
  4. Im Projektordner: ./flight.sh show    und das Log zur Analyse weitergeben.
TXT
    ;;
off)
    need_root "$@"
    rm -f "$HOOK" "$CONF" "$LIB/m3max-flight" "$LIB/m3max-flight.service"
    rmdir "$LIB" 2>/dev/null || true
    "$D/debug-boot.sh" on
    m3max_checkpoint "m3max: Flugschreiber ausgebaut"
    echo "Flugschreiber ausgebaut. Die Logs bleiben in $LOGDIR."
    ;;
show)
    shopt -s nullglob
    logs=("$LOGDIR"/flight-*.log)
    ((${#logs[@]})) || { echo "Kein Log in $LOGDIR: Der Flugschreiber ist nicht gelaufen."; exit 1; }
    log=${logs[-1]}
    [[ -n ${2:-} ]] && log=$(printf '%s/flight-%03d.log' "$LOGDIR" "$2")
    [[ -r $log ]] || { echo "Nicht lesbar: $log"; exit 1; }
    mkdir -p "$D/logs"
    cp -u "${logs[@]}" "$D/logs/" 2>/dev/null || true
    echo "Log: $log  ($(wc -l <"$log") Zeilen; Kopie in $D/logs/)"
    echo "Alle Logs: ${logs[*]##*/}"
    echo
    echo "== Ablauf"
    grep -E 'm3max: (probe|step|heartbeat|keeping)|^# .*(SCHARF|PROBE FERTIG|sysrq|beendet|verloren)' "$log" |
        grep -v 'heartbeat' | cut -c1-170 | tail -40 || true
    echo
    echo "== Fehlerzeichen"
    grep -n -iE 'Unable to handle|SError|Oops|panic|BUG:|WARNING:|rcu.*stall|blocked for more than|soft lockup|Call trace|timed out|-110|failed' "$log" |
        cut -c1-170 | tail -25 || true
    echo
    last_k=$(grep -n '^\[' "$log" | tail -1 | cut -d: -f1 || true)
    echo "== Letzte 45 Zeilen (letzte Kernelzeile: Zeile $last_k)"
    tail -45 "$log" | cut -c1-200
    echo
    if grep -q 'PROBE FERTIG' "$log"; then echo "ERGEBNIS: Probe lief durch."
    elif grep -q 'sysrq-Stacks' "$log"; then echo "ERGEBNIS: Probe haengt, Kernel lebte noch (Stacks im Log)."
    elif grep -q 'SCHARF' "$log"; then echo "ERGEBNIS: Log endet nach dem Scharfschalten ohne Stacks: harter Haenger an der letzten Zeile."
    else echo "ERGEBNIS: Haengerstelle von Test 7a nicht erreicht, letzte Zeilen ansehen."; fi
    ;;
*) echo "Aufruf: sudo $0 on [Optionen] | sudo $0 off | $0 show [N]"; exit 1 ;;
esac
