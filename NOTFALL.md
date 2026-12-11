# Notfall: Omarchy startet gar nicht mehr

Das passiert nur, wenn der neue Bootloader selbst abstürzt (vor dem Limine-Menü).

1. MacBook aus. Power-Taste gedrückt halten bis "Startoptionen" erscheint.
2. "Macintosh HD" wählen (macOS).
3. Terminal öffnen:

       diskutil list        # Partition "EFI - OMARC" suchen, z. B. disk0s4
       sudo diskutil mount disk0s4
       sudo cp /Volumes/EFI*/m1n1/boot.bin.old /Volumes/EFI*/m1n1/boot.bin

4. Neu starten -> Omarchy startet wie vorher.

Startet nur der Testkernel nicht: einfach im Limine-Menü den normalen
Eintrag (linux-aurora) wählen, er ist Standard. Der Testeintrag heißt linux-m3max.
