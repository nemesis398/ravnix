"""swaymsg without its 3 s limit, for the VM test of desktop-sway.

swaymsg gives up on a reply after 3 s ("Unable to receive IPC response") and
has no flag to wait longer. On a loaded build machine a reload, which runs
every line of the config again, takes longer than that: under 16 busy cores
the test failed there in every run, on a Sway that answered a moment later.
This client sends the same message and waits as many seconds as it is told.

usage: sway-ipc SECONDS SOCKET TYPE [PAYLOAD...]

TYPE is the number of a message of Sway's IPC (sway-ipc(7)): 0 runs a command,
1 lists the workspaces, 3 the outputs, 4 is the tree. The payload words are
joined with spaces, as swaymsg joins its arguments. The reply's JSON goes to
stdout. Like swaymsg, it exits 2 when a command of the reply did not succeed.
"""

import json
import socket
import struct
import sys

MAGIC = b"i3-ipc"
HEADER = struct.Struct("=6sII")
RUN_COMMAND = 0


def read_exactly(sock, size):
    data = b""
    while len(data) < size:
        chunk = sock.recv(size - len(data))
        if not chunk:
            sys.exit("sway closed the socket before its reply was complete")
        data += chunk
    return data


def main():
    seconds, path, kind = float(sys.argv[1]), sys.argv[2], int(sys.argv[3])
    payload = " ".join(sys.argv[4:]).encode()
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(seconds)
        sock.connect(path)
        sock.sendall(HEADER.pack(MAGIC, len(payload), kind) + payload)
        header = read_exactly(sock, HEADER.size)
        magic, length, reply_kind = HEADER.unpack(header)
        if magic != MAGIC or reply_kind != kind:
            sys.exit(f"not the reply to {kind}: {magic!r}, type {reply_kind}")
        reply = read_exactly(sock, length).decode()
    sys.stdout.write(reply)
    if kind == RUN_COMMAND:
        if not all(entry.get("success") for entry in json.loads(reply)):
            sys.exit(2)


main()
