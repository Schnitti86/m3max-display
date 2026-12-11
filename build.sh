#!/bin/bash
# m3max: build the test kernel and its package in one step (no sudo).
#
#   ./build.sh            kernel bauen, Testpaket erzeugen (stage.sh), pruefen
#   ./build.sh --check    nur die Vorpruefungen, nichts bauen
#
# Every package gets a record of exactly what is in it, so a photo of a test
# boot can always be matched to the code it ran:
#   logs/build-<pkgrel>.log            make output
#   logs/build-<pkgrel>-kernel.patch   kernel changes against the base branch
#   logs/build-<pkgrel>-aura.patch     boot loader changes against aura main
#   staging/BUILD_INFO                 versions, commits, patch checksums
# preflight.sh shows BUILD_INFO of the installed package before a test boot.
#
# Bases (override with M3MAX_KERNEL_BASE / M3MAX_AURA_BASE): the linux-aurora
# carry branch of the installed version, and aura's origin/main.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
[[ $EUID -ne 0 ]] || { echo "Bitte ohne sudo starten: $0"; exit 1; }

check_only=0
[[ ${1:-} == --check ]] && check_only=1
KERNEL_BASE=${M3MAX_KERNEL_BASE:-origin/carry/aurora-7.3.0-11}
AURA_BASE=${M3MAX_AURA_BASE:-origin/main}
K=$D/kernel
A=$D/aura
export LC_ALL=C

echo "== Vorpruefung"
for t in clang ld.lld make makepkg rustc; do
    command -v "$t" >/dev/null || bad "$t fehlt"
done
git -C "$K" rev-parse -q --verify "$KERNEL_BASE" >/dev/null \
    || bad "Kernel-Basis $KERNEL_BASE unbekannt (git -C kernel fetch?)"
git -C "$A" rev-parse -q --verify "$AURA_BASE" >/dev/null \
    || bad "Aura-Basis $AURA_BASE unbekannt (git -C aura fetch?)"
grep -q '^CONFIG_LOCALVERSION="-m3max"' "$K/.config" \
    && ok "Kernel-Konfig: LOCALVERSION -m3max" \
    || bad "kernel/.config ohne CONFIG_LOCALVERSION=\"-m3max\" (das Paket wuerde linux-aurora ueberschreiben)"

# The test kernel should differ from linux-aurora only where the compiler
# makes it (toolchain symbols). Compared with the running kernel's config when
# that is linux-aurora.
if [[ $(uname -r) == *-ARCH && -r /proc/config.gz ]]; then
    tmp=$(mktemp); zcat /proc/config.gz >"$tmp"
    diffs=$("$K/scripts/diffconfig" "$tmp" "$K/.config" \
        | grep -vE '^[-+ ](CC_|AS_|LD_|CLANG_|LLD_|RUSTC_|GCC_|PAHOLE_|TOOLS_SUPPORT_|LOCALVERSION |KSTACK_ERASE|ARM64_BTI_KERNEL |RUST_INLINE_HELPERS |WARN_CONTEXT_ANALYSIS)' || true)
    rm -f "$tmp"
    if [[ -z $diffs ]]; then
        ok "Kernel-Konfig = linux-aurora $(uname -r) (bis auf Compiler-Symbole)"
    else
        warn "Kernel-Konfig weicht von linux-aurora $(uname -r) ab:"
        sed 's/^/           /' <<<"$diffs" | head -20
    fi
    "$K/scripts/diffconfig" <(zcat /proc/config.gz) "$K/.config" | grep -q '^-ARM64_BTI_KERNEL' \
        && warn "ARM64_BTI_KERNEL faellt mit $(clang --version | head -1 | grep -oE '[0-9]+\.[0-9.]+') weg (linux-aurora: clang 20); fuer den Displaytest egal"
fi

# The boot loader is not rebuilt here; refuse to package a stale one.
newest_src=$(find "$A/src" "$A/rust" -type f \( -name '*.c' -o -name '*.h' -o -name '*.rs' -o -name '*.S' \) -newer "$A/build/aura.bin" 2>/dev/null | head -1)
if [[ ! -f $A/build/aura.bin ]]; then bad "aura/build/aura.bin fehlt: Bootloader bauen (make -C aura)"
elif [[ -n $newest_src ]]; then bad "Bootloader-Quelle neuer als aura.bin (${newest_src#$D/}): make -C aura"
else ok "Bootloader aura.bin $(date -r "$A/build/aura.bin" '+%d.%m. %H:%M') ist aktuell"; fi

