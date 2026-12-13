# A second keyboard, named by argv[1], for tests/hardware/laptop-layout-vm.nix.
# It stays until it is stopped and takes its keys from the FIFO argv[2], which
# it makes once it exists: a line is "CODE VALUE PAUSE", the pause in ms after
# the event, and for the line "end" it prints "end" and when each event since the
# last one was sent, in ms: a pause in a VM is longer than asked. QEMU's sendkey
# cannot type the Copilot key or F10 as the laptop does, keys 1 ms apart: it
# sends a chord within microseconds.
import os
import sys
import time

from evdev import UInput, ecodes as e

name, fifo = sys.argv[1:]
ui = UInput({e.EV_KEY: range(1, 240)}, name=name, vendor=1, product=1)
os.mkfifo(fifo)
# Open for writing too, so that a writer that ends is no end of the file.
sent = []
with open(os.open(fifo, os.O_RDWR)) as lines:
    for line in lines:
        if line == "end\n":
            print("end", *sent, flush=True)
            sent.clear()
            continue
        code, value, pause = map(int, line.split())
        ui.write(e.EV_KEY, code, value)
        ui.syn()
        sent.append(round(time.monotonic() * 1000, 2))
        time.sleep(pause / 1000)
