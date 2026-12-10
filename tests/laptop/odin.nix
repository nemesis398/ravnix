# Odin on the laptop shape, by the editor's languages: a laptop whose
# ravnix.editor.languages contain odin has the user's odin, odinDev of
# lib/odin.nix, which builds a program on vendor:curl that runs with
# LD_LIBRARY_PATH empty; a laptop without odin in the list has no odin at all.
# The systems are evaluated, not booted: the build runs the odin the user's
# home-manager profile holds, in the build sandbox.
{
  self,
  inputs,
  lib,
  pkgs,
  system,
  ...
}:
let
  me = import ../../templates/default/me.nix;
  user = me.ravnix.user.username;
  build =
    languages:
    inputs.nixpkgs.lib.nixosSystem {
      modules = [
        ../../templates/default/me.nix
        self.nixosModules.laptop
        {
          system.stateVersion = "26.05";
          nixpkgs.hostPlatform = system;
          ravnix.editor.languages = lib.mkForce languages;
        }
      ];
    };
  withOdin = build [
    "nix"
    "odin"
  ];
  withoutOdin = build [ "nix" ];

  # What a system puts on the user's PATH: the home-manager profile and the
  # system's packages.
  packagesOf = s: s.config.home-manager.users.${user}.home.packages ++ s.config.environment.systemPackages;
  odinsOf =
    s:
    let
      odinLib = import ../../lib/odin.nix {
        inherit lib;
        inherit (s) pkgs;
      };
      known = map toString [
        odinLib.odin
        odinLib.odinDev
      ];
    in
    lib.filter (p: lib.hasPrefix "odin" (lib.getName p) || lib.elem (toString p) known) (packagesOf s);

  found = odinsOf withOdin;
  odinDev =
    (import ../../lib/odin.nix {
      inherit lib;
      inherit (withOdin) pkgs;
    }).odinDev;

  problems =
    lib.optional (map toString found != [ (toString odinDev) ])
      "with odin in the editor's languages, the user's odin is not exactly odinDev: ${toString (map lib.getName found)}"
    ++ lib.optional (odinsOf withoutOdin != [ ])
      "without odin in the editor's languages, the laptop still has ${toString (map lib.getName (odinsOf withoutOdin))}";

  program = pkgs.writeTextDir "curl-version/main.odin" ''
    package main
    import "core:fmt"
    import "vendor:curl"
    main :: proc() { fmt.println(curl.version()) }
  '';
in
assert lib.assertMsg (problems == [ ]) (lib.concatStringsSep "\n" problems);
pkgs.runCommandWith {
  name = "laptop-odin";
  stdenv = pkgs.stdenvNoCC;
} ''
  export HOME="$TMPDIR"
  cp -r ${program}/curl-version "$TMPDIR/src"
  chmod -R u+w "$TMPDIR/src"
  cd "$TMPDIR/src"
  ${odinDev}/bin/odin build . -out:curl-version
  printed=$(LD_LIBRARY_PATH= ./curl-version)
  case $printed in
    libcurl/*) echo "laptop-odin: $printed" ;;
    *) echo "laptop-odin: the program printed '$printed', not a libcurl version" >&2; exit 1 ;;
  esac
  touch "$out"
''
