"""Write a security key's handle for a known ed25519 public key.

A handle (what ssh-keygen -t ed25519-sk writes as the private file) holds
no secret: the public key, the application, the flags, the key handle the
token gave and a reserved string, in an unencrypted openssh-key-v1 file
(PROTOCOL.key, PROTOCOL.u2f). So one can be written for any ed25519 public
key, and ssh-keygen -y and ssh-add take it; only a signature needs the token
that made it, which no one has for this one.

    python3 sk-handle.py 'ssh-ed25519 AAAA... comment' APPLICATION OUT

writes OUT (mode 600) and OUT.pub, deterministically: the same arguments
give the same bytes.
"""

import base64
import os
import struct
import sys

SK_TYPE = b"sk-ssh-ed25519@openssh.com"
# SSH_SK_USER_PRESENCE_REQD, as ssh-keygen -t ed25519-sk sets it.
FLAGS = 0x01
# What a token would have given; any bytes do.
KEY_HANDLE = b"ravnix-test-sk-handle-no-token".ljust(64, b"\0")
CHECK = 0x5E5E5E5E


def string(b):
    return struct.pack(">I", len(b)) + b


def read_string(buf, at):
    (n,) = struct.unpack_from(">I", buf, at)
    at += 4
    if at + n > len(buf):
        raise ValueError("truncated key blob")
    return buf[at : at + n], at + n


def ed25519_pk(line):
    fields = line.split()
    if len(fields) < 2 or fields[0] != "ssh-ed25519":
        raise ValueError("not an ssh-ed25519 public key: " + line)
    blob = base64.b64decode(fields[1], validate=True)
    kind, at = read_string(blob, 0)
    pk, at = read_string(blob, at)
    if kind != b"ssh-ed25519" or len(pk) != 32 or at != len(blob):
        raise ValueError("malformed ssh-ed25519 key blob")
    return pk


def main(argv):
    if len(argv) != 4:
        sys.exit("usage: sk-handle.py ED25519_PUBLIC_KEY APPLICATION OUT")
    pk = ed25519_pk(argv[1])
    application = argv[2].encode()
    if not application.startswith(b"ssh:"):
        raise ValueError("an ssh application starts with ssh:")
    out = argv[3]
    comment = b""

    public = string(SK_TYPE) + string(pk) + string(application)
    private = (
        struct.pack(">II", CHECK, CHECK)
        + string(SK_TYPE)
        + string(pk)
        + string(application)
        + struct.pack(">B", FLAGS)
        + string(KEY_HANDLE)
        + string(b"")
        + string(comment)
    )
    # Padded to the cipher's block size, 8 for "none", with 1, 2, 3, ...
    private += bytes(range(1, (-len(private) % 8) + 1))
    body = (
        b"openssh-key-v1\0"
        + string(b"none")
        + string(b"none")
        + string(b"")
        + struct.pack(">I", 1)
        + string(public)
        + string(private)
    )
    b64 = base64.b64encode(body).decode()
    pem = "-----BEGIN OPENSSH PRIVATE KEY-----\n"
    pem += "".join(b64[i : i + 70] + "\n" for i in range(0, len(b64), 70))
    pem += "-----END OPENSSH PRIVATE KEY-----\n"

    fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(pem)
    with open(out + ".pub", "w") as f:
        f.write(SK_TYPE.decode() + " " + base64.b64encode(public).decode() + "\n")


if __name__ == "__main__":
    main(sys.argv)
