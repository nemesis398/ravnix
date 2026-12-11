# ravnix-update

Brings the flake inputs of huginn and muninn up to date through a bump
branch, the gate and the private flake, and asks at the end whether to
switch. It is built in steps over several tasks; this part is the config and
the command line.

```
ravnix-update [--fresh] [--config FILE]
```

`--config` defaults to `/etc/ravnix/update.json`, which
`modules/workbench/update.nix` writes (`ravnixCheckout`, `privateCheckout`,
`hosts`, `inputs`, `applyCommands`, `gateTimeoutMinutes`). Without a
terminal on standard input it exits 64 before anything runs; 75 means
another run holds the lock.

`child.odin` is a copy of claude-roll's (itself ravnix-notify's); a shared
library is out of scope. Keep the copies in step by hand.

The bench runs `ravnix-update lock-diff bench/old.lock bench/new.lock`,
the difference of two hand-made locks; it prints one line per top-level
input that moved.
