# The cases of tests/hardware/laptop-layout-timing.nix: argv[1] is kanata's
# simulator, argv[2] the layout. A case is a line of the simulator's input
# (d: down, u: up, t: wait in ms) and what has to come out, as "+KEY" and "-KEY"
# with the time of each in ms.
import os
import re
import subprocess
import sys
import tempfile

simulator, layout = sys.argv[1:]

# The place, named as on a US keyboard -> what the simulator calls its output.
BASE = {
    "q": "Q", "w": "W", "e": "F", "r": "P", "t": "B", "y": "J", "u": "L", "i": "U", "o": "Y",
    "p": "Equal", "a": "A", "s": "R", "d": "S", "f": "T", "g": "G", "h": "M", "j": "N", "k": "E",
    "l": "I", ";": "O", "z": "Z", "x": "X", "c": "C", "v": "D", "b": "V", "n": "K", "m": "H",
    "1": "Kb1", "0": "Kb0", "spc": "Space", "ret": "Enter", "tab": "Tab", "f5": "F5",
}
failures = []
count = 0


def simulate(line):
    with tempfile.NamedTemporaryFile("w", suffix=".txt") as file:
        file.write(line)
        file.flush()
        run = subprocess.run(
            [simulator, "-c", layout, "-s", file.name],
            capture_output=True, text=True, env=os.environ | {"HOME": "/tmp"}, check=False,
        )
    if run.returncode:
        sys.exit(f"{line}: {run.stderr}")
    now, out = 0, []
    for word in run.stdout.split():
        if wait := re.fullmatch(r"t:(\d+)ms", word):
            now += int(wait[1])
        elif key := re.fullmatch(r"out:([↓↑])(\S+)", word):
            out.append(({"↓": "+", "↑": "-"}[key[1]] + key[2], now))
    return out


def case(line, want):
    """The output, without its times, is want."""
    global count
    count += 1
    got = [key for key, _ in simulate(line)]
    if got != want.split():
        failures.append(f"{line}\n  gives  {' '.join(got)}\n  wanted {want}")


def chord(gap, place, up=4):
    return f"d:lmet t:{gap} d:{place} t:50 u:{place} t:{up} u:lmet t:20 "


def typed(key):
    return f"+LGui +{key} -{key} -LGui "


# The firmware's pairs: 1.1 to 3.2 ms were measured, and a kanata that comes
# late sees both at once or a bit further apart.
for gap in range(9):
    case(chord(gap, "p"), typed("P"))
    case(chord(gap, "l"), typed("L"))
# A person's, from the first millisecond after the limit on.
for gap in (9, 10, 12, 15, 20, 50, 500, 5000):
    case(chord(gap, "p"), typed("Equal"))
    case(chord(gap, "l"), typed("I"))

# Every other key with Super is the layout's, however fast it comes.
for place, key in BASE.items():
    for gap in (1, 15) if place not in ("p", "l") else (15,):
        case(chord(gap, place), typed(key))

# Both keys one after the other, each twice, and the letters of the places right
# after them and before them.
case((chord(2, "p") + chord(1, "l")) * 2, (typed("P") + typed("L")) * 2)
case(
    "d:lmet t:1 d:l t:50 u:l t:3 u:lmet t:1 d:l t:1 u:l t:1 d:p t:1 u:p t:20",
    typed("L") + "+I -I +Equal -Equal",
)
case("d:l t:1 u:l t:1 " + chord(1, "l"), "+I -I " + typed("L"))
case("d:p t:1 " + chord(1, "l") + "u:p t:20", "+Equal " + typed("L") + "-Equal")
# The letter before the Super is a letter.
case("d:l t:1 d:lmet t:50 u:l t:1 u:lmet t:20", "+I +LGui -I -LGui")
# A second letter while Super is down is a person's, also right after a hotkey.
case("d:lmet t:1 d:l t:2 d:p t:20 u:p t:1 u:l t:1 u:lmet t:20", "+LGui +L +Equal -Equal -L -LGui")
# With a Shift that is held the firmware's pair is still one.
case("d:rsft t:90 " + chord(1, "l") + "u:rsft t:20", "+RShift " + typed("L") + "-RShift")

# The Copilot key is Super, Shift and F23, 1 ms apart: the places of P and L are
# symbols with it, + and }, and letters again after it.
for after in (1, 5, 30):
    copilot = f"d:lmet t:1 d:lsft t:1 d:f23 t:{after} "
    release = "u:f23 t:1 u:lsft t:1 u:lmet t:1 "
    for place, key in (("p", "Equal"), ("l", "RBracket")):
        case(
            f"{copilot}d:{place} t:20 u:{place} t:20 {release}",
            f"+LGui +LShift -LGui -LShift +LShift +{key} -LShift -{key}",
        )
    case(
        f"{copilot}{release}d:l t:20 u:l t:20 d:p t:20 u:p t:20",
        "+LGui +LShift -LGui -LShift +I -I +Equal -Equal",
    )

# No key waits on a timer: each comes out in the millisecond it goes down and up.
for place, key in BASE.items() | {("lmet", "LGui"), ("lsft", "LShift")}:
    count += 1
    out = simulate(f"t:100 d:{place} t:30 u:{place} t:100")
    if out != [(f"+{key}", 100), (f"-{key}", 130)]:
        failures.append(f"{place}, down at 100 and up at 130, gives {out}")

if failures:
    sys.exit("\n".join(failures) + f"\n{len(failures)} of {count} cases fail")
print(f"{count} cases pass")
