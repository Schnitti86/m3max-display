#!/bin/bash
# m3max: build output -> staging/ and the test package (no root needed).
# Normally run by build.sh; on its own after building kernel/ and aura/ by hand.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
export LC_ALL=C   # same DTB order as update-m1n1
cd "$D/kernel"
K=$(cat include/config/kernel.release)
rm -rf "$D/staging/root"
make LLVM=1 INSTALL_MOD_PATH="$D/staging/root" INSTALL_MOD_STRIP=1 modules_install >/dev/null
rm -f "$D/staging/root/lib/modules/$K/build"
cp arch/arm64/boot/Image "$D/staging/root/lib/modules/$K/vmlinuz"
echo linux-m3max > "$D/staging/root/lib/modules/$K/pkgbase"
# Boot loader DTBs: those of the installed linux-aurora (as update-m1n1 takes
# them), with this tree's J514M device tree on top.
AURORA_DTBS=$(pacman -Qlq linux-aurora 2>/dev/null | grep -m1 '/dtbs/$' || true)
[[ -n $AURORA_DTBS && -d $AURORA_DTBS ]] || { echo "FEHLER: DTBs von linux-aurora nicht gefunden"; exit 1; }
rm -rf "$D/staging/dtbs"
mkdir -p "$D/staging/dtbs"
cp "$AURORA_DTBS"*.dtb "$D/staging/dtbs/"
cp arch/arm64/boot/dts/apple/t6034-j514m.dtb "$D/staging/dtbs/"
cd "$D"
cat aura/build/aura.bin staging/dtbs/*.dtb > staging/boot.bin
gzip -c /usr/lib/asahi-boot/u-boot-nodtb.bin >> staging/boot.bin
cat staging/m1n1.conf >> staging/boot.bin
echo "$K" > staging/KERNEL_RELEASE
echo "staged $K, boot.bin $(stat -c %s staging/boot.bin) bytes, DTBs aus $AURORA_DTBS"
# The PKGBUILD reads staging/ relative to itself; build.sh passes the pkgrel
# that its BUILD_INFO and patches carry.
(cd "$D/packaging/linux-m3max" && rm -f linux-m3max-*.pkg.tar.* &&
    M3MAX_PKGREL=${M3MAX_PKGREL:-} makepkg -f --nodeps >/dev/null && ls linux-m3max-*.pkg.tar.*)
