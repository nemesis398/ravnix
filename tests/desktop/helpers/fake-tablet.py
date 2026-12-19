"""The button pad of an XP-Pen Deco 01 V2, for the VM test of desktop-sway.

A virtual HID device (/dev/uhid) with the pad's name and report descriptor, as
the kernel's hid_uclogic gives them to the real one. So a press takes the whole
way: HID usage, the hwdb's remap, libinput, Sway's bindings. It presses the
eight buttons one after the other, the first one held for a second.

usage: fake-tablet (as root, with the uhid module loaded)
"""

import glob
import os
import struct
import sys
import time

NAME = "UGTABLET 10 inch PenTablet Pad"
CREATE2, INPUT2 = 11, 12
BUS_VIRTUAL = 6
REPORT = 0xF7
DESCRIPTOR = bytes.fromhex(
    "05010907a10185f7050d0939a0750195088101"
    "05091901290895 0a14250181029546 8101c0c0".replace(" ", "")
)


def event(kind, payload):
    return struct.pack("<I", kind) + payload


def create():
    head = struct.pack(
        "<128s64s64sHHIIII",
        NAME.encode(), b"", b"",
        len(DESCRIPTOR), BUS_VIRTUAL, 0x28BD, 0x0905, 0x0100, 0,
    )
    return event(CREATE2, head + DESCRIPTOR.ljust(4096, b"\0"))


def report(buttons):
    data = struct.pack("<BBH8x", REPORT, 0, buttons)
    return event(INPUT2, struct.pack("<H", len(data)) + data)


def node():
    for path in glob.glob("/sys/class/input/event*/device/name"):
        with open(path) as name:
            if name.read().strip() == NAME:
                return path
    return None


def main():
    uhid = os.open("/dev/uhid", os.O_RDWR)
    os.write(uhid, create())
    deadline = time.monotonic() + 60
    while not node():
        if time.monotonic() > deadline:
            sys.exit("the kernel made no input node for the pad")
        time.sleep(0.2)
    # udev and Sway take the new keyboard in meanwhile.
    time.sleep(8)
    for button in range(8):
        os.write(uhid, report(1 << button))
        time.sleep(1 if button == 0 else 0.1)
        os.write(uhid, report(0))
        time.sleep(1)


main()
