# Run inside the interpreter of bwm, after the path set-up of its entry script
# (tests/desktop/bitwarden-menu-clipboard-mode.nix prepends it). Prints what it
# found and exits 1 on a problem.
#
# It runs bwm's own daemon loop (DmenuRunner.run) on a scripted series of
# requests, with the menu replaced by a recorder of bwm.CLIPBOARD, the mode the
# menu would copy or type in. Each request is what one `bwm` invocation sends
# the running daemon: nothing for a plain `bwm` (it sends no arguments), or
# {"clipboard": True} for `bwm -C`. The first round is the daemon's own start,
# whose arguments come through the constructor and not as a request.
import sys
import threading
import traceback

problems = []

import bwm  # noqa: E402
import bwm.bwm as main  # noqa: E402

real_dmenu_run = main.dmenu_run


class Server:
    """The daemon's side of bwm's manager, driven by a script."""

    def __init__(self, requests):
        self.requests = list(requests)
        self.kill_flag = threading.Event()
        self.args_flag = threading.Event()
        self.cache_time_expired = threading.Event()
        self.args = {}
        outer = self

        class Start:
            def wait(self):
                # The next invocation: none left ends the daemon.
                if not outer.requests:
                    outer.kill_flag.set()
                    return
                req = outer.requests.pop(0)
                if req:
                    outer.args = req
                    outer.args_flag.set()

            def clear(self):
                pass

            def is_set(self):
                return True

        self.start_flag = Start()

    def get_args(self):
        return self.args


class Vault:
    autotype = ""
    prev_entry = None


def modes(started_with_c, requests):
    """bwm.CLIPBOARD as the menu sees it in each round."""
    seen = []

    def menu(vault):
        seen.append(bwm.CLIPBOARD)
        return None  # Escape: nothing chosen

    main.dmenu_run = menu
    runner = object.__new__(main.DmenuRunner)
    runner.server = Server([None] + requests)  # round 1: the start itself
    runner.background = False
    runner.vault = Vault()
    runner.vaults = [runner.vault]
    runner._set_timer = lambda: None
    bwm.CLIPBOARD = True if started_with_c else None  # as __init__ sets it
    runner.run()
    return seen


PLAIN, COPY = None, {"clipboard": True}
CASES = [
    # (started with -C, the requests after the start, the mode in each round)
    (True, [PLAIN], [True, False]),
    (True, [PLAIN, COPY, PLAIN], [True, False, True, False]),
    (False, [COPY, PLAIN, PLAIN], [False, True, False, False]),
    (False, [PLAIN], [False, False]),
]

for started, requests, want in CASES:
    try:
        got = [bool(m) for m in modes(started, requests)]
    except Exception:  # noqa: BLE001 - any crash is the finding
        problems.append("the loop raised:\n" + traceback.format_exc())
        continue
    label = ("bwm -C" if started else "bwm") + " then " + ", ".join(
        "bwm -C" if r else "bwm" for r in requests
    )
    print(label + ": copy in rounds " + str(got))
    if got != want:
        problems.append(label + ": wanted copy " + str(want) + ", got " + str(got))

# The copy menu's two keys. The real dmenu_select runs a stand-in for fuzzel
# that prints the first login and exits with $FAKE_RC (0 for Enter, 10 for the
# key bound to custom-1, which the config's command line gives Shift+Enter);
# the real dmenu_run reads the pick. Copy mode: Enter copies the user name and
# the custom key the password; typing mode and a card are not touched.
import os  # noqa: E402
import stat  # noqa: E402

import bwm.bwtype  # noqa: E402

tmp = sys.argv[1]
fake = os.path.join(tmp, "fake-fuzzel")
with open(fake, "w") as f:
    f.write("#!/bin/sh\ngrep -m1 '(l) '\nexit ${FAKE_RC:-0}\n")
os.chmod(fake, os.stat(fake).st_mode | stat.S_IXUSR)
bwm.CONF.read_string("[dmenu]\ndmenu_command = " + fake + " --dmenu\n")


real_type_entry = main.type_entry


def pick(copy, rc, login=None):
    """What one pick in dmenu_run copied and typed: (copied, typed)."""
    os.environ["FAKE_RC"] = str(rc)
    bwm.ENV = os.environ.copy()
    copied, typed = [], []
    record = lambda text, detach=False: copied.append(text) or True  # noqa: E731
    main.type_clipboard = record
    bwm.bwtype.type_clipboard = record
    # Copy mode runs bwm's own type_entry (it copies the password); typing mode
    # would start wtype, so it is only recorded.
    main.type_entry = lambda entry, atype="": (
        real_type_entry(entry, atype) if bwm.CLIPBOARD is True else typed.append(entry["name"])
    )
    main.dmenu_err = lambda prompt: copied.append("ERR " + str(prompt))
    v = Vault()
    v.folders = {}
    v.collections = {}
    v.orgs = {}
    v.entries = [{"type": 1, "name": "site", "folderId": None,
                  "login": login if login is not None else {"username": "alice", "password": "s3cret"}}]
    bwm.CLIPBOARD = copy
    res = real_dmenu_run(v)
    return copied, typed, res


KEYS = [
    # (label, copy mode, fuzzel exit code, login, copied, typed)
    ("copy, Enter", True, 0, None, ["alice"], []),
    ("copy, Shift+Enter", True, 10, None, ["s3cret"], []),
    ("copy, Enter, no user name", True, 0, {"password": "x"}, ["ERR This entry has no user name"], []),
    ("typing, Enter", False, 0, None, [], ["site"]),
    ("typing, Shift+Enter", False, 10, None, [], ["site"]),
]
for label, copy, rc, login, want_copied, want_typed in KEYS:
    try:
        copied, typed, res = pick(copy, rc, login)
    except Exception:  # noqa: BLE001
        problems.append(label + ": raised:\n" + traceback.format_exc())
        continue
    print(label + ": copied " + str(copied) + ", typed " + str(typed))
    if (copied, typed) != (want_copied, want_typed):
        problems.append(label + ": wanted copied " + str(want_copied) + " typed " + str(want_typed)
                        + ", got " + str(copied) + " " + str(typed))

for p in problems:
    print("PROBLEM: " + p)
sys.exit(1 if problems else 0)
