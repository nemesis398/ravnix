# What the backup to the NAS (./backup-script.nix, ./backup-system.nix) and
# the local one (./backup-local.nix) have in common besides the exclude
# patterns (./backup-excludes.nix). Not a module.
{ lib, pkgs }:
{
  # ravnix-backup-check FILE: refuses, with one line, a file that is not
  # root's or not mode 600. Run as root before the backup. what names the
  # file in the message, and option the one that says how to write it.
  fileCheck =
    { what, option }:
    pkgs.writeShellApplication {
      name = "ravnix-backup-check";
      runtimeInputs = [ pkgs.coreutils ];
      text = ''
        file=$1
        if ! found=$(stat -c '%u %a' -- "$file" 2>/dev/null); then
          echo "${what} $file cannot be read by stat" >&2
          exit 1
        fi
        if [ "$found" != "0 600" ]; then
          echo "${what} $file is owner and mode $found, not root's with mode 600: install it again, as ${option} says" >&2
          exit 1
        fi
      '';
    };

  # The `restic backup` command, as shell text. It starts with `restic `:
  # idle-suspend looks for the process by that (tools/energy). patterns are
  # ./backup-excludes.nix's. With json, restic reports errors as one JSON
  # object a line on stderr, and no progress.
  resticBackup =
    {
      home,
      host,
      paths,
      patterns,
      json ? false,
    }:
    let
      expand =
        p:
        if p == "~" then
          home
        else if lib.hasPrefix "~/" p then
          home + lib.removePrefix "~" p
        else
          p;
    in
    lib.concatStringsSep " \\\n    " [
      "restic backup ${lib.optionalString json "--json --quiet "}--host ${lib.escapeShellArg host} --exclude-caches"
      (lib.escapeShellArgs (map (p: "--exclude=${p}") patterns))
      "-- ${lib.escapeShellArgs (map expand paths)}"
    ];
}
