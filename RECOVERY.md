# Emergency: Omarchy does not start at all

English version of `NOTFALL.md`.

This only happens if the new bootloader itself crashes.
That is before the Limine boot menu appears.

## Fix: put the original bootloader back (from macOS)

1. Shut the MacBook down.
   Press and hold the power button until "Startup Options" appears.
2. Choose "Macintosh HD" (macOS).
3. Open Terminal and run:

       diskutil list        # find the partition "EFI - OMARC", e.g. disk0s4
       sudo diskutil mount disk0s4
       sudo cp /Volumes/EFI*/m1n1/boot.bin.old /Volumes/EFI*/m1n1/boot.bin

   Use the disk name you found in `diskutil list`.
   `disk0s4` is only an example.

4. Restart. Omarchy starts as before.

## Only the test kernel does not start

In the Limine boot menu, choose the normal entry (`linux-aurora`).
It is the default.
The test entry is called `linux-m3max`.
