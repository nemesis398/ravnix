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
CTRL, SHIFT, SHIFT_R, ALT, ALTGR, SUPER, F23 = 29, 42, 54, 56, 100, 125, 193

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


def journal(text, count):
    """Waits until the unit's journal has that many lines with the text."""
    machine.wait_until_succeeds(f"[ $(journalctl -u {UNIT} | grep -c '{text}') = {count} ]")


def cursor():
    """The end of the unit's journal."""
    machine.succeed("journalctl --sync")
    shown = machine.succeed(f"journalctl -u {UNIT} -n 1 --show-cursor")
    return shown.strip().splitlines()[-1].removeprefix("-- cursor: ")


def assert_quiet(since):
    """Whatever was typed since, the unit's journal has no line about it."""
    machine.succeed("journalctl --sync")
    said = machine.succeed(f"journalctl -u {UNIT} -q -o cat --after-cursor='{since}'")
    assert said == "", f"typing is logged: {said}"


def watch(unit, dev, log):
    machine.succeed(
        f"systemd-run --collect --unit={unit} --property=StandardOutput=file:{log} "
        f"stdbuf -oL /run/current-system/sw/bin/evtest /dev/input/{dev}"
    )
    machine.wait_until_succeeds(f"grep -q 'Testing ... (interrupt to exit)' {log}")


def keys(log):
    """(code, value) of every key event, repeats left out."""
    text = machine.succeed(f"cat {log}")
    found = re.findall(r"type 1 \(EV_KEY\), code (\d+) \([^)]*\), value (\d+)", text)
    return [(int(c), int(v)) for c, v in found if v != "2"]


watched, seen = 0, 0


def listen():
    """Watches kanata's output from here on; a new kanata has a new one."""
    global watched, seen
    machine.execute("systemctl stop watch-out")
    watched, seen = watched + 1, 0
    watch("watch-out", node(UNIT), f"/tmp/out-{watched}.log")


def new_keys(presses=1):
    """The events since the last call, once that many keys were pressed and
    everything is up again."""
    global seen
    for _ in range(100):
        events = keys(f"/tmp/out-{watched}.log")[seen:]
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


def wait_until_taken():
    """Waits until kanata has the keyboard. One that cannot grab it closes it, so
    it is held when the same kanata still has it open a bit later."""
    last = None
    for _ in range(300):
        pid = prop("MainPID")
        has = [
            n for n in nodes(KEYBOARD)
            if machine.execute(f"readlink /proc/{pid}/fd/* | grep -qx /dev/input/{n}")[0] == 0
        ]
        if pid != "0" and has:
            if pid == last:
                return
            last = pid
        else:
            last = None
        time.sleep(0.3)
    raise AssertionError("kanata never took the keyboard")


def assert_colemak():
    """kanata has the keyboard, and what it types comes out in the layout."""
    wait_until_taken()
    listen()
    got = chars(press("e"))
    assert got == [(US["f"], [])], f"E types {got}"


def assert_german(name):
    """kanata is gone, and the raw keyboard types as printed."""
    machine.wait_until_fails(f"grep -qx {UNIT} /sys/class/input/event*/device/name")
    watch(name, node(KEYBOARD), f"/tmp/{name}.log")
    machine.fail(f"grep -q 'grabbed by another process' /tmp/{name}.log")
    machine.send_key("e")
    machine.wait_until_succeeds(f"grep -q 'code {US['e']} (KEY_E), value 0' /tmp/{name}.log")
    machine.succeed(f"systemctl stop {name}")


def restart(before_start=""):
    """A fresh start, with the count of the restarts at 0."""
    machine.succeed(f"systemctl stop {UNIT}; systemctl reset-failed {UNIT} || true")
    if before_start:
        machine.succeed(before_start)
    machine.succeed(f"systemctl start {UNIT}")


def wait_for_restarts(count):
    machine.wait_until_succeeds(f"[ $(systemctl show -P NRestarts {UNIT}) -ge {count} ]", timeout=60)


machine.wait_for_unit(f"{UNIT}.service")
machine.wait_for_unit("greetd.service")
wait_until_taken()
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
    # The order says that kanata starts first, not that it has the keyboard by
    # then. That it has it when somebody types is what the typed text shows.
    started = int(prop("ExecMainStartTimestampMonotonic"))
    greeter = int(prop("ExecMainStartTimestampMonotonic", "greetd"))
    assert 0 < started <= greeter, f"kanata started at {started}, the greeter at {greeter}"
    machine.wait_until_tty_matches("1", "Username")
    for place in "ertuio":
        machine.send_key(place)
    machine.wait_until_tty_matches("1", "fpbluy")

listen()

