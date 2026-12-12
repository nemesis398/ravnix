# The test script of tests/hardware/laptop-layout-vm.nix.
import json
import re
import time

KEYBOARD = "AT Translated Set 2 keyboard"
UNIT = "laptop-layout"

# Key codes by the US character of the place.
US = (
    dict(zip("1234567890-=", range(2, 14)))
    | dict(zip("qwertyuiop[]", range(16, 28)))
    | dict(zip("asdfghjkl;'`", range(30, 42)))
    | {"\\": 43}
    | dict(zip("zxcvbnm,./", range(44, 54)))
    | {" ": 57}
)
SHIFTED = dict(zip('!@#$%^&*()_+{}:"~|<>?', "1234567890-=[];'`\\,./"))
CTRL, SHIFT, SHIFT_R, ALT, ALTGR, SUPER = 29, 42, 54, 56, 100, 125

# What sendkey calls the keys that are no letter or digit.
QEMU = {
    " ": "spc", "-": "minus", "=": "equal", "[": "bracket_left", "]": "bracket_right",
    ";": "semicolon", "'": "apostrophe", "`": "grave_accent", ",": "comma", ".": "dot",
    "/": "slash", "<": "less",
}

# The place (its US character, < for the key left of Z) -> what it types.
BASE = (
    dict(zip("`1234567890-=", "`1234567890[]"))
    | dict(zip("qwertyuiop[]", "qwfpbjluy=\\/"))
    | dict(zip("asdfghjkl;'", "arstgmneio'"))
    | dict(zip("<zxcvbnm,./", "-zxcdvkh,.;"))
    | {" ": " "}
)
SYMBOLS = (
    dict(zip("qwertyuiop", "!@#$%^&*?+"))
    | dict(zip("asdfghjkl;", "<{[(=-)]}>"))
    | dict(zip("zxcvbnm,./", "`~\\|_:;'\"/"))
)
# Keys that type no character, and keys the layout leaves alone: sendkey's
# name -> the code it sends.
OTHERS = {
    "alt": ALTGR, "alt_r": 14, "backslash": ALT, "caps_lock": 1, "esc": 1, "ret": 28,
    "backspace": 14, "tab": 15, "ctrl": CTRL, "ctrl_r": 97, "meta_l": SUPER,
    "shift": SHIFT, "shift_r": SHIFT_R, "f5": 63, "up": 103, "delete": 111, "kp_5": 76,
}
# The umlauts of EurKEY: AltGr (the printed Alt) and the place of the letter.
UMLAUTS = {"a": ("a", "ä"), "o": ("semicolon", "ö"), "u": ("i", "ü"), "s": ("d", "ß")}
UPPER = {"a": "Ä", "o": "Ö", "u": "Ü", "s": "§"}


def nodes(name):
    return machine.succeed(
        "for d in /sys/class/input/event*; do "
        f"[ \"$(cat $d/device/name)\" = '{name}' ] && basename $d; done; true"
    ).split()


def node(name):
    found = nodes(name)
    assert len(found) == 1, f"{name}: {found}"
    return found[0]


def prop(name, unit=UNIT):
    return machine.succeed(f"systemctl show -P {name} {unit}").strip()


def watch(unit, dev, log):
    machine.succeed(
        f"systemd-run --unit={unit} --property=StandardOutput=file:{log} "
        f"stdbuf -oL /run/current-system/sw/bin/evtest /dev/input/{dev}"
    )
    machine.wait_until_succeeds(f"grep -q 'Testing ... (interrupt to exit)' {log}")


def keys(log):
    """(code, value) of every key event, repeats left out."""
    text = machine.succeed(f"cat {log}")
    found = re.findall(r"type 1 \(EV_KEY\), code (\d+) \([^)]*\), value (\d+)", text)
    return [(int(c), int(v)) for c, v in found if v != "2"]


seen = 0


