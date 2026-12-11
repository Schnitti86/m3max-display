#!/usr/bin/python3 -I
"""m3max: Flugschreiber. Schreibt jede Kernelmeldung sofort auf die Platte.

Liest /dev/kmsg (von Anfang an, also auch alles vor dem Start) und haengt die
Zeilen an die Logdatei an; nach jedem gelesenen Schub folgt ein fsync. Setzt
die Maschine zurueck oder haengt sie, steht bis auf die letzten Millisekunden
alles in der Datei.

Aufruf: flight-recorder.py LOGDATEI [SEKUNDEN] [--on REGEX PFAD=WERT]...

--on: Sobald eine Kernelzeile auf REGEX passt, wird WERT einmalig nach PFAD
geschrieben (mehrere --on mit derselben REGEX sind erlaubt). Damit schaltet
der Flugschreiber Diagnose genau an der Stelle scharf, an der sie gebraucht
wird (z. B. printk_delay und Debug-Meldungen ab der letzten Probe-Stufe vor
dem Haenger), statt den ganzen Start zu bremsen. Jede Ausloesung steht als
"[flight-recorder: ...]"-Zeile im Log.
"""
import os
import re
import select
import sys
import time

args = sys.argv[1:]
triggers = []          # [compiled regex, [(path, value), ...], fired]
while "--on" in args:
    i = args.index("--on")
    pat, action = args[i + 1].encode(), args[i + 2]
    del args[i:i + 3]
    target, _, value = action.partition("=")
    for t in triggers:
        if t[0].pattern == pat:
            t[1].append((target, value))
            break
    else:
        triggers.append([re.compile(pat), [(target, value)], False])

path = args[0]
limit = float(args[1]) if len(args) > 1 else 0
end = time.monotonic() + limit if limit else None

kmsg = os.open("/dev/kmsg", os.O_RDONLY | os.O_NONBLOCK)
out = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o644)


def fmt(rec: bytes) -> bytes:
    # "prio,seq,usec,flags;text\n KEY=val..." -> "[   12.345678] text"
    head, _, rest = rec.partition(b";")
    text = rest.split(b"\n", 1)[0]
    try:
        usec = int(head.split(b",")[2])
        return b"[%5d.%06d] %s\n" % (usec // 1000000, usec % 1000000, text)
    except (IndexError, ValueError):
        return text + b"\n"


def fire(line: bytes) -> list:
    notes = []
    for t in triggers:
        if t[2] or not t[0].search(line):
            continue
        t[2] = True
        for target, value in t[1]:
            try:
                with open(target, "w") as f:
                    f.write(value + "\n")
                res = "ok"
            except OSError as e:
                res = "FEHLER %s" % e.strerror
            notes.append(("[flight-recorder: %s -> %s = %s: %s]\n"
                          % (t[0].pattern.decode(), target, value, res)).encode())
    return notes


while end is None or time.monotonic() < end:
    if not select.select([kmsg], [], [], 1.0)[0]:
        continue
    buf = []
    while True:
        try:
            line = fmt(os.read(kmsg, 8192))
        except BlockingIOError:
            break
        except BrokenPipeError:      # Ringpuffer uebergelaufen, Zeilen fehlen
            buf.append(b"[flight-recorder: Zeilen verloren]\n")
            continue
        buf.append(line)
        if triggers:
            buf.extend(fire(line))
    if buf:
        os.write(out, b"".join(buf))
        os.fsync(out)
