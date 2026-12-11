# m3max: shared helpers for the project scripts. Sourced, not run.
#
# D        project folder (wherever this clone lives, no fixed home path)
# REAL_USER / REAL_UID  the user behind sudo (owner of reports, Hyprland session)
# ok/warn/bad          one result line; bad sets fail=1
# m3max_checkpoint T   record pending system changes as one entry in the
#                      Omarchy change log (omarchy-changes), if it is installed

D=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
REAL_USER=${SUDO_USER:-$(id -un)}
REAL_UID=$(id -u "$REAL_USER")

fail=0
ok()   { echo "  OK     $*"; }
warn() { echo "  WARN   $*"; }
bad()  { echo "  FEHLER $*"; fail=1; }

# The change log lives in the user's home and runs as the user. Other machines
# without omarchy-changes skip this silently; it never makes a script fail.
m3max_checkpoint() {
    command -v omarchy-changes >/dev/null 2>&1 || return 0
    if [[ $EUID -eq 0 && $REAL_USER != root ]]; then
        sudo -u "$REAL_USER" -H omarchy-changes checkpoint "$1" >/dev/null 2>&1 || true
    elif [[ $EUID -ne 0 ]]; then
        omarchy-changes checkpoint "$1" >/dev/null 2>&1 || true
    fi
    echo "Aenderungsprotokoll: \"$1\""
}

# File list of the initramfs that linux-m3max really boots: the one inside the
# UKI on the ESP. /boot/initramfs-linux-m3max.img is NOT rebuilt by
# limine-mkinitcpio (it builds in /tmp and only writes the UKI).
m3max_initrd_listing() {
    local uki tmp
    uki=$(find /boot/efi -iname '*m3max*.efi' 2>/dev/null | head -1)
    [[ -n $uki ]] || return 1
    tmp=$(mktemp /run/m3max-initrd.XXXXXX) || return 1
    if objcopy -O binary --only-section=.initrd "$uki" "$tmp" 2>/dev/null && [[ -s $tmp ]]; then
        lsinitcpio "$tmp" 2>/dev/null || true
    fi
    rm -f "$tmp"
}
