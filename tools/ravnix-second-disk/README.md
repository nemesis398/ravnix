# ravnix-second-disk

Erases the laptop's second internal disk and partitions it for the rescue
system and the local backup. The disk is the one `ravnix.laptop.secondDisk`
names by model and serial; a laptop that sets it has the command, with that
disk built in, and changes in nothing else.

```sh
sudo ravnix-second-disk format --dry-run   # shows everything, writes nothing
sudo ravnix-second-disk format
```

It prints the disk's model, serial and size, what lies on it now and what
takes its place, and asks for the last four characters of the serial. Then it
erases the disk, and while it formats it asks twice for the passphrase of the
rescue system. The new disk (`hosts/laptop/second-disk.nix`):

| Partition label | Size | Holds |
| --- | --- | --- |
| `disk-second-ESP` | 1 GiB | vfat, the rescue system's own boot files |
| `disk-second-rescue` | 40 GiB | LUKS2, opened as `rescue`, with btrfs in it |
| `disk-second-backup` | 300 GiB | btrfs with the label `ravnix-backup`, not encrypted, since the backup in it is |

The rest stays unallocated.

```sh
sudo ravnix-second-disk install-rescue SYSTEM
```

puts a rescue system (`nixosModules.rescue`, see
[`ravnix-rescue`](../ravnix-rescue/README.md)) into the second partition, over
an older one. SYSTEM is the store path of its built
`config.system.build.toplevel`. The command makes the checks of `format`,
refuses a disk without the layout and a system that is not a rescue system for
this very disk, and asks for the partition's passphrase. `nixos-install` then
runs in a mount namespace of its own, and everything is unmounted and closed
afterwards, also when it fails. The boot files go to that disk's own ESP, and
no EFI variable changes. At the end it notes the time in
`/var/lib/ravnix/rescue-installed`, which `ravnix-update` reads to say when the
rescue system is old.

| Exit | Means |
| --- | --- |
| 0 | done, or the dry run is |
| 1 | refused: not root, the lock is held, another disk or none, a disk too small, a wrong answer, or `/dev/mapper/rescue` exists |
| 2 | refused: the disk is in use |
| 3 | bad usage |
| 4 | the formatting or the installation failed and is half done; run it again |

After 1, 2 and 3 nothing was written to any disk.

The rescue system runs the same `format` with huginn's disk built in, to
reinstall huginn (`lib/write-disk.nix` makes both).

## What keeps it off every other disk

1. **No disk is an argument.** `hosts/laptop/second-disk-command.nix` builds
   in the model, the serial and the `/dev/disk/by-id` path, and a second
   `--serial` or `--device` is bad usage, not an override.
2. **The laptop's own disk is refused by name.** Its serial as the second
   disk's is an evaluation error, and the command compares the two again.
3. **`ravnix-disk-guard` finds the disk**, exactly one with both values, and
   must print the very path that the program that writes has built in.
4. **The kernel is asked for the disk alone** (`O_EXCL`). It refuses while a
   partition is mounted, is swap or carries a mapping, also where lsblk and
   so the guard see nothing: in the mount namespace of a service.
5. **The lock** that an installation, `ravnix-rescue` and a run of the local
   backup take too, `/run/lock/ravnix-huginn-disk.lock`, is held from before
   the first check until the last program that writes has ended.
6. **Both checks run again** after the question, which may have stood there
   for an hour.
7. **The writing goes through the disk's by-id links only**, also for the
   partitions. disko would take `/dev/disk/by-partlabel`, which a clone of
   the disk on USB could win. disko's own destroy step is not used: it removes
   LVM groups and ZFS pools by name, which can lie on other disks as well.

An open `/dev/mapper/rescue` is refused because disko would put the new file
system into it, whichever disk it lies on. Old signatures at the place of a
new partition are wiped, since disko would keep a file system or a LUKS
header that it finds there, and with it the old passphrase.

## Tests and bench

- `ravnix-second-disk-tests`: every refusal, every exit code, the question
  and the arguments, with scripts in place of the guard, lsblk and the
  programs that write.
- `laptop-second-disk` (`tests/laptop/second-disk.nix`): the installed command
  in a VM with two NVMe disks of one model and a USB disk with the same
  partition labels. After every refusal the kernel's counters of all three
  disks must show no write.
- `laptop-second-disk-script` (`tests/laptop/second-disk-script.nix`): the
  laptop mounts, opens and waits for nothing of the disk, and the program
  that writes names no other device.
- `rescue-system` (`tests/rescue/system.nix`): `install-rescue` in a VM, and
  the system it installed, booted.
- `ravnix-second-disk-bench`: reads the whole built-in configuration and
  prints the usage. What follows needs root and a disk.

## Known gaps

- A process that has the disk open without claiming it, such as a QEMU VM
  that boots it, is not in use to the guard or the kernel. Only the lock
  covers that, and only for programs that take it.
- Between the second check and the first write lies a moment, the start of the
  format program. `wipefs` refuses a disk on which something was mounted or
  opened by then. Between its write and the end of the formatting, about half
  a minute, nothing looks again: what opens a partition in that time is
  written over while it is in use. Only that disk is affected.
- NVMe disks only: the by-id path is built as udev writes it for those.
- Each `install-rescue` leaves the older rescue systems' store paths on the
  partition. `nix-collect-garbage -d` in the rescue system removes them.
- When the command is killed with SIGKILL while it formats,
  `/dev/mapper/rescue` can stay open. The next run refuses until
  `cryptsetup close rescue`.
