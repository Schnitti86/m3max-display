# m3max-display

External displays for the **MacBook Pro 14" M3 Max** (SoC T6034, board J514M) on
Omarchy Mac / linux-aurora: **HDMI** and **video over Thunderbolt**.

Stock linux-aurora 7.3.0-11 drives only the built-in panel on this machine. This
repository carries the patches, scripts and a test package that enable one
external display pipeline (`dcpext0`) by reusing the M3 Pro (T6030) path.

> **Status: early test release (v0.1.0).** Tested on one machine with one
> monitor (Dell U5226KW, 6K). Not upstream yet. It replaces the bootloader stage
> on the ESP. Read [RECOVERY.md](RECOVERY.md) before installing.
> Script output is in German.

## Status

Tested on 2026-12-09 with build `202612092016`, system firmware F493F03E, with
the GPU disabled (the linux-aurora default on this model).

| | |
|---|---|
| **Works** | Thunderbolt on all three ports: hotplug, 6144x2560@60, mode changes (4K120, 6K30, 1440p60) |
| | HDMI: hotplug, 6144x2560@60 |
| | Cold boot with a Thunderbolt or an HDMI display plugged in |
| | Lid close/open, replugging with an external display |
| **Limits** | One external display at a time. With HDMI and Thunderbolt both plugged in, the first one wins |
| | After unplugging HDMI, a waiting Thunderbolt display takes about 15 s to come up |
| | DPMS off over Thunderbolt does not hold: the display wakes itself up again |
| | The external display stays dark until the desktop (boot splash and disk password are on the built-in panel only) |
| | No audio over HDMI/DP. No 6K at 120 Hz |
| | The boot menu default stays `linux-aurora`; pick `linux-m3max` at boot |
| | Suspend is not addressed here |
| **Not tested** | Plain USB-C DP alt mode (without Thunderbolt) |
| | Other monitors |
| | More than one external display |
| | Rebooting with a cable plugged in |
| | Running with the GPU enabled |

The kernel logs of the tested build (hotplug, cold boot over Thunderbolt and
HDMI, DPMS, mode changes, lid and replug) contain no oops, BUG, panic or kernel
WARNING with a call trace. They do contain non-fatal driver warnings and Apple
firmware log messages marked WARNING or ERROR, for example
`IOMFB WARNING: set_timings() called after timings were started` during mode
changes and `HDMI DPTX connect failed: -11` at an HDMI cold boot, followed by a
successful retry. None of them stopped the display from working.

## Requirements

- MacBook Pro 14" M3 Max (J514M). The patches target this board only.
- Omarchy Mac with `linux-aurora 7.3.0.aurora11` as the running stock kernel,
  plus `aura`, `uboot-aurora` and Limine as Omarchy installs them.
- macOS still installed on the machine. It is the way back if the bootloader
  fails (see [RECOVERY.md](RECOVERY.md)).
- `sudo`, and the power adapter plugged in.

## Install

The release asset `m3max-display-prebuilt-202612092016.tar` holds the built
kernel package, the patched bootloader and the device trees. It unpacks into
this folder and provides exactly the files the scripts read.

```sh
git clone https://github.com/Schnitti86/m3max-display
cd m3max-display
curl -L -o prebuilt/m3max-display-prebuilt-202612092016.tar \
  https://github.com/Schnitti86/m3max-display/releases/download/v0.1.0/m3max-display-prebuilt-202612092016.tar
(cd prebuilt && sha256sum -c SHA256SUMS)    # must print: OK
tar -xf prebuilt/m3max-display-prebuilt-202612092016.tar
sudo ./install-test.sh
sudo ./persist.sh on
```

Then reboot and choose `linux-m3max` in the boot menu.

- `install-test.sh` installs the package `linux-m3max` (an extra boot entry,
  `linux-aurora` stays the default) and the patched bootloader. It keeps a copy
  of your original bootloader as `m1n1/boot.bin.old` on the ESP and in `backup/`.
- `persist.sh on` keeps the patched bootloader across system updates (see below).

Undo everything: `sudo ./rollback.sh`.

## System updates

Without `persist.sh on`, the next `aura` or kernel update rebuilds the stock
bootloader, and the external display is gone after the next reboot.

`persist.sh on` copies the tested bootloader parts to `/usr/local/lib/m3max/boot`
and adds a marked block to `/etc/default/update-m1n1` that sets
`M1N1_UPDATE_DISABLED=1`. The update hook then leaves `boot.bin` alone. This
has a price, so keep in mind:

- **The bootloader is frozen.** It no longer follows `aura` or `linux-aurora`
  updates until `sudo ./persist.sh off`.
