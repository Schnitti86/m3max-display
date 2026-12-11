#!/bin/bash
# Limine-Startmenue sichtbar machen (fuer den Test) bzw. wieder wie Omarchy.
# Omarchy stellt "timeout: 1" + "quiet: yes" ein: das Menue ist versteckt und
# erscheint nur, wenn man in genau dieser einen Sekunde eine Taste drueckt.
# Auf dem Mac ist das Display/Tastatur dann oft noch nicht bereit.
#
#   sudo ./boot-menu.sh on    Menue 15 Sekunden sichtbar, Standard bleibt linux-aurora
#   sudo ./boot-menu.sh off   zurueck zu Omarchy-Standard (1 s, versteckt)
set -euo pipefail
CONF=/boot/efi/limine.conf
[[ $EUID -eq 0 ]] || { echo "Bitte mit sudo starten: sudo $0 ${1:-on}"; exit 1; }
[[ -f $CONF ]] || { echo "FEHLER: $CONF nicht gefunden"; exit 1; }

set_opt() {  # set_opt KEY VALUE: replace a global option or add it at the top
    if grep -qE "^$1:" "$CONF"; then
        sed -i -E "s/^$1:.*/$1: $2/" "$CONF"
    else
        sed -i "1i $1: $2" "$CONF"
    fi
}

case ${1:-on} in
on)
    [[ -f $CONF.m3max-orig ]] || cp -p "$CONF" "$CONF.m3max-orig"
    set_opt timeout 15
    set_opt quiet no
    echo "OK: Startmenue wird 15 Sekunden angezeigt."
    ;;
off)
    set_opt timeout 1
    set_opt quiet yes
    rm -f "$CONF.m3max-orig"
    echo "OK: Startmenue wieder wie Omarchy-Standard (1 s, versteckt)."
    ;;
*) echo "Aufruf: sudo $0 on|off"; exit 1 ;;
esac

echo
echo "Aktuelle Einstellungen:"
grep -E "^(timeout|quiet|default_entry):" "$CONF"
echo
echo "Eintraege im Startmenue:"
grep -E "^ */" "$CONF" | grep -v "^ *///" | sed 's/^/  /'