def new_keys(presses=1):
    """The events since the last call, once that many keys besides the
    modifiers of the symbols were pressed and everything is up again."""
    global seen
    for _ in range(100):
        events = keys("/tmp/out.log")[seen:]
        pressed = sum(v for _, v in events)
        if pressed >= presses and 2 * pressed == len(events):
            break
        time.sleep(0.05)
    else:
        raise AssertionError(f"not {presses} keys pressed and let go: {events}")
    seen += len(events)
    return events


def press(chord):
    machine.send_key(chord)
    return new_keys(chord.count("-") + 1)


def chars(events):
    """(code, the modifiers down) for every press of no modifier."""
    down, typed = set(), []
    for code, value in events:
        if not value:
            down.discard(code)
        elif code in (CTRL, SHIFT, SHIFT_R, ALT, ALTGR, SUPER):
            down.add(code)
        else:
            typed.append((code, sorted(down)))
    return typed


def char(c):
    return (US[SHIFTED[c]], [SHIFT]) if c in SHIFTED else (US[c], [])


def held(dev):
    """The keys that are down on a device, as the kernel has them."""
    return machine.succeed(
        f"python3 -c 'import evdev; print(evdev.InputDevice(\"/dev/input/{dev}\").active_keys())'"
    ).strip()


def wait_for_output():
    machine.wait_until_succeeds(f"grep -qx {UNIT} /sys/class/input/event*/device/name")


def assert_german(log):
    """kanata is gone, and the raw keyboard types as printed."""
    machine.wait_until_fails(f"grep -qx {UNIT} /sys/class/input/event*/device/name")
    watch(log, node(KEYBOARD), f"/tmp/{log}.log")
    machine.fail(f"grep -q 'grabbed by another process' /tmp/{log}.log")
    machine.send_key("e")
    machine.wait_until_succeeds(f"grep -q 'code {US['e']} (KEY_E), value 0' /tmp/{log}.log")
    machine.succeed(f"systemctl stop {log}")


def restart():
    machine.succeed(f"systemctl reset-failed {UNIT}; systemctl start {UNIT}")
    wait_for_output()


machine.wait_for_unit(f"{UNIT}.service")
machine.wait_for_unit("greetd.service")
wait_for_output()
machine.wait_until_succeeds(f"journalctl -u {UNIT} | grep -q 'registering .*{KEYBOARD}'")
out = node(UNIT)

with subtest("kanata alone holds the keyboard, as a dynamic user"):
    uid = machine.succeed(f"awk '/^Uid:/ {{print $2}}' /proc/{prop('MainPID')}/status").strip()
    assert uid != "0", "kanata runs as root"
    print(machine.succeed(f"systemd-analyze security {UNIT}.service --no-pager | tail -3"))
    assert prop("LoadState", "copilot-key-super") == "masked"
    assert prop("ActiveState", "copilot-key-super") == "inactive"
    assert nodes("copilot-key-super") == []
    watch("watch-raw", node(KEYBOARD), "/tmp/raw.log")
    machine.succeed("grep -q 'grabbed by another process' /tmp/raw.log")
    machine.succeed("systemctl stop watch-raw")

with subtest("the output is what Sway and libinput look for"):
    ident = f"/sys/class/input/{out}/device/id"
    got = machine.succeed(f"cat {ident}/vendor {ident}/product {ident}/bustype").split()
    assert got == ["0001", "0001", "0011"], f"vendor, product, bus: {got}"
    machine.succeed(f"libinput quirks list /dev/input/{out} | grep -x AttrKeyboardIntegration=internal")

with subtest("the login screen gets the layout, before any login"):
    ready = int(prop("ActiveEnterTimestampMonotonic"))
    greeter = int(prop("ExecMainStartTimestampMonotonic", "greetd"))
    assert 0 < ready <= greeter, f"kanata ready at {ready}, the greeter started at {greeter}"
    machine.wait_until_tty_matches("1", "Username")
    for place in "ertuio":
        machine.send_key(place)
    machine.wait_until_tty_matches("1", "fpbluy")

