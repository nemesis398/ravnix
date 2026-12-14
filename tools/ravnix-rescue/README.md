# ravnix-rescue

The command of the rescue system (`nixosModules.rescue`, `hosts/rescue`): a
small NixOS on the laptop's second disk that boots without anything of the
first one, into a text console as root. It opens huginn's disk, restores from
the two backups and reinstalls huginn.

```sh
ravnix-rescue open [--rw]
ravnix-rescue snapshots --from local|nas
ravnix-rescue restore --from local|nas [--snapshot ID] [--path PATH] --to DIR [--overwrite]
ravnix-rescue reinstall
```

- `open` asks for the passphrase of huginn's disk and mounts the whole system
  at `/mnt/huginn`, read-only without `--rw`. It prints the command that
  closes it again: `umount -R /mnt/huginn && cryptsetup close cryptroot`. Only
  the root has to be there: another file system that cannot be mounted, such
  as a broken ESP, is named and left out, and its directory then shows the
  root's own, which is empty.
- `snapshots` lists the backups with their IDs and dates, the newest last.
  `local` is the repository on the second disk, which it mounts read-only for
  the time it reads. `nas` is the one on the NAS's rest-server. It asks for
  the repository's password, for the NAS also for the login, and for the
  address where the configuration has none.
- `restore` brings a file or a directory back, below its whole old path:
  `/home/alice/notes` goes to `DIR/home/alice/notes`. Without `--path` it is
  the whole backup, and without `--snapshot` the newest one. It asks for what
  `snapshots` asks for. A path that is not in the backup is an error. A file
  that exists stays as it is without `--overwrite`. That is also true of the
  files that a restore which ended early left half-written, so repeat such a
  restore with `--overwrite`, which compares every file with the backup.
- `reinstall` erases huginn's disk, installs huginn from the flake in the
  rescue system's store, and restores the home. Before it erases anything it
  opens the repository, lists the backups, asks for one, looks for the home in
  it and shows its date. Without such a backup it goes on only after the typed
  sentence `erase without a backup`. The erasing is
  `ravnix-second-disk format` with huginn's disk built in: its checks, what it
  shows and its question, the last four characters of the serial
  ([README](../ravnix-second-disk/README.md)). Each further stage asks again,
  and one that failed can be repeated, the restore also from another backup.
  It overwrites what an earlier try left. At the end it prints the command
  that makes the firmware's entry and what is still to do: an update, since
  the configuration is the one from the day the rescue system was built, and
  the passwords of both backups in `/var/lib/ravnix`, since nothing outside
  the home is restored.

| Exit | Means |
| --- | --- |
| 0 | done |
| 1 | refused, not found, or a wrong passphrase or password |
| 2 | refused: huginn's disk is in use |
| 3 | bad usage or configuration |
| 4 | it failed half-way, and says what is left |

After 1, 2 and 3 nothing was written. Only `open --rw` and `reinstall` ever
write to huginn's disk, and no argument names a disk: the model, the serial
and the `/dev/disk/by-id` paths come from the configuration.

A typed password is not shown and reaches restic through a pipe, so it is in
no argument, no environment and no file.

## A private flake

```nix
nixosConfigurations.huginn-rescue = nixpkgs.lib.nixosSystem {
  modules = [
    ravnix.nixosModules.rescue
    ./me.nix # ravnix.laptop.{diskModel, diskSerial, secondDisk}, ravnix.user
    {
      nixpkgs.hostPlatform = "x86_64-linux";
      system.stateVersion = "26.05";
      ravnix.rescue.flake = self;
    }
  ];
};
```

`ravnix.rescue.host` (default `huginn`) is the laptop's name among the
flake's `nixosConfigurations`. `ravnix.rescue.repository` follows
`ravnix.services.restic-server`. A laptop's own `ravnix.backup.nas` does not
belong here: the module of the options refuses it under another host name.

Build it on huginn and install it on the second disk, again whenever the
configuration changed much:

```sh
system=$(nix build --no-link --print-out-paths .#nixosConfigurations.huginn-rescue.config.system.build.toplevel)
sudo ravnix-second-disk install-rescue "$system"
```

`ravnix-update` says when that was more than 90 days ago.

## The firmware's entry

No program writes one. The firmware finds the disk by its fallback path
`EFI/BOOT/BOOTX64.EFI`, in its boot menu. An entry with a name is made once,
by hand on huginn, with the disk's path as `ravnix-second-disk format
--dry-run` prints it:

```sh
sudo efibootmgr --create-only --disk /dev/disk/by-id/nvme-Example_SSD_2TB_EXAMPLE1SERIAL \
  --part 1 --label huginn-rescue --loader '\EFI\systemd\systemd-bootx64.efi'
sudo efibootmgr --bootorder 0001,0003,0002   # huginn, huginn-rescue, the rest
```

`efibootmgr` alone prints the numbers and the order there is now.

## A new disk in huginn

`reinstall` takes only the disk the configuration names. For a replacement,
copy the flake in the rescue system, change `ravnix.laptop.diskModel` and
`diskSerial` in the copy, and switch to a rescue system built from it:

```sh
cp -r "$(readlink -f /etc/ravnix/flake)" /root/flake && chmod -R u+w /root/flake
nixos-rebuild switch --flake /root/flake#huginn-rescue
```

## Tests and bench

- `ravnix-rescue-tests`: every refusal, every exit code, the order of the
  programs and their arguments, with scripts in their place, and the hidden
  password on a pseudo terminal.
- `rescue-module` (`tests/rescue/module.nix`): what the module makes of a host.
- `rescue-system` (`tests/rescue/system.nix`): the whole way in a VM, from
  `install-rescue` to the boot of the reinstalled system, with the kernel's
  counters of what was written to which disk.
- `ravnix-rescue-bench`: reads a command line and prints the usage.

## Known gaps

- `reinstall` reads the list of the files before it erases, not their content.
  `restic check --read-data` does that, and takes as long as a restore.
- After a crash of huginn, a read-only `open` can miss the last seconds before
  it, since it does not replay btrfs' log. `open --rw` does.
- `restore` sets the owner, the mode and the times of directories that exist
  as the backup has them, also without `--overwrite`.
- Ctrl-C while `reinstall` erases or installs leaves huginn's new disk open.
  The next run refuses until it is closed. During the restore it ends only
  that, and `reinstall` asks again.
- The installation needs the network for the packages that are not in the
  rescue system's store.
- The passphrase is typed with the German layout, whatever
  `ravnix.laptop.keyboardLayout` says.
- The FIDO2 slot is not enrolled again: run `systemd-cryptenroll` in the new
  huginn.
