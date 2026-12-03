# The gate for dropping the rbw-ng fork: it fails once nixpkgs' own rbw is
# rbw-ng at our version or later, which is the moment packages/rbw-ng and the
# default in modules/common/rbw.nix stop being needed. The four cases show the
# decision itself: today's nixpkgs rbw, a rbw-ng stand-in at our version and
# one release behind, and upstream rbw at a higher version number.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  ours = (pkgs.extend self.overlays.default).ravnix.rbw-ng;
  upstream = import ../../packages/rbw-ng/upstream.nix { inherit lib; };
  drop = nixpkgsRbw: upstream { inherit nixpkgsRbw ours; };

  ng = version: {
    inherit version;
    meta.homepage = "https://github.com/TimotheFCN/rbw-ng";
    src.url = "";
  };

  failures = lib.filter (m: m != null) [
    (if drop pkgs.rbw then "the current nixpkgs rbw ${pkgs.rbw.version} counts as rbw-ng" else null)
    (if drop (ng ours.version) then null else "rbw-ng ${ours.version} in nixpkgs does not count")
    (if drop (ng "1.19.0") then "rbw-ng 1.19.0 in nixpkgs counts, older than ours" else null)
    (
      if
        drop {
          version = "9.0.0";
          meta.homepage = "https://git.tozt.net/rbw";
          src.url = "";
        }
      then
        "upstream rbw 9.0.0 counts as rbw-ng"
      else
        null
    )
  ];
in
if failures != [ ] then
  throw (lib.concatStringsSep "\n" failures)
else if drop pkgs.rbw then
  throw "nixpkgs' rbw is rbw-ng ${pkgs.rbw.version}: drop packages/rbw-ng and the default in modules/common/rbw.nix"
else
  pkgs.runCommand "common-rbw-ng-upstream" { } "touch $out"
