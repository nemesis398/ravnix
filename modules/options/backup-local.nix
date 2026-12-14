# The home's backup to a partition of the laptop's second disk
# (modules/common/backup-local.nix).
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  backup = config.ravnix.backup.local;

  local = types.submodule {
    options = {
      partitionLabel = mkOption {
        type = types.strMatching "[A-Za-z0-9._-]{1,36}" // {
          description = "GPT partition label: letters, digits and `._-`, at most 36";
        };
        example = "disk-second-backup";
        description = ''
          The label of the backup's partition in the partition table, as
          `lsblk -o PARTLABEL` prints it; `ravnix-second-disk` writes
          `disk-second-backup`. The partition must also hold a btrfs with
          the label `ravnix-backup`. No other partition may carry either
          label, and none on a USB disk is taken. The repository is the
          root of that file system; the first run creates it on an empty
          one.
        '';
      };

      passwordFile = mkOption {
        # A string, not a path: a path would copy the password into the
        # store.
        type = types.strMatching "/[^[:space:]]+";
        default = "/var/lib/ravnix/local-backup-password";
        description = ''
          The file with the repository's password, one line, owned by root
          with mode 0600, outside the Nix store. ravnix does not write it,
          and a run without it fails. Make an item with a new password in
          the password manager first, so the password also exists outside
          this disk, then write the file from it once:

          ```sh
          rbw unlock && sudo -v && (
            set -euo pipefail
            f=/var/lib/ravnix/local-backup-password
            sudo install -d -m 755 /var/lib/ravnix
            trap 'sudo rm -f -- "''${f:?}.new"' EXIT
            rbw get -- "<the item>" | sudo install -m 600 /dev/stdin "$f.new"
            sudo awk 'NF { n++ } END { exit !(NR == 1 && n == 1) }' "$f.new"
            sudo mv -f -- "$f.new" "$f"
          )
          ```

          The password is on disk because the backup runs with the vault
          locked, as with ravnix.backup.nas.secretsFile. Only root can read
          it.
        '';
      };

      exclude = mkOption {
        type = types.listOf (
          types.strMatching "[^![:cntrl:]][^[:cntrl:]]*"
          // {
            description = "restic exclude pattern, not starting with `!`";
          }
        );
        default = [ ];
        example = [
          "~/Git/**/node_modules"
          "*.iso"
        ];
        description = ''
          What is left out of the home, as restic exclude patterns; a
          leading `~` is the home. Left out always: `~/.cache`, every
          directory with a CACHEDIR.TAG, Steam's library
          (`~/.local/share/Steam/steamapps`) and the containers' storage
          (`~/.local/share/containers`).

          A FUSE mount below the home that root may not enter, as rclone
          and sshfs make them without `allow_root` or `allow_other`, makes
          every run fail with files that could not be read. Name its
          directory here.
        '';
      };

      onAc = mkOption {
        type = types.nonEmptyStr;
        default = "*-*-* 0/4:00";
        example = "hourly";
        description = ''
          When the backup runs on AC power, as systemd's OnCalendar. On
          battery it runs at these times only when the newest snapshot is
          more than a day old.
        '';
      };

      maxAgeDays = mkOption {
        type = types.ints.positive;
        default = 2;
        description = ''
          After how many days of use without a new snapshot the user is
          told. A day of use is a day, other than the snapshot's own, on
          which the user was logged in; a laptop that is switched off
          counts none.
        '';
      };
    };
  };
in
{
  options.ravnix.backup.local = mkOption {
    type = types.nullOr local;
    default = null;
    example = {
      partitionLabel = "disk-second-backup";
    };
    description = ''
      The home's backup to a partition of the laptop's second disk: restic,
      as a system unit that needs neither the vault nor the network. It
      keeps the last 12 snapshots, 7 daily, 4 weekly and 12 monthly ones.
      A snapshot with less than half of the files or bytes of the one before
      it, or without files that could not be read, is kept, but its run
      prunes nothing and counts as failed. Files that are deleted while the
      backup runs do not count as unread.
      A failed run is shown on the desktop and posted to the `backups` room
      (ravnix.matrix.rooms). null: none. Set it in the laptop's own module.
    '';
  };

  config.assertions = lib.optional (backup != null) {
    assertion = !lib.hasPrefix "${builtins.storeDir}/" backup.passwordFile;
    message = "ravnix.backup.local.passwordFile is \"${backup.passwordFile}\", in the Nix store, which every user of the host can read. Point it at a file only root can read.";
  };
}
