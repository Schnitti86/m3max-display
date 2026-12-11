#!/bin/bash
# m3max: Test 8, "spaetes Laden" mit Flugschreiber.
#
# Bisher stirbt der Testkernel in der Initramfs, kurz nachdem appledrm den
# Boot-Framebuffer entfernt hat: Die Konsole ist dann blind, die Platte noch
# gesperrt, es bleibt kein Log. Dieser Weg dreht die Reihenfolge um:
#
#   1. appledrm (und die Module, die es nachziehen: aurora, apple_isp) werden
#      beim Start NICHT geladen. Der Kernel laeuft auf dem Boot-Framebuffer
#      (simpledrm) bis zur Passwortabfrage und weiter ins System.
#   2. Sobald die Platte da ist, startet der Flugschreiber: jede Kernelzeile
#      landet mit fsync in logs/flight-<Zeit>.log.
#   3. Erst dann wird appledrm geladen, mit denselben Testschaltern wie sonst.
#
# Haengt oder resettet die Maschine jetzt, steht in der Logdatei, wie weit sie
# kam (Probe-Stufe, Herzschlag, Oops). Ueberlebt sie 25 s, wird auch der
# GPU-Treiber geladen und der Start geht normal weiter.
#
# Ab der letzten Stufe vor dem Haenger von Test 7a ("typec reorder: done")
# schaltet der Flugschreiber selbst scharf: drm.debug, alle appledrm-
# Debugmeldungen und printk_delay (Standard 25 ms je Zeile, aendern mit
# m3max_delay=N), damit auch die letzte Zeile vor einem harten Haenger auf der
# Platte steht. Der Bildschirm bleibt waehrenddessen still. Lebt der Kernel
# trotz Haenger weiter, schreiben RCU-/Lockup-Waechter und sysrq die Stacks.
#
#   sudo ./late-load.sh on [debug-boot-Optionen]   einrichten (ruft debug-boot.sh on)
#   sudo ./late-load.sh off                        wieder normaler Diagnose-Start
#   ./late-load.sh show [LOG]                      letztes Flugschreiber-Log auswerten
#
# "run" ruft nur die systemd-Unit m3max-late-load.service auf.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
UNIT=/etc/systemd/system/m3max-late-load.service
LATE=(modprobe.blacklist=appledrm,aurora,apple_isp m3max_late=1)

need_root() { [[ $EUID -eq 0 ]] || { echo "Bitte mit sudo starten: sudo $0 $*"; exit 1; }; }

case ${1:-} in
on)
    need_root "$@"; shift
    cat >"$UNIT" <<EOF
# m3max: Test 8, angelegt von $D/late-load.sh (entfernen: late-load.sh off)
[Unit]
Description=m3max: appledrm spaet laden, Kernel-Log auf Platte
ConditionKernelCommandLine=m3max_late=1
After=local-fs.target systemd-journald.service
Before=systemd-user-sessions.service getty.target display-manager.service
RequiresMountsFor=$D

[Service]
Type=oneshot
ExecStart=$D/late-load.sh run
TimeoutStartSec=240
StandardOutput=journal+console

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable m3max-late-load.service
    "$D/debug-boot.sh" on "${LATE[@]}" "$@"
    echo
    echo "Test 8 eingerichtet: linux-m3max laedt appledrm erst nach der Passwortabfrage."
    echo "Nach dem Test (egal ob Reset oder nicht), unter linux-aurora: ./late-load.sh show"
    ;;
off)
    need_root "$@"
    systemctl disable m3max-late-load.service 2>/dev/null || true
    rm -f "$UNIT"
    systemctl daemon-reload
    "$D/debug-boot.sh" on
    ;;