watch("watch-out", out, "/tmp/out.log")

with subtest("every key of the base layer"):
    wrong = []
    for place, want in BASE.items():
        got = chars(press(QEMU.get(place, place)))
        if got != [char(want)]:
            wrong.append((place, want, got))
    for name, code in OTHERS.items():
        got = [c for c, v in press(name) if v]
        if got != [code]:
            wrong.append((name, code, got))
    assert not wrong, f"(place, wanted, got): {wrong}"
    assert chars(press("shift-e")) == [(US["f"], [SHIFT])]
    assert chars(press("meta_l-shift-a")) == [(US["a"], [SHIFT, SUPER])]

with subtest("AltGr and Shift reach the umlauts' letters"):
    for letter, (place, _) in UMLAUTS.items():
        assert chars(press(f"alt-{place}")) == [(US[letter], [ALTGR])], letter
        assert chars(press(f"alt-shift-{place}")) == [(US[letter], [SHIFT, ALTGR])], letter

with subtest("another keyboard is left alone"):
    # It stays until the next one is there: kanata misses a new device that gets
    # the event number of the one before it (it never reads its inotify queue,
    # and the kernel drops an event equal to the last one in the queue).
    machine.succeed(
        "systemd-run --unit=other --property=StandardOutput=file:/tmp/other.log "
        "python3 /etc/second-keyboard.py 'Some other keyboard' /tmp/go-other"
    )
    machine.wait_until_succeeds(f"journalctl -u {UNIT} | grep -q 'Some other keyboard.* is ignored'")
    watch("watch-other", node("Some other keyboard"), "/tmp/free-other.log")
    machine.fail("grep -q 'grabbed by another process' /tmp/free-other.log")
    machine.succeed("systemctl stop watch-other")

with subtest("all 30 symbols with the Copilot key, and no key left down"):
    assert len(SYMBOLS) == 30
    codes = " ".join(str(US[place]) for place in SYMBOLS)
    machine.succeed(
        "systemd-run --unit=second --property=StandardOutput=file:/tmp/second.log "
        f"python3 /etc/second-keyboard.py '{KEYBOARD}' /tmp/go {codes}"
    )
    # kanata takes a keyboard of that name that comes later.
    machine.wait_until_succeeds(
        f"[ $(journalctl -u {UNIT} | grep -c 'registering .*{KEYBOARD}') = 2 ]"
    )
    time.sleep(1)
    machine.succeed("touch /tmp/go /tmp/go-other")
    machine.wait_until_fails("systemctl is-active second")
    events = new_keys()
    got, want = chars(events), [char(c) for c in SYMBOLS.values()]
    assert got == want, f"typed {got}, not {want}; raw {events}"
    assert 193 not in [c for c, _ in events], "F23 came through"
    assert held(out) == "[]", f"still down: {held(out)}"
    # The Copilot key alone, and typing after it.
    machine.send_key("meta_l-shift-f23")
    got = new_keys(2)
    assert got == [(SUPER, 1), (SHIFT, 1), (SHIFT, 0), (SUPER, 0)], f"the Copilot key alone: {got}"
    assert chars(press("a")) == [(US["a"], [])]
    assert held(out) == "[]", f"still down: {held(out)}"

