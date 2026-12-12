# A second keyboard, named by argv[1], for tests/hardware/laptop-layout-vm.nix.
# It prints "ready" once it exists, waits for the file argv[2], and then types
# each key code of the other arguments while it holds the Copilot key as that
# key was measured on the laptop: Super, Shift and F23, 1 ms apart, let go in
# reverse. QEMU's sendkey cannot: it sends a chord within microseconds.
import os
import sys
import time

from evdev import UInput, ecodes as e

name, go, codes = sys.argv[1], sys.argv[2], [int(c) for c in sys.argv[3:]]
COPILOT = (e.KEY_LEFTMETA, e.KEY_LEFTSHIFT, e.KEY_F23)
ui = UInput({e.EV_KEY: range(1, 240)}, name=name, vendor=1, product=1)


def key(code, value):
    ui.write(e.EV_KEY, code, value)
    ui.syn()
    time.sleep(0.001)


print("ready", flush=True)
while not os.path.exists(go):
    time.sleep(0.05)
for code in codes:
    for c in COPILOT:
        key(c, 1)
    time.sleep(0.03)
    key(code, 1)
    time.sleep(0.02)
    key(code, 0)
    time.sleep(0.02)
    for c in reversed(COPILOT):
        key(c, 0)
    time.sleep(0.05)
time.sleep(1)
