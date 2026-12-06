# ravnix.nextcloud.homeDirs: the home folders as links into the Nextcloud
# copy. The helper the activation runs, ravnix-home-dirs, is driven through
# its scenarios in helpers/home-dirs.test.bash; the module is read from the
# evaluated home-manager configuration: the pairs it hands the helper, the
# user-dirs.dirs it writes, and that nothing of it is there when the option
# is empty or there is no Nextcloud at all.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  hm = import ./helpers/hm.nix {
    inherit
      self
      inputs
      pkgs
      lib
      ;
  };
  home-dirs = pkgs.callPackage ../../modules/common/home-dirs-link.nix { };

  with' = cfg: (hm [ cfg ]).config;
  failed = c: map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);

  # The template's me.nix links documents and pictures already; each case
  # here sets the whole of homeDirs itself.
  linked = with' {
    ravnix.nextcloud.localRoot = lib.mkForce "/srv/My Cloud";
    ravnix.nextcloud.homeDirs = lib.mkForce {
      documents = "Documents";
      download = "Downloads";
      pictures = "Photos";
    };
  };
  noPictures = with' {
    ravnix.nextcloud.homeDirs = lib.mkForce { documents = "Documents"; };
  };
  empty = with' { ravnix.nextcloud.homeDirs = lib.mkForce { }; };

  # The warnings about folders the server does not sync. hm.nix silences
  # every warning, so this evaluates without it.
  homeDirWarnings =
    shape: folders:
    lib.filter (lib.hasPrefix "ravnix.nextcloud.homeDirs")
      (inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [
          self.homeModules.options
          self.homeModules.theme
          self.homeModules.common
          ../../templates/default/me.nix
          {
            home.stateVersion = "26.05";
            ravnix.shape = shape;
            ravnix.nextcloud.folders = lib.mkForce folders;
            ravnix.nextcloud.homeDirs = lib.mkForce {
              documents = "Documents";
              pictures = "Photos";
              music = "Media/Music";
            };
          }
        ];
      }).config.warnings;
  # Documents is synced whole by /Documents, Media/Music by /Media; Photos by
  # nothing.
  serverWarnings = homeDirWarnings "server" [
    "/Documents"
    "/Media"
  ];
  # Only a part of Documents, the vault, is synced: that warns as well.
  partWarnings = homeDirWarnings "server" [
    "/Documents/Vault"
    "/Photos"
    "/Media/Music"
  ];
  laptopWarnings = homeDirWarnings "laptop" [ "/Notes" ];
  wholeWarnings = homeDirWarnings "server" [ "/" ];
  noNextcloud = with' { ravnix.nextcloud = lib.mkForce null; };

  home = linked.home.homeDirectory;
  activation = linked.home.activation.ravnixHomeDirs.data or "";
  userDirs = linked.xdg.configFile."user-dirs.dirs".text or "";

  # A target the type refuses fails the evaluation of the value itself.
  refused =
    t:
    !(builtins.tryEval
      (with' { ravnix.nextcloud.homeDirs = lib.mkForce { documents = t; }; })
      .ravnix.nextcloud.homeDirs.documents
    ).success;

  problems =
    lib.optional (!lib.hasInfix "ravnix-home-dirs" activation) "the activation does not run ravnix-home-dirs: ${activation}"
    ++ lib.optional (
      !lib.hasInfix (lib.escapeShellArgs [ "${home}/Pictures" "/srv/My Cloud/Photos" ]) activation
    ) "the activation does not link ~/Pictures to the Photos folder: ${activation}"
    ++ lib.optional (
      !lib.hasInfix (lib.escapeShellArgs [ "${home}/Downloads" "/srv/My Cloud/Downloads" ]) activation
    ) "the activation does not link ~/Downloads: ${activation}"
    ++ lib.optional (lib.hasInfix "${home}/Music" activation) "the activation links ~/Music, which was not asked for: ${activation}"
    ++ lib.optional (
      !lib.hasInfix ''XDG_PICTURES_DIR="${home}/Pictures"'' userDirs
    ) "user-dirs.dirs does not name ~/Pictures: ${userDirs}"
    ++ lib.optional (
      !lib.hasInfix ''XDG_DOWNLOAD_DIR="${home}/Downloads"'' userDirs
    ) "user-dirs.dirs does not name ~/Downloads: ${userDirs}"
    ++ lib.optional (
      !lib.hasInfix ''XDG_SCREENSHOTS_DIR="${home}/Pictures/Screenshots"'' userDirs
    ) "user-dirs.dirs does not send screenshots to ~/Pictures/Screenshots: ${userDirs}"
    ++ lib.optional (
      !lib.hasInfix (lib.escapeShellArg "/srv/My Cloud/Photos/Screenshots") activation
    ) "the activation does not make the screenshots folder: ${activation}"
    ++ lib.optional (
      lib.hasInfix "SCREENSHOTS" (noPictures.xdg.configFile."user-dirs.dirs".text or "")
    ) "screenshots get a folder although pictures is not linked"
    ++ lib.optional (
      !(linked.xdg.configFile."user-dirs.dirs".force or false)
    ) "user-dirs.dirs does not replace the file xdg-user-dirs-update wrote"
    ++ lib.optional (empty.home.activation ? ravnixHomeDirs) "the activation is there with no homeDirs"
    ++ lib.optional empty.xdg.userDirs.enable "user-dirs.dirs is written with no homeDirs"
    ++ lib.optional (noNextcloud.home.activation ? ravnixHomeDirs) "the activation is there without a Nextcloud"
    ++ lib.optional (failed linked != [ ]) "assertions fail: ${toString (failed linked)}"
    ++ lib.optional (
      lib.length serverWarnings != 1 || !lib.hasInfix ''"/Photos"'' (lib.head serverWarnings)
    ) "the server does not warn about Photos alone: ${builtins.toJSON serverWarnings}"
    ++ lib.optional (
      lib.length partWarnings != 1 || !lib.hasInfix ''"/Documents"'' (lib.head partWarnings)
    ) "the server does not warn about a Documents synced only in part: ${builtins.toJSON partWarnings}"
    ++ lib.optional (laptopWarnings != [ ]) "the laptop warns: ${builtins.toJSON laptopWarnings}"
    ++ lib.optional (wholeWarnings != [ ]) "the server warns although / is synced: ${builtins.toJSON wholeWarnings}"
    ++ lib.optional (refused "Media/My Music") "a target with a subfolder and a space is refused"
    ++ lib.concatMap (
      t: lib.optional (!refused t) "the target ${builtins.toJSON t} is taken"
    ) [
      ""
      "/Documents"
      "Documents/"
      "../Documents"
      "Documents/../x"
      "./Documents"
      "a\nb"
    ];
in
pkgs.runCommand "common-home-dirs"
  {
    nativeBuildInputs = [ home-dirs ];
    problems = lib.concatStringsSep "\n" problems;
  }
  ''
    if [ -n "$problems" ]; then
      printf '%s\n' "$problems" >&2
      exit 1
    fi
    export HOME="$TMPDIR"
    bash ${self}/tests/common/helpers/home-dirs.test.bash
    touch $out
  ''
