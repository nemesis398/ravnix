# Run inside the interpreter of bwm, after the path set-up of its entry script
# (tests/desktop/bitwarden-menu-prompts.nix prepends it). Prints what it found and
# exits 1 on a problem. argv[1] is a scratch directory.
import os
import sys

scratch = sys.argv[1]
problems = []


def check(ok, what):
    if not ok:
        problems.append(what)


def conf(text):
    path = os.path.join(scratch, "config.ini")
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    import bwm

    bwm.reload_config(path)
    return bwm


FUZZEL = "[dmenu]\ndmenu_command = fuzzel --dmenu\n"
bwm = conf(FUZZEL)
from bwm.menu import dmenu_cmd  # noqa: E402

# The secret prompts: hidden, and with their question.
for prompt in ("Password", "Verify password", "Enter Password", "client_secret"):
    cmd = dmenu_cmd(1, prompt)
    check("--password" in cmd, "%s: input is not hidden: %r" % (prompt, cmd))
    check("--prompt=%s " % prompt in cmd, "%s: no question: %r" % (prompt, cmd))
    check(cmd[:2] == ["fuzzel", "--dmenu"], "%s: the command was changed: %r" % (prompt, cmd))

# A caller that says so, whatever the text.
cmd = dmenu_cmd(0, "Enter 2FA Code", obscure=True)
check("--password" in cmd, "obscure=True is not hidden: %r" % (cmd,))
check("--lines=0" in cmd, "no line count for 0: %r" % (cmd,))

# The menus that only look like it: "Password Options" and "Password Length?"
# have to stay readable, and keep their question.
for prompt in ("Password Options", "Password Length?", "Entries", "Select Two Factor Auth type.", "Passwords"):
    cmd = dmenu_cmd(7, prompt)
    check("--password" not in cmd, "%s: input is hidden in a menu: %r" % (prompt, cmd))
    check("--prompt=%s " % prompt in cmd, "%s: no question: %r" % (prompt, cmd))
    check("--lines=7" in cmd, "%s: no line count: %r" % (prompt, cmd))
check(
    "--password" not in dmenu_cmd(1, "Password", obscure=False),
    "obscure=False still hides",
)

# What the login asks, through bwm's own get_passphrase with no pinentry in the
# config (the module sets none): the master password is read hidden, the 2FA
# code is not (bwm 0.6.0 calls get_passphrase("2FA Code", obscure=False)). A
# stand-in `fuzzel` first on bwm's PATH records the arguments it was started with.
stub_dir = os.path.join(scratch, "stub")
os.makedirs(stub_dir, exist_ok=True)
stub = os.path.join(stub_dir, "fuzzel")
with open(stub, "w", encoding="utf-8") as f:
    f.write('#!/bin/sh\nprintf "%s\\n" "$@" > "$0.args"\nprintf "typed\\n"\n')
os.chmod(stub, 0o755)
conf(FUZZEL)
bwm.ENV["PATH"] = stub_dir + os.pathsep + bwm.ENV.get("PATH", "")
bwm.CLI = False
from bwm.bwm import get_passphrase  # noqa: E402


def asked(*args, **kwargs):
    if os.path.exists(stub + ".args"):
        os.remove(stub + ".args")
    got = get_passphrase(*args, **kwargs)
    with open(stub + ".args", encoding="utf-8") as f:
        return got, f.read().split("\n")


got, argv = asked()
check(got == "typed", "the master password was not read from fuzzel: %r" % (got,))
check("--password" in argv, "the master password is shown: %r" % (argv,))
check("--prompt=Enter Password " in argv, "no question for the master password: %r" % (argv,))
got, argv = asked("2FA Code", obscure=False)
check(got == "typed", "the 2FA code was not read from fuzzel: %r" % (got,))
check("--password" not in argv, "the 2FA code is hidden: %r" % (argv,))
check("--prompt=Enter 2FA Code " in argv, "no question for the 2FA code: %r" % (argv,))

# A question is one argument, whatever it holds, and cannot be read as a flag.
for prompt in ("-evil", "two words", "--password", "a=b"):
    cmd = dmenu_cmd(1, prompt, obscure=False)
    check("--prompt=%s " % prompt in cmd, "question %r is not one argument: %r" % (prompt, cmd))
    check("--password" not in cmd, "question %r made a flag: %r" % (prompt, cmd))

# The line count is the caller's.
check("--lines=24" in dmenu_cmd(24, "Entries"), "no --lines=24")

# [dmenu_passphrase] obscure = False turns hiding off for fuzzel too.
conf(FUZZEL + "[dmenu_passphrase]\nobscure = False\n")
check("--password" not in dmenu_cmd(1, "Password"), "obscure = False in config.ini is ignored")

# What the command is for the real fuzzel check.
conf(FUZZEL)
with open(os.path.join(scratch, "password.argv"), "w", encoding="utf-8") as f:
    f.write("\n".join(dmenu_cmd(1, "Password")) + "\n")

# The menus bwm knew keep upstream's commands.
for name, want in {
    "dmenu": ["dmenu", "-p", "Entries", "-l", "3"],
    "bemenu": ["bemenu", "-p", "Entries", "-l", "3"],
    "rofi": ["rofi", "-dmenu", "-p", "Entries", "-l", "3"],
    "wofi": ["wofi", "--dmenu", "-p", "Entries", "-L", "4"],
}.items():
    conf("[dmenu]\ndmenu_command = %s\n" % name)
    got = dmenu_cmd(3, "Entries")
    check(got == want, "%s changed: %r, want %r" % (name, got, want))
conf("[dmenu]\ndmenu_command = rofi\n")
check(dmenu_cmd(1, "Password")[-1] == "-password", "rofi no longer hides a password")
conf("[dmenu]\ndmenu_command = something-else\n")
check(dmenu_cmd(3, "Entries") == ["something-else"], "an unknown menu got flags")

for p in problems:
    print("  " + p)
print("bwm prompts: %d problems" % len(problems))
sys.exit(1 if problems else 0)