with subtest("Sway gives it EurKEY and types the umlauts"):
    machine.succeed(
        "systemd-run --unit=sway --setenv=XDG_RUNTIME_DIR=/run --setenv=WLR_BACKENDS=headless,libinput "
        "--setenv=WLR_RENDERER=pixman --setenv=LIBSEAT_BACKEND=noop "
        "--setenv=PATH=/run/current-system/sw/bin sway --config /etc/sway-test"
    )
    machine.wait_until_succeeds("test -e /tmp/typed")
    swaymsg = "SWAYSOCK=$(ls /run/sway-ipc.*.sock) swaymsg"
    machine.wait_until_succeeds(f"{swaymsg} -t get_tree | grep -q '\"app_id\": \"foot\"'")
    devices = json.loads(machine.succeed(f"{swaymsg} -r -t get_inputs"))
    mine = [d for d in devices if d["identifier"] == "1:1:laptop-layout" and d["type"] == "keyboard"]
    assert len(mine) == 1, f"Sway's inputs: {[(d['identifier'], d['type']) for d in devices]}"
    print(mine)
    got = (mine[0]["xkb_layout_names"], mine[0]["repeat_delay"], mine[0]["repeat_rate"])
    assert got == (["EurKEY (US)"], 250, 40), f"{got}"
    for shift, want in (("", {k: v[1] for k, v in UMLAUTS.items()}), ("shift-", UPPER)):
        for letter in want:
            press(f"alt-{shift}{UMLAUTS[letter][0]}")
    press("ret")
    machine.wait_until_succeeds("grep -qx 'äöüßÄÖÜ§' /tmp/typed", timeout=20)
    machine.succeed("systemctl stop sway")

with subtest("a keyboard that goes away and comes back is taken again"):
    raw = node(KEYBOARD)
    port = machine.succeed(f"basename $(readlink -f /sys/class/input/{raw}/device/device)").strip()
    machine.succeed(f"echo -n {port} > /sys/bus/serio/drivers/atkbd/unbind")
    machine.wait_until_succeeds(f"journalctl -u {UNIT} | grep -q 'removing kbd device: /dev/input/{raw}'")
    machine.succeed(f"echo -n {port} > /sys/bus/serio/drivers/atkbd/bind")
    machine.wait_until_succeeds(
        f"[ $(journalctl -u {UNIT} | grep -c 'registering .*{KEYBOARD}') = 3 ]"
    )
    time.sleep(1)
    assert chars(press("e")) == [(US["f"], [])]
    assert prop("NRestarts") == "0"

with subtest("a killed kanata comes back"):
    machine.succeed("systemctl stop watch-out")
    before = prop("MainPID")
    machine.succeed(f"systemctl kill -s KILL {UNIT}")
    machine.wait_until_succeeds(
        f"p=$(systemctl show -P MainPID {UNIT}); [ \"$p\" != 0 ] && [ \"$p\" != {before} ]"
    )
    wait_for_output()
    assert prop("NRestarts") == "1"

with subtest("Left Ctrl, Space and Esc give the German keys back until the next start"):
    machine.wait_until_succeeds(
        f"journalctl _SYSTEMD_INVOCATION_ID={prop('InvocationID')} | grep -q 'registering .*{KEYBOARD}'"
    )
    time.sleep(1)
    machine.send_key("ctrl-spc-esc")
    machine.wait_until_succeeds(f"[ $(systemctl show -P ActiveState {UNIT}) = inactive ]")
    # Longer than RestartSec: nothing brings it back on its own.
    time.sleep(5)
    end = [prop(p) for p in ("ActiveState", "Result", "ExecMainCode", "ExecMainStatus")]
    print("after the quit chord:", end)
    # Killed (2) by SIGTERM (15), which systemd counts as a clean end.
    assert end == ["inactive", "success", "2", "15"], f"{end}"
    assert_german("german-quit")
    restart()

with subtest("a kanata that keeps dying leaves the German keys"):
    for _ in range(8):
        if prop("ActiveState") == "failed":
            break
        machine.wait_until_succeeds(
            f"[ $(systemctl show -P MainPID {UNIT}) != 0 ] || systemctl is-failed {UNIT}"
        )
        machine.execute(f"systemctl kill -s KILL {UNIT}")
        time.sleep(0.5)
    machine.wait_until_succeeds(f"systemctl is-failed {UNIT}", timeout=30)
    assert prop("NRestarts") == "5", prop("NRestarts")
    assert_german("german-failed")
    restart()
    print(machine.succeed(f"journalctl -u {UNIT} --no-pager | tail -20"))
