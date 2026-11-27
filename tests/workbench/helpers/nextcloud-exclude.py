# Drives the real nextcloudcmd with the exclude files that the sync unit
# hands it, against a Nextcloud with nothing in it (nextcloud-server.py), and
# reads from the server's log which files the client uploaded. A file that
# was left out is the proof that the client matched the pattern; a file that
# should stay is the proof that the pattern did not match too much.
#
#   nextcloud-exclude.py SYNC-SCRIPT NEXTCLOUDCMD SERVER.PY WORKDIR
import os
import re
import subprocess
import sys
import time

script, nextcloudcmd, server, work = sys.argv[1:5]
PORT = 18765
LOG = os.path.join(work, "server.log")

# ravnix.nextcloud.exclude as tests/workbench/nextcloud-exclude.nix sets it.
PATTERNS = [
    ".git",
    "node_modules/",
    "*.tmp",
    "Documents/Vault/.obsidian/workspace.json",
    "Documents/Vault/.obsidian/plugins/remotely-save",
    "Documents/Notes/.obsidian/workspace.json",
    "Documents/Vault2/x.txt",
    "Elsewhere/skip.txt",
]

# The account: each file, and whether the sync keeps it (True) or leaves it
# out (False).
TREE = {
    "Documents/a.txt": True,
    "Documents/b.tmp": False,
    "Documents/Vault/a.md": True,
    "Documents/Vault/.obsidian/app.json": True,
    "Documents/Vault/.obsidian/workspace.json": False,
    "Documents/Vault/.obsidian/plugins/remotely-save/data.json": False,
    "Documents/Vault/.obsidian/plugins/other/data.json": True,
    "Documents/Vault/.git/HEAD": False,
    "Documents/Vault/sub/.git/HEAD": False,
    "Documents/Vault/node_modules/x.js": False,
    "Documents/Vault/sub/node_modules/y.js": False,
    "Documents/Notes/.obsidian/workspace.json": False,
    "Documents/Other/.obsidian/workspace.json": True,
    "Documents/Vault2/x.txt": False,
    "Elsewhere/skip.txt": False,
    "Elsewhere/keep.txt": True,
    "Elsewhere/node_modules": True,
    "Elsewhere/.git/HEAD": False,
}

# What each folder's exclude file holds: the bare patterns and the path
# patterns under the folder, with the folder's name taken off.
BARE = PATTERNS[:3]
WANT = {
    "/": PATTERNS,
    "/Documents": BARE
    + [
        "Vault/.obsidian/workspace.json",
        "Vault/.obsidian/plugins/remotely-save",
        "Notes/.obsidian/workspace.json",
        "Vault2/x.txt",
    ],
    "/Documents/Vault": BARE + [".obsidian/workspace.json", ".obsidian/plugins/remotely-save"],
}

failed = []


def fail(msg):
    failed.append(msg)
    print("FAIL: " + msg)


def patterns_of(path):
    with open(path) as f:
        return [l.strip() for l in f if l.strip() and not l.startswith("#")]


def sync(folder, exclude_file, name):
    """Run the client on a fresh local copy of the folder; return what it uploaded."""
    prefix = "" if folder == "/" else folder[1:] + "/"
    local = os.path.join(work, name)
    for path in TREE:
        if path.startswith(prefix):
            full = os.path.join(local, path[len(prefix):])
            os.makedirs(os.path.dirname(full), exist_ok=True)
            open(full, "w").write(path)
    open(LOG, "w").close()
    home = os.path.join(work, "home")
    env = dict(
        os.environ,
        HOME=home,
        XDG_CONFIG_HOME=home,
        QT_QPA_PLATFORM="offscreen",
        NC_USER="nobody",
        NC_PASSWORD="x",
    )
    os.makedirs(home, exist_ok=True)
    cmd = [nextcloudcmd, "--non-interactive", "-h", "--exclude-anchored", exclude_file, "--path", folder, local, "http://127.0.0.1:%d" % PORT]
    p = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=120)
    uploaded = set()
    for line in open(LOG):
        method, path = line.rstrip("\n").split(" ", 1)
        if method == "PUT":
            uploaded.add(path.removeprefix("/remote.php/dav/files/nobody/"))
    return uploaded, p.stdout + p.stderr


def expected(folder):
    prefix = "" if folder == "/" else folder[1:] + "/"
    return {p for p, kept in TREE.items() if kept and p.startswith(prefix)}


# The runs of the unit: one per folder, each with its own exclude file.
runs = re.findall(r"--exclude-anchored (\S+) \\\n\s*--path (\S+) (\S+) (\S+)", open(script).read())
folders = [r[1] for r in runs]
if sorted(folders) != sorted(WANT):
    fail("the unit syncs %s, the test expects %s" % (folders, list(WANT)))

srv = subprocess.Popen([sys.executable, "-I", server, str(PORT), LOG])
try:
    for _ in range(100):
        try:
            import socket

            socket.create_connection(("127.0.0.1", PORT), 1).close()
            break
        except OSError:
            time.sleep(0.1)
    for exclude_file, folder, _local, _url in runs:
        got = patterns_of(exclude_file)
        if folder in WANT and got != WANT[folder]:
            fail("%s: the exclude file holds %s, not %s" % (folder, got, WANT[folder]))
        uploaded, out = sync(folder, exclude_file, "run" + folder.replace("/", "_"))
        want = expected(folder)
        if uploaded != want:
            fail(
                "%s: uploaded but should have stayed local: %s; left out but should have synced: %s\n%s"
                % (folder, sorted(uploaded - want), sorted(want - uploaded), out[-1500:])
            )
        if not uploaded:
            fail("%s: nothing was uploaded, so the run proves nothing\n%s" % (folder, out[-1500:]))

    # The control: the patterns as they are, run on a folder below the account
    # root, do not match the paths of the account, because the client reads a
    # pattern relative to the folder it syncs. That is what taking the
    # folder's name off is for.
    raw = os.path.join(work, "raw.lst")
    open(raw, "w").write("\n".join(PATTERNS) + "\n")
    uploaded, out = sync("/Documents/Vault", raw, "control")
    if "Documents/Vault/.obsidian/workspace.json" not in uploaded:
        fail("the control did not upload workspace.json: the client anchors the patterns elsewhere than assumed\n" + out[-1500:])
finally:
    srv.kill()

sys.exit(1 if failed else 0)