((fail)) && { echo "Abbruch: erst die FEHLER-Zeilen beheben."; exit 1; }
((check_only)) && exit 0

PKGREL=$(date +%Y%m%d%H%M)
LOG=$D/logs/build-$PKGREL.log
mkdir -p "$D/logs"
echo
echo "== Kernel bauen (Protokoll: ${LOG#$D/})"
start=$SECONDS
if ! make -C "$K" LLVM=1 -j"$(nproc)" Image modules dtbs >"$LOG" 2>&1; then
    echo "  FEHLER Build fehlgeschlagen, letzte Fehlerzeilen:"
    grep -E 'error:|Error [0-9]|undefined reference' "$LOG" | tail -15 | sed 's/^/         /'
    exit 1
fi
ln -sf "build-$PKGREL.log" "$D/logs/build-kernel.log"
ok "gebaut in $((SECONDS - start)) s, $(grep -c 'warning:' "$LOG" || true) Compiler-Warnungen"

echo
echo "== Herkunft festhalten"
KP=$D/logs/build-$PKGREL-kernel.patch
AP=$D/logs/build-$PKGREL-aura.patch
git -C "$K" diff "$KERNEL_BASE" >"$KP"
git -C "$A" diff "$(git -C "$A" merge-base HEAD "$AURA_BASE")" >"$AP"
{
    echo "pkgrel=$PKGREL"
    echo "built=$(date '+%Y-%m-%d %H:%M:%S %z')"
    echo "kernel_release=$(cat "$K/include/config/kernel.release")"
    echo "kernel_head=$(git -C "$K" describe --always --dirty) ($(git -C "$K" rev-parse --abbrev-ref HEAD))"
    echo "kernel_base=$KERNEL_BASE $(git -C "$K" rev-parse --short "$KERNEL_BASE")"
    echo "kernel_patch=logs/${KP##*/} sha256 $(sha256sum "$KP" | cut -c1-16) $(grep -c '^diff --git' "$KP") files"
    echo "aura_head=$(git -C "$A" describe --always --dirty) ($(git -C "$A" rev-parse --abbrev-ref HEAD))"
    echo "aura_patch=logs/${AP##*/} sha256 $(sha256sum "$AP" | cut -c1-16) $(grep -c '^diff --git' "$AP") files"
    echo "aura_bin=$(date -r "$A/build/aura.bin" '+%Y-%m-%d %H:%M')"
    echo "toolchain=$(clang --version | head -1); $(rustc --version)"
} >"$D/staging/BUILD_INFO"
sed 's/^/  /' "$D/staging/BUILD_INFO"

echo
echo "== Testpaket"
M3MAX_PKGREL=$PKGREL "$D/stage.sh"

echo
echo "== Ergebnis pruefen"
REL=$(cat "$D/staging/KERNEL_RELEASE")
MODS=$D/staging/root/lib/modules/$REL
PKG=$(ls "$D"/packaging/linux-m3max/linux-m3max-*-"$PKGREL"-*.pkg.tar.* 2>/dev/null | head -1)
[[ -n $PKG ]] && ok "Paket ${PKG##*/}" || bad "kein Paket mit pkgrel $PKGREL"
# Every test switch the patch adds must be in the binaries that get installed.
for p in $(grep -oE '^\+(module_param\(|early_param\(")[a-z0-9_.]+' "$KP" | sed -E 's/^\+(module_param\(|early_param\(")//' | sort -u); do
    if grep -aq "${p##*.}" "$MODS/vmlinuz" || grep -raq --include='*.ko*' "${p##*.}" "$MODS/kernel"; then
        ok "Schalter $p im Paket"
    else
        bad "Schalter $p fehlt im Paket"
    fi
done
cmp -s "$K/arch/arm64/boot/dts/apple/t6034-j514m.dtb" "$D/staging/dtbs/t6034-j514m.dtb" \
    && ok "Device-Tree t6034-j514m.dtb im Bootloader-Paket" || bad "t6034-j514m.dtb in staging/ veraltet"
((fail)) && exit 1
echo
echo "Fertig. Weiter mit: sudo ./install-test.sh && sudo ./preflight.sh"