with subtest("every key of the base layer, and none of them in the journal"):
    since = cursor()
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
    assert_quiet(since)

with subtest("AltGr and Shift reach the umlauts' letters"):
    for letter, (place, _) in UMLAUTS.items():
        assert chars(press(f"alt-{place}")) == [(US[letter], [ALTGR])], letter
        assert chars(press(f"alt-shift-{place}")) == [(US[letter], [SHIFT, ALTGR])], letter

with subtest("another keyboard is left alone"):
    # It stays until the next one is there: kanata misses a new device that gets
    # the event number of the one before it (it never reads its inotify queue,
    # and the kernel drops an event equal to the last one in the queue).
    machine.succeed("systemd-run --unit=other python3 /etc/second-keyboard.py 'Some other keyboard' /tmp/other")
    machine.wait_until_succeeds(f"journalctl -u {UNIT} | grep -q 'Some other keyboard.* is ignored'")
    watch("watch-other", node("Some other keyboard"), "/tmp/free-other.log")
    machine.fail("grep -q 'grabbed by another process' /tmp/free-other.log")
    machine.succeed("systemctl stop watch-other")

# The Copilot key as it was measured on the laptop: Super, Shift and F23, 1 ms
# apart, let go in reverse.
COPILOT_DOWN = [(SUPER, 1, 1), (SHIFT, 1, 1), (F23, 1, 30)]
COPILOT_UP = [(F23, 0, 1), (SHIFT, 0, 1), (SUPER, 0, 50)]
batches = 0


def down(code):
    return [(code, 1, 20)]


def up(code):
    return [(code, 0, 20)]


def tap(*codes):
    return [event for code in codes for event in down(code) + up(code)]


def type_on_second(*parts):
    """Types the events on the second keyboard, and returns what came out of
    kanata, after which no key may be down."""
    global batches, seen
    batches += 1
    lines = "".join(f"{c} {v} {ms}\n" for part in parts for c, v, ms in part)
    machine.succeed(f"cat > /tmp/second <<'EOF'\n{lines}end\nEOF")
    machine.wait_until_succeeds(f"[ $(grep -c end /tmp/second.log) = {batches} ]")
    time.sleep(0.3)
    events = keys(f"/tmp/out-{watched}.log")[seen:]
    seen += len(events)
    assert held(out) == "[]", f"still down: {held(out)}; raw {events}"
    assert F23 not in [c for c, _ in events], f"F23 came through: {events}"
    return events


def types(want, *parts):
    """Asserts what the events on the second keyboard type: (code, modifiers)."""
    events = type_on_second(*parts)
    got = chars(events)
    assert got == want, f"typed {got}, not {want}; raw {events}"


machine.succeed(
    "systemd-run --unit=second --property=StandardOutput=file:/tmp/second.log "
    f"python3 /etc/second-keyboard.py '{KEYBOARD}' /tmp/second"
)
# kanata takes a keyboard of that name that comes later.
journal(f"registering .*{KEYBOARD}", 2)
time.sleep(1)
since = cursor()

with subtest("all 30 symbols with the Copilot key, one per hold"):
    assert len(SYMBOLS) == 30
    for place, symbol in SYMBOLS.items():
        types([char(symbol)], COPILOT_DOWN, tap(US[place]), COPILOT_UP)
    # The Copilot key alone, and typing after it.
    got = type_on_second(COPILOT_DOWN, COPILOT_UP)
    assert got[:2] == [(SUPER, 1), (SHIFT, 1)], f"the Copilot key alone: {got}"
    assert sorted(got[2:]) == [(SHIFT, 0), (SUPER, 0)], f"the Copilot key alone: {got}"
    types([char("a")], tap(US["a"]))

with subtest("several symbols in one hold, and a roll over them"):
    types([char("!"), char("{"), char("[")], COPILOT_DOWN, tap(US["q"], US["s"], US["d"]), COPILOT_UP)
    # Each next key goes down before the one before it is up. The Shift of a
    # symbol must not reach the next one: { to [ would be { twice.
    types(
        [char("{"), char("["), char("("), char("=")],
        COPILOT_DOWN,
        down(US["s"]), down(US["d"]), up(US["s"]), down(US["f"]), up(US["d"]), down(US["g"]),
        up(US["f"]), up(US["g"]),
        COPILOT_UP,
    )

