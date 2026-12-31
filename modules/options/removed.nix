# The options that ravnix no longer has. One that is still set fails the build
# with a message that says what to do, instead of "does not exist".
#
# lib.mkRemovedOptionModule does the same with an option that has no default
# and throws when it is read. ravnix reads all of config.ravnix: ./default.nix
# would call such an option a missing value, and ./placeholders.nix and the
# template's flake would throw on every host. So these are null instead, and
# internal, which keeps them out of what lists the options.
{ lib, options, ... }:
let
  removed = {
    "apps.webapps" =
      "The web apps of your own services are gone: remove the setting and open their addresses in the browser.";
    "desktop.ask" =
      "The quick AI popup is gone: remove the setting, and the sector of your radial menu that runs sway-ask if there is one.";
    "matrix.userId" =
      "iamb is gone, and nothing else used your own account: remove the setting. The bots and their rooms stay.";
    "nixBuilder" =
      "The remote Nix builder is gone: remove the setting, and nix-builder from ravnix.services.";
    "nixCache" = "The Nix cache is gone: remove the setting, and nix-cache from ravnix.services.";
    "scripts.agentDoctor.normsFile" = "agent-doctor is gone: remove the setting.";
  };
  pathOf = lib.splitString ".";
in
{
  options.ravnix = lib.foldl' lib.recursiveUpdate { } (
    lib.mapAttrsToList (
      name: _:
      lib.setAttrByPath (pathOf name) (
        lib.mkOption {
          type = lib.types.raw;
          default = null;
          apply = _: null;
          internal = true;
          description = "Removed.";
        }
      )
    ) removed
  );

  config.assertions = lib.mapAttrsToList (
    name: instead:
    let
      opt = lib.getAttrFromPath (pathOf name) options.ravnix;
    in
    {
      # A default has the priority of mkOptionDefault.
      assertion = opt.highestPrio >= (lib.mkOptionDefault null).priority;
      message = "The option `ravnix.${name}' is set in ${lib.showFiles opt.files} but no longer exists. ${instead}";
    }
  ) removed;
}