- **A new linux-aurora release may not fit the frozen bootloader.** The frozen
  image carries the device trees of 7.3.0-11. Before installing a new
  `linux-aurora` release, consider `sudo ./persist.sh off` (stock bootloader,
  no external display) until a matching build of this project exists.
- **`linux-m3max` is a local package.** It gets no updates from the repositories.
- **Update with `omarchy update`**, not `pacman -Syu`, and do not reboot if its
  boot check says not to.
- If an update leaves `/etc/default/update-m1n1.pacnew`, merge it by hand and
  keep the m3max block in the real file. `./persist.sh status` warns about this.
- After every update, check: `sudo ./persist.sh status`.

## Contents

| Path | What |
|---|---|
| `patches/kernel/` | 8 patches on linux-aurora (base commit in `BASE`) |
| `patches/aura/` | 4 patches on aura (base commit in `BASE`) |
| `packaging/linux-m3max/` | PKGBUILD and the kernel `config` of the tested build |
| `install-test.sh` | installs `linux-m3max` (extra boot entry) and the patched bootloader |
| `persist.sh on\|off\|status` | keeps the patched bootloader across system updates |
| `rollback.sh` | back to stock: removes the package, restores the stock bootloader |
| `boot-menu.sh on\|off` | shows the Limine menu for 15 s |
| `collect-logs.sh` | writes a log report after a boot that reached the desktop |
| `build.sh`, `stage.sh` | build kernel, bootloader image and package from source |
| `RECOVERY.md`, `NOTFALL.md` | what to do if the machine does not start (English, German) |

**Debug tools.** `preflight.sh`, `debug-boot.sh`, `flight.sh`,
`flight-recorder.py`, `late-load.sh` and `flight/` were used during bring-up
(boot-time kernel log recorder, debug boot entry, late driver loading). They are
not needed for normal use and expect the diagnostic module parameters of kernel
patch 0008.

## Build from source

Not yet reproduced from a clean clone. Outline:

1. Clone [omacom/linux-aurora](https://github.com/omacom/linux-aurora) into
   `kernel/` and [aurora-silicon/aura](https://github.com/aurora-silicon/aura)
   into `aura/`.
2. Check out the commits in `patches/kernel/BASE` and `patches/aura/BASE`, and
   apply each series with `git am`.
3. Copy `packaging/linux-m3max/config` to `kernel/.config`.
4. Build aura (`make -C aura`), then run
   `M3MAX_AURA_BASE=$(cat patches/aura/BASE) ./build.sh`.

## Sources and licenses

The prebuilt bundle contains binaries built from these sources:

| Component | Upstream source | Changes | License |
|---|---|---|---|
| Linux kernel (`linux-m3max`) | [omacom/linux-aurora](https://github.com/omacom/linux-aurora), tag `aurora-7.3.0-11`, commit `1a7ab9adbe32` | `patches/kernel/`, config in `packaging/linux-m3max/config` | GPL-2.0 |
| Bootloader stage 1 (`aura.bin`) | [aurora-silicon/aura](https://github.com/aurora-silicon/aura), commit `9fecef9d1bda` (main, 2026-12-03) | `patches/aura/` | GPL-2.0-only and MIT, see aura's `LICENSE` |
| U-Boot (inside `boot.bin`) | Arch package `uboot-aurora 2026.07.aurora12-1`, from [aurora-silicon/u-boot](https://github.com/aurora-silicon/u-boot) | none | GPL-2.0-or-later |
| Device trees (inside `boot.bin`) | the installed `linux-aurora 7.3.0.aurora11-1`, plus `t6034-j514m.dtb` from the patched kernel | as above | mostly GPL-2.0+ OR MIT (per file) |

- **The patches** change kernel and aura code and are licensed like the files
  they change (kernel: GPL-2.0; aura: see its `LICENSE`).
- **The scripts and documentation** in this repository are MIT, see
  [LICENSE](LICENSE).

The kernel package is published exactly as tested. It contains the build
user, host and build paths of the machine it was built on.

## Upstream

The goal is to land this in linux-aurora and aura so that no extra package is
needed. The patch series still contains bring-up diagnostics (kernel patch
0008) and old `dell6k:` project prefixes; it is not ready to submit as is.

Written with the help of Claude Code, and tested on my own MacBook as described
above.

## License

The scripts and tools in this repository are MIT-licensed, see [LICENSE](LICENSE).

The kernel patches in `patches/` and the kernel configuration in `packaging/linux-m3max/config` change or derive from the Linux kernel. Like the kernel itself, they are licensed under the GNU General Public License, version 2 only (GPL-2.0-only), see [patches/LICENSE](patches/LICENSE).