with subtest("a key that is down while the Copilot key goes down or up"):
    # E types f, then the symbol, whichever of E and the Copilot key goes first.
    types([char("f"), char("!")], down(US["e"]), COPILOT_DOWN, up(US["e"]), tap(US["q"]), COPILOT_UP)
    types([char("f"), char("!")], down(US["e"]), COPILOT_DOWN, tap(US["q"]), COPILOT_UP, up(US["e"]))
    # A symbol stays the symbol, and the next key is of the base layer.
    types([char("!"), char("f")], COPILOT_DOWN, down(US["q"]), COPILOT_UP, up(US["q"]), tap(US["e"]))
    types([char("["), char("f")], COPILOT_DOWN, down(US["d"]), COPILOT_UP, tap(US["e"]), up(US["d"]))

with subtest("the keys the Symbols layer leaves alone"):
    # Tab, Caps Lock, Space, Enter, 1, Backspace, AltGr (Backspace here) and
    # the printed # (Alt) and Alt (AltGr).
    places = [15, 58, 57, 28, US["1"], 14, ALTGR, US["\\"], ALT]
    want = [15, 1, 57, 28, US["1"], 14, 14, ALT, ALTGR]
    events = type_on_second(COPILOT_DOWN, tap(*places), COPILOT_UP)
    # The Copilot key's own Super and Shift, up again before the first key.
    assert sorted(events[:4]) == [(SHIFT, 0), (SHIFT, 1), (SUPER, 0), (SUPER, 1)], f"{events}"
    assert events[4:] == [(c, v) for c in want for v in (1, 0)], f"{events[4:]}, not {want}"

with subtest("the Copilot key drops a left Shift or Super that a finger holds, not a right Shift"):
    types([char("!"), char("f")], down(SHIFT), COPILOT_DOWN, tap(US["q"]), COPILOT_UP, tap(US["e"]), up(SHIFT))
    types([(US["f"], [SHIFT])], down(SHIFT), tap(US["e"]), up(SHIFT))
    types([char("!"), char("f")], down(SUPER), COPILOT_DOWN, tap(US["q"]), COPILOT_UP, tap(US["e"]), up(SUPER))
    types([(US["f"], [SUPER])], down(SUPER), tap(US["e"]), up(SUPER))
    types([(US["f"], [SHIFT_R])], down(SHIFT_R), COPILOT_DOWN, COPILOT_UP, tap(US["e"]), up(SHIFT_R))

with subtest("nothing that was typed with the Copilot key is in the journal"):
    assert_quiet(since)
machine.succeed("systemctl stop second other")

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

raw = node(KEYBOARD)
port = machine.succeed(f"basename $(readlink -f /sys/class/input/{raw}/device/device)").strip()
UNPLUG = f"echo -n {port} > /sys/bus/serio/drivers/atkbd/unbind"
PLUG = f"echo -n {port} > /sys/bus/serio/drivers/atkbd/bind"

with subtest("a start that finds no keyboard is tried again until it does"):
    mode = machine.succeed(f"stat -c %a /dev/input/{raw}").strip()
    for what, spoil, mend in (
        ("unreadable", f"chmod 0 /dev/input/{raw}", f"chmod {mode} /dev/input/{raw}"),
        ("not there yet", UNPLUG, PLUG),
    ):
        print(f"the keyboard is {what}")
        restart(before_start=spoil)
        wait_for_restarts(1)
        machine.succeed(mend)
        assert_colemak()

with subtest("a keyboard that goes away and comes back is taken again"):
    restart()
    assert_colemak()
    before = prop("MainPID")
    machine.succeed(UNPLUG)
    machine.wait_until_succeeds(
        f"journalctl _PID={before} | grep -q 'removing kbd device: /dev/input/'"
    )
    machine.succeed(PLUG)
    assert_colemak()
    # The same kanata took it, not a new one.
    assert prop("MainPID") == before, f"{prop('MainPID')}, not {before}"

with subtest("a killed kanata comes back"):
    restart()
    wait_until_taken()
    machine.succeed(f"systemctl kill -s KILL {UNIT}")
    wait_for_restarts(1)
    assert_colemak()
    assert prop("NRestarts") == "1", prop("NRestarts")

with subtest("Left Ctrl, Space and Esc give the German keys back until the next start"):
    wait_until_taken()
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
    assert_colemak()

with subtest("a kanata that keeps dying leaves the German keys"):
    for _ in range(40):
        if prop("ActiveState") == "failed":
            break
        machine.wait_until_succeeds(
            f"[ $(systemctl show -P MainPID {UNIT}) != 0 ] || systemctl is-failed {UNIT}"
        )
        machine.execute(f"systemctl kill -s KILL {UNIT}")
        time.sleep(0.5)
    machine.wait_until_succeeds(f"systemctl is-failed {UNIT}", timeout=30)
    assert prop("NRestarts") == "15", prop("NRestarts")
    assert_german("german-failed")
    restart()
    assert_colemak()
    print(machine.succeed(f"journalctl -u {UNIT} --no-pager | tail -20"))