run)
    mkdir -p "$D/logs"
    stamp=$(date +%Y-%m-%d-%H%M%S)
    log="$D/logs/flight-$stamp.log"
    delay=$(sed -n 's/.*\bm3max_delay=\([0-9]\+\).*/\1/p' /proc/cmdline)
    delay=${delay:-25}
    DONE=/run/m3max-probe-complete
    ARM='m3max: probe: typec reorder: done'
    rm -f "$DONE"
    {
        echo "# m3max Flugschreiber, $(date '+%F %T %z'), Kernel $(uname -r)"
        echo "# cmdline: $(cat /proc/cmdline)"
        [[ -r /usr/lib/modules/$(uname -r)/m3max-build-info ]] &&
            sed 's/^/# build: /' "/usr/lib/modules/$(uname -r)/m3max-build-info"
        echo "# scharf ab '$ARM': printk_delay $delay ms, drm.debug 0x116, appledrm dyndbg"
    } >"$log"
    chown --reference="$D" "$log"
    knob() { echo "$2" >"$1" 2>/dev/null || echo "m3max: Schalter $1 = $2 nicht gesetzt" >/dev/kmsg; }

    # Flugschreiber als eigene Unit: er ueberlebt das Ende dieser Unit und
    # zeichnet auch den Start von Hyprland (erster echter Commit) noch auf.
    # Ab der letzten Stufe vor dem Haenger von Test 7a schaltet er scharf:
    #   printk_delay: jede Kernelzeile wartet $delay ms, ein fsync dauert hier
    #     8-14 ms. Damit steht auch die letzte Zeile vor einem harten Haenger
    #     sicher auf der Platte.
    #   drm.debug + appledrm-Debugmeldungen: was drm_client_setup tut
    #     (Connector-Abfrage, fbdev-Anlage, Commit) steht Zeile fuer Zeile im Log.
    rec=("$D/flight-recorder.py" "$log" 300
         --on "$ARM" "/sys/module/drm/parameters/debug=0x116"
         --on "$ARM" "/proc/dynamic_debug/control=module appledrm +p"
         --on "$ARM" "/proc/sys/kernel/printk_delay=$delay"
         --on 'm3max: probe: probe complete' "$DONE=1")
    lines() { wc -l <"$log"; }
    n0=$(lines)
    systemd-run --quiet --collect --unit="m3max-flight-$stamp" \
        --description="m3max: Flugschreiber" "${rec[@]}" 2>/dev/null || true
    sleep 2
    if (( $(lines) <= n0 )); then      # systemd-run ging nicht: in dieser Unit
        setsid "${rec[@]}" </dev/null &>/dev/null &
        sleep 2
    fi
    (( $(lines) > n0 )) || echo "m3max: FLUGSCHREIBER LAEUFT NICHT" | tee /dev/kmsg
    echo "m3max: Flugschreiber laeuft ($log). Bildschirm bleibt jetzt bis zu 1 Minute still." | tee /dev/kmsg

    # Konsole still: Mit drm.debug wuerde jede Zeile auf dem Bildschirm einen
    # simpledrm-Commit ausloesen, der wieder Zeilen schreibt. /dev/kmsg (und
    # damit der Flugschreiber) bekommt trotzdem alles.
    ign=$(cat /sys/module/printk/parameters/ignore_loglevel)
    lvl=$(cut -f1 /proc/sys/kernel/printk)
    blink=$(cat /sys/class/graphics/fbcon/cursor_blink 2>/dev/null || echo 1)
    knob /sys/module/printk/parameters/ignore_loglevel N
    dmesg -n 1
    knob /sys/class/graphics/fbcon/cursor_blink 0
    # Lebt der Kernel bei einem Haenger noch, melden sich diese Waechter frueh
    # und mit Stack: RCU-Stall nach 5 s, Soft-Lockup und haengende Tasks nach 10 s.
    knob /sys/module/rcupdate/parameters/rcu_cpu_stall_timeout 5
    knob /proc/sys/kernel/watchdog_thresh 5
    knob /proc/sys/kernel/hung_task_timeout_secs 10
    knob /sys/module/drm/parameters/debug 0x06
    sync

    echo "m3max: lade appledrm" >/dev/kmsg
    modprobe appledrm &
    mp=$!
    # Ist die Probe nach 16/22/28 s nicht fertig: Stacks aller blockierten
    # Tasks (sysrq w) und aller CPUs (sysrq l) ins Log.
    (
        t0=$SECONDS
        for t in 16 22 28; do
            while (( SECONDS - t0 < t )); do
                [[ -e $DONE ]] && exit 0
                sleep 0.5
            done
            echo "m3max: Probe nach $t s nicht fertig: Stacks (sysrq w, l)" >/dev/kmsg
            echo w >/proc/sysrq-trigger || true
            echo l >/proc/sysrq-trigger || true
        done
    ) &
    rc=0
    wait "$mp" || rc=$?
    echo "m3max: modprobe appledrm ist zurueck (rc $rc)" >/dev/kmsg
    for ((i = 0; i < 90; i++)); do
        [[ -e $DONE ]] && break
        sleep 0.5
    done
    [[ -e $DONE ]] && sleep 10      # Nachlauf noch mit voller Diagnose

    knob /proc/sys/kernel/printk_delay 0
    knob /sys/module/drm/parameters/debug 0
    knob /proc/dynamic_debug/control "module appledrm -p"
    knob /sys/class/graphics/fbcon/cursor_blink "$blink"
    knob /sys/module/printk/parameters/ignore_loglevel "$ign"
    dmesg -n "$lvl"
    if [[ -e $DONE ]]; then
        sleep 15
        echo "m3max: 25 s nach Probe-Ende, System lebt; lade aurora + apple_isp" | tee /dev/kmsg
        modprobe -a aurora apple_isp || true
    else
        echo "m3max: Probe nach 45 s nicht fertig; aurora + apple_isp bleiben aus" | tee /dev/kmsg
    fi
    ;;
show)
    log=${2:-$(ls -t "$D"/logs/flight-*.log 2>/dev/null | head -1)}
    [[ -n $log && -r $log ]] || { echo "Kein Flugschreiber-Log in $D/logs"; exit 1; }
    echo "== $log ($(wc -l <"$log") Zeilen)"
    grep -m4 '^# \(m3max\|build: pkgrel\|scharf\)' "$log" || true
    echo "== Probe-Stufen"
    grep -n "m3max: probe:" "$log" | tail -6 || true
    echo "== Herzschlag (letzter) / Flugschreiber-Schalter"
    grep -n "m3max: heartbeat" "$log" | tail -1 || true
    grep -n "^\[flight-recorder" "$log" || true
    echo "== Ablauf"
    grep -n "m3max: \(Flugschreiber\|FLUG\|lade\|modprobe\|Probe nach\|25 s\|Schalter\)" "$log" || true
    echo "== Auffaelliges"
    grep -nE "Oops|BUG|WARNING|Unable to handle|SError|panic|Call trace|rcu.*(stall|detected)|lockup|blocked for more|timed out|sysrq:" "$log" | tail -40 || true
    echo "== letzte 60 Zeilen"
    tail -60 "$log"
    ;;
*) echo "Aufruf: sudo $0 on [Optionen] | sudo $0 off | $0 show [LOG]"; exit 1 ;;
esac
