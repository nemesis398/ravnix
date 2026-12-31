# An option that ravnix no longer has (modules/options/removed.nix) and a
# private flake still sets fails the build with one message, which names the
# option, the file that sets it and what to do. A configuration that sets none
# evaluates as before, every value of it.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  eval = import ./helpers/eval.nix { inherit lib self; };
  template = ../../templates/default/me.nix;

  # The settings as the template had them, and what the message says.
  removed = {
    "ravnix.apps.webapps" = {
      setting.ravnix.apps.webapps.mealie.url = "https://recipes.example.org/";
      says = "browser";
    };
    "ravnix.desktop.ask" = {
      setting.ravnix.desktop.ask = {
        url = "https://chat.example.org";
        model = "quick";
        rbwItem = "Open WebUI - API key";
      };
      says = "radial menu";
    };
    "ravnix.matrix.userId" = {
      setting.ravnix.matrix.userId = "@alice:example.org";
      says = "iamb";
    };
    "ravnix.nixBuilder" = {
      setting.ravnix.nixBuilder = {
        sshUser = "nix-builder";
        maxJobs = 4;
      };
      says = "nix-builder from ravnix.services";
    };
    "ravnix.nixCache" = {
      setting.ravnix.nixCache.publicKey = "cache.example.org-1:none";
      says = "nix-cache from ravnix.services";
    };
    "ravnix.scripts.agentDoctor.normsFile" = {
      setting.ravnix.scripts.agentDoctor.normsFile = null;
      says = "agent-doctor";
    };
  };

  plain = eval [ template ];
  failures =
    lib.optional (
      plain.failed != [ ] || !plain.values.success
    ) "the template alone fails: ${toString plain.failed}"
    ++ lib.concatLists (
      lib.mapAttrsToList (
        name: case:
        let
          inherit
            (eval [
              template
              {
                _file = "/old/me.nix";
                config = case.setting;
              }
            ])
            failed
            ;
        in
        lib.optional (
          !(
            lib.length failed == 1
            && lib.all (part: lib.hasInfix part (lib.head failed)) [
              "`${name}'"
              "/old/me.nix"
              case.says
            ]
          )
        ) "${name}: ${toString failed}"
      ) removed
    );
in
assert lib.assertMsg (failures == [ ]) "options-removed: ${lib.concatStringsSep "; " failures}";
pkgs.runCommand "options-removed" { } ''touch "$out"''
