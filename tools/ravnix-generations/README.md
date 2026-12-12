# ravnix-generations

Makes the boot menu one a person can choose from: it names the entries by
date, change, kernel and days worked, and decides which systems stay in it.
`modules/common/generations.nix` runs it on every host that starts with
systemd-boot.

```
alpha                 2026-12-12 15:52  Bluetooth fix            Linux 7.3.8
alpha, before         2026-12-12 14:28  Allow window asks again  Linux 7.3.8
alpha, worked 6 days  2026-12-06 19:55  NAS folders in Thunar    Linux 7.2.9
```

```sh
ravnix-generations note TEXT [--esp DIR] [--host NAME]
ravnix-generations worked
ravnix-generations titles [--in-builder] [--esp DIR] [--host NAME]
ravnix-generations prune [--limit N] [--dry-run]
ravnix-generations release
```

All of it runs as root, except `prune --dry-run`, which anyone may run. The
exit code is 0 when it is done, 1 when something failed, with the reason on
standard error, and 2 for wrong arguments.

- **`note`** stores what changed in the running system, then sets the titles.
  A text that starts with `--` is passed as `note -- TEXT`.
- **`worked`** adds an hour to the booted system. A system that was only
  switched to has not proven that it starts, so it gets none.
- **`titles`** rewrites the `title` line of the entries in
  `DIR/loader/entries`, and nothing else.
- **`prune`** deletes the generations that do not stay, through `nix-env`
  from `PATH`, and prints what stays and why, and what goes. The menu follows
  only when the boot loader is installed again, which the module's unit does
  next. Until then the old entries still start, see "Deleted systems".
- **`release`** lets the store delete the systems that `prune` held back. It
  is for after the new menu, and the module's unit runs it there.

`--esp` is `/boot` by default, `--host` the machine's host name. `--root DIR`
puts a directory in place of `/` for all of it (the profile, the systems,
`/run`, the state, and `/boot` unless `--esp` is given); the tests and the
bench use it.

## The title

The host alone is the system that the `system` profile points to; every other
one is `, before`. From 24 hours on, either says `, worked N days` instead.
The date is that of the generation's link, in local time. The change is cut to
40 characters. The kernel is the one that the label in the system's
`boot.json` names. Columns are as wide as their widest text, in characters,
and what is not known is left blank.

An entry is rewritten only when its name is `nixos-*.conf`, it has one
`title` and one `version`, that generation exists, and its `init=` is that
generation's. So specialisations, other profiles and other systems keep their
entries byte for byte. The new file is written next to the old one, synced and
renamed over it, so an entry is whole whenever the power goes. NixOS's builder
finds an entry again by its file's name, which does not change, and so leaves
the new title alone.

The builder also removes entries, and a title written at that moment would
bring one back. So `note` and `titles` take the lock of a switch first,
`/run/nixos/switch-to-configuration.lock`, and wait up to 60 seconds for it.
Without it the note is kept, the titles stay as they are, and the exit code
is 1. Inside the builder the switch holds the lock already, so the module
passes `--in-builder` there, and nothing waits.

## What stays

- the system the profile points to, the running one and the booted one;
- the newest four;
- of each of the last four weeks, counted back from now, the one with the
  most hours, and at a tie the newest.

A system that is several generations counts once, as its newest, or as the one
that the profile points to. `prune` deletes nothing when the state is broken,
or when it cannot tell what is running or booted.

NixOS's builder shows only the last `configurationLimit` generations by
number. `--limit N`, which the module passes when that option is set, keeps at
most N systems, so that all of them are in the menu. They are taken in this
order:

1. the profile's, the running and the booted one, which stay even above N;
2. the one of the weeks with the most hours, if it has any;
3. the newest four;
4. the others of the weeks, by their hours.

## Deleted systems

Before `prune` deletes a generation, it makes a root of the garbage collector
for its system in `/nix/var/nix/gcroots/ravnix-generations`. Its entry is in
the menu until the boot loader is installed again, and until `release` removes
the roots, no collection can take the system away from under it. When the menu
cannot be written, the roots stay, and the next run that gets through removes
them.

## The state

`/var/lib/ravnix/generations.json`, by store path, because one system can be
several generations:

```json
{"systems": {"/nix/store/…": {"note": "Bluetooth fix", "hours": 31}}}
```

Without the file, `titles` does nothing. When it is empty or broken, `titles`
and `prune` touch nothing and fail, and the next `note` or `worked` moves it
aside to `generations.json.broken` and starts a new one.

## Known gaps

- After a broken state, the hours of every system start at 0 again. The next
  prune then keeps the newest system of each week, not the one that worked
  longest; the old numbers are in `generations.json.broken`.
- `worked` does not rewrite the menu, so `worked N days` is as old as the last
  switch, note or prune.
- Only `prune` holds back what it deletes. After `nix-collect-garbage -d` or
  `nix-env --delete-generations` by hand, the menu lists systems that may be
  gone until the boot loader is installed again.
- While the menu cannot be written, the deleted systems take up their space,
  also when the disk is nearly full (`min-free`).
- After a rollback the menu can hold up to eleven systems: the profile's, the
  running and the booted one can all be older than the newest four.
- With a limit of N, a prune may leave N systems, so each switch after it
  pushes the oldest one out of the menu, though not off the disk. That can be
  the booted system, until the next prune. The same happens when the
  profile's, the running and the booted system are more than N.
- `switch-to-configuration` does not wait for its lock. One that starts in the
  moment in which `note` or `titles` writes, or in the seconds in which the
  weekly run writes the menu, ends with "Could not acquire lock" and has to be
  started again. The other way round, a switch that is running then stops the
  weekly run, which collects no garbage until the next week.
- A `note` run by hand looks for the entries in `/boot`. A host whose entries
  are elsewhere needs `--esp`.
- With boot counting (`boot.loader.systemd-boot.bootCounting`) the builder
  compares an entry's content with the hash in its name, so a changed title
  would reset the counter at every switch. The module stays off there.
