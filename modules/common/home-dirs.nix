# The home folders in the Nextcloud copy (ravnix.nextcloud.homeDirs): each
# folder named there, ~/Documents, ~/Downloads, ~/Pictures and the rest, is a
# link into the copy under ravnix.nextcloud.localRoot, so what lands in it
# syncs, on the laptop through the desktop client and on the server through
# nextcloudcmd. The server syncs only ravnix.nextcloud.folders, so a folder
# linked there must be one of them, or what lands in it stays local; the
# build warns about one that is not.
#
# The links are made at each activation by ravnix-home-dirs
# (./home-dirs-link.nix), which links a folder only while it is missing or
# empty and warns about anything else; it never moves a file. user-dirs.dirs
# names the linked folders by their place in the home, and, when pictures is
# linked, sends screenshots (grimshot reads XDG_SCREENSHOTS_DIR first) to
# Screenshots inside it, which the activation makes. The file replaces the
# one xdg-user-dirs-update writes at the first login, and home-manager's
# user-dirs.conf keeps that tool from writing it again.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  nc = config.ravnix.nextcloud;
  home = config.home.homeDirectory;
  root = if nc.localRoot != null then nc.localRoot else "${home}/Nextcloud";

  # The XDG name of each folder and its place in the home, as
  # xdg-user-dirs-update names them in English.
  places = {
    desktop = "Desktop";
    documents = "Documents";
    download = "Downloads";
    music = "Music";
    pictures = "Pictures";
    projects = "Projects";
    publicShare = "Public";
    templates = "Templates";
    videos = "Videos";
  };

  dirs = if nc == null then { } else lib.filterAttrs (_: t: t != null) nc.homeDirs;
  pairs = lib.concatLists (
    lib.mapAttrsToList (name: target: [
      "${home}/${places.${name}}"
      "${root}/${target}"
    ]) dirs
  );
  helper = pkgs.callPackage ./home-dirs-link.nix { };

  # On the server only the folders of ravnix.nextcloud.folders sync: a target
  # outside all of them, or with only a part of it synced, stays local.
  synced = t: lib.any (f: f == "/" || f == "/${t}" || lib.hasPrefix "${f}/" "/${t}") nc.folders;
  unsynced = lib.filterAttrs (_: t: !synced t) dirs;
in
{
  config = lib.mkIf (dirs != { }) {
    xdg.userDirs = {
      enable = true;
      extraConfig = lib.optionalAttrs (dirs ? pictures) {
        SCREENSHOTS = "${home}/Pictures/Screenshots";
      };
    };
    xdg.configFile."user-dirs.dirs".force = true;
    xdg.configFile."user-dirs.conf".force = true;

    warnings = lib.optionals (config.ravnix.shape == "server") (
      lib.mapAttrsToList (
        name: t:
        "ravnix.nextcloud.homeDirs.${name} is \"${t}\", which ravnix.nextcloud.folders does not sync as a whole on this server; add \"/${t}\" there, or what lands in ~/${places.${name}} stays local."
      ) unsynced
    );

    home.activation.ravnixHomeDirs = lib.hm.dag.entryAfter [ "writeBoundary" ] (
      ''
        run ${lib.getExe helper} ${lib.escapeShellArgs pairs}
      ''
      + lib.optionalString (dirs ? pictures) ''
        run mkdir -p ${lib.escapeShellArg "${root}/${dirs.pictures}/Screenshots"} || true
      ''
    );
  };
}
