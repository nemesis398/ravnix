# ravnix.nextcloud.exclude on the laptop (R25): the desktop client reads
# ~/.config/Nextcloud/sync-exclude.lst, and ravnix writes it. The check
# evaluates the laptop shape with a list of patterns and reads the file the
# home configuration links there:
#
#   - it holds the patterns as they are, relative to the account root (the
#     client anchors a file of that name at the sync folder, which is the
#     whole account in ~/Nextcloud), after a header that says ravnix owns it
#     and the GUI cannot save it;
#   - it also holds the client's own list (lock files, temporary files),
#     because a user list replaces the system list in the client instead of
#     adding to it;
#   - a null ravnix.nextcloud writes no file, and the client keeps its own.
#
# That the client matches such patterns the way the file says is
# workbench-nextcloud-exclude, which runs the real client on the same rules.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  hostModules = import ../flake/helpers/host-modules.nix { inherit lib; };
  host =
    module:
    inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = hostModules ++ [
        self.nixosModules.desktop
        module
      ];
    };
  hmOf = h: lib.head (lib.attrValues h.config.home-manager.users);
  patterns = [
    ".git"
    "Documents/Vault/.obsidian/plugins/remotely-save"
    "*.tmp"
  ];
  withList = host { ravnix.nextcloud.exclude = lib.mkForce patterns; };
  noNextcloud = host { ravnix.nextcloud = lib.mkForce null; };
  file = (hmOf withList).xdg.configFile."Nextcloud/sync-exclude.lst";
in
pkgs.runCommand "desktop-nextcloud-exclude" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  failed=0
  fail() { printf 'FAIL: %s\n' "$*"; failed=1; }
  list=${file.source}
  # The patterns, in order, after the header, as lines of their own.
  want=${lib.escapeShellArg (lib.concatMapStrings (p: p + "\n") patterns)}
  got=$(grep -v '^#' "$list" | grep -v '^$' | head -n ${toString (lib.length patterns)})
  # They follow the header and come before the client's own list.
  [ "$got" = "$(printf %s "$want")" ] || fail "the first patterns are $got, not the configured ones"
  head -n 1 "$list" | grep -q '^#' || fail "the file does not begin with a header"
  grep -qi 'ravnix' <(sed -n '1,/^[^#]/p' "$list") || fail "the header does not say ravnix owns the file"
  grep -qi 'gui' <(sed -n '1,/^[^#]/p' "$list") || fail "the header does not say the GUI cannot save it"
  # The client's own list follows: its lock files, and the Office ones.
  for own in '.~lock.*' '~$*' '*.part'; do
    grep -qxF -- "$own" "$list" || fail "the client's own pattern $own is not in the file"
  done
  ${lib.optionalString (
    (hmOf noNextcloud).xdg.configFile ? "Nextcloud/sync-exclude.lst"
  ) ''fail "with no ravnix.nextcloud the file is still written"''}
  [ "$failed" = 0 ] || exit 1
  touch $out
''
