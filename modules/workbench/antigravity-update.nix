# Antigravity, always current: the update timer on both hosts. The steps are
# claude-roll's with --product antigravity (tools/claude-roll/antigravity.odin,
# README.md "The update"); this module wires them into units shaped like
# ./claude-update.nix, and off by default (Ravnix's antigravityUpdate.enable).
#
# The live pins are one file in the private flake named by
# ravnix.antigravity.pins. The private flake, its HTTPS remote, branch, host
# and override inputs are the ones ./claude-update.nix already takes, so a
# host that updates Claude Code can also update Antigravity without naming
# them twice.
#
# At each time in ravnix.antigravityUpdate.times (06:30 and 18:30 by default,
# half an hour after Claude Code's timer, Persistent), root's
# ravnix-antigravity-update.service runs `claude-roll update --product
# antigravity`. Root's updates share one lock (/run/ravnix-update.lock): a
# run that finds another ravnix update holding it waits up to 30 minutes for
# it to finish (after a boot both Persistent timers fire together), then
# exits 75; the laptop's retry timer runs it again hourly.
#
#   server  asks Google's CLI manifest and App manifest (fetched by root
#           itself) and stops when the running pins are current. Otherwise
#           the user's ravnix-antigravity-update-prepare.service fetches the
#           private flake over HTTPS and writes the newer pins into its pin
#           file; root takes from that candidate only the pin file, checks
#           that the candidate changed no other file and that each changed
#           pin is the one Google's manifest names, puts only the pin file
#           into a copy of the deployed flake, builds and switches. The
#           user's ravnix-antigravity-update-finish.service commits the pin
#           file alone, signed, onto the branch it fetched, pushes it, and
#           tells the user.
#   laptop  the user's prepare fetches the private flake with the read token;
#           if the server pushed new pins, root checks the pushed commit
#           changed only the pin file, checks the changed pins against the
#           manifests it fetched itself, puts only the pin file into a copy of
#           the deployed flake, builds and switches. It pushes nothing. A
#           refused pin is told once; a failed build or switch is told once
#           and retried hourly; while the user's side cannot run (the vault is
#           locked, or no user manager runs) the run ends with 75 quietly and
#           ravnix-antigravity-update-retry.timer starts it again every hour.
{ self }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.ravnix.antigravityUpdate;
  claude = config.ravnix.claudeUpdate;
  user = config.ravnix.user.username;
  account = config.users.users.${user};
  home = config.home-manager.users.${user};
  server = config.ravnix.shape == "server";
  mode = if server then "bump" else "follow";
  tool = "${pkgs.ravnix.claude-roll}/bin/claude-roll";
  profile = "/etc/profiles/per-user/${user}/bin";
  userState = "${home.xdg.stateHome}/ravnix/antigravity-update";
  rootState = "/var/lib/ravnix-antigravity-update";
  tokenUrls = map (t: t.url) config.ravnix.secrets.gitTokens;
  # The pin file's path inside the private flake (--pins), relative to its
  # root. ravnix.antigravity.pins must be set and lie inside
  # ravnix.claudeUpdate.flake; the assertions below refuse anything else.
  pinsPath = config.ravnix.antigravity.pins;
  flakeRoot = toString claude.flake;
  pinFile =
    if pinsPath == null || claude.flake == null then
      ""
    else
      lib.removePrefix (flakeRoot + "/") (toString pinsPath);
  pinsInsideFlake =
    pinsPath != null
    && claude.flake != null
    && lib.hasPrefix (flakeRoot + "/") (toString pinsPath)
    && lib.all (p: p != "" && p != "." && p != "..") (lib.splitString "/" pinFile);
  userPath = lib.makeBinPath [
    pkgs.git
    pkgs.openssh
    config.nix.package
    pkgs.coreutils
    config.systemd.package
    home.programs.rbw.package
  ];
  userEnv = [
    "PATH=${userPath}:${profile}:/run/current-system/sw/bin"
  ];
  common = [
    "--product"
    "antigravity"
    "--mode"
    mode
    "--remote"
    claude.remote
    "--branch"
    claude.branch
    "--state"
    userState
    "--ravnix-notify"
    cfg.notify
  ];
in
{
  _file = ./antigravity-update.nix;
  key = "ravnix/modules/workbench/antigravity-update.nix";

  options.ravnix.antigravityUpdate = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        The twice-daily Antigravity update (CLI and, on the laptop, the App),
        off unless the private flake turns it on. It uses
        ravnix.claudeUpdate's private flake, remote, branch, host and
        override inputs, and ravnix.antigravity.pins for the pin file.
      '';
    };

    times = mkOption {
      type = types.listOf types.str;
      default = [
        "06:30"
        "18:30"
      ];
      description = ''
        When the timer runs (systemd calendar events). It is Persistent: a
        run missed while the host was off or asleep happens when it is back.
      '';
    };

    cliManifest = mkOption {
      type = types.strMatching "https://[^[:space:]]+";
      default = "https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_amd64.json";
      internal = true;
      description = "Google's CLI release manifest, fetched by root itself and by the user's prepare.";
    };

    appManifest = mkOption {
      type = types.strMatching "https://[^[:space:]]+";
      default = "https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/manifest/latest-x64-linux.yml";
      internal = true;
      description = "Google's App electron-updater manifest (its AppImage entry is the App pin), fetched by root itself and by the user's prepare.";
    };

    notify = mkOption {
      type = types.str;
      default = "${pkgs.ravnix.ravnix-notify}/bin/ravnix-notify";
      defaultText = lib.literalExpression ''"''${pkgs.ravnix.ravnix-notify}/bin/ravnix-notify"'';
      internal = true;
      description = "The ravnix-notify the update's user steps tell the user with (a test puts a stand-in here).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = claude.flake != null;
        message = "ravnix.antigravityUpdate needs ravnix.claudeUpdate.flake (the private flake's own source, which holds the Antigravity pin file).";
      }
      {
        assertion = pinsPath != null;
        message = "ravnix.antigravityUpdate needs ravnix.antigravity.pins, the pin file inside the private flake that ravnix.claudeUpdate.flake names, so the update can take its path relative to the flake root.";
      }
      {
        assertion = pinsPath == null || claude.flake == null || pinsInsideFlake;
        message = "ravnix.antigravity.pins must lie inside the private flake that ravnix.claudeUpdate.flake names, so the update can derive its path relative to the flake root.";
      }
      {
        assertion = claude.remote != null;
        message = "ravnix.antigravityUpdate needs ravnix.claudeUpdate.remote, the private flake's HTTPS remote.";
      }
      {
        assertion = claude.remote == null || lib.elem claude.remote tokenUrls;
        message = "ravnix.antigravityUpdate needs ravnix.claudeUpdate.remote ${toString claude.remote} in ravnix.secrets.gitTokens, so the update can neither fetch nor push the private flake; add one (the write token on the server, a read-only one on the laptop).";
      }
      {
        assertion = config.ravnix.shape != null;
        message = "ravnix.antigravityUpdate runs on a host with a shape (ravnix.shape): the server bumps, the laptop follows.";
      }
      {
        assertion = !config.boot.isContainer;
        message = "ravnix.antigravityUpdate is on in a container, which updates by image swap only; turn it off.";
      }
      {
        assertion = config.ravnix.antigravity.enable;
        message = "ravnix.antigravityUpdate needs ravnix.antigravity.enable, so the host installs the Antigravity the update builds and the closure check can pass.";
      }
    ];

    systemd.services.ravnix-antigravity-update = {
      description = "Antigravity update: bump or follow, build, switch";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      # As system.autoUpgrade: the switch this unit runs must not stop it.
      restartIfChanged = false;
      unitConfig.X-StopOnRemoval = false;
      path = [
        config.nix.package
        pkgs.coreutils
        pkgs.curl
        pkgs.git
        pkgs.util-linux
        config.systemd.package
      ];
      environment = config.nix.envVars // {
        HOME = "/root";
      };
      serviceConfig = {
        Type = "oneshot";
        StateDirectory = "ravnix-antigravity-update";
        StateDirectoryMode = "0755";
        ExecStart = lib.escapeShellArgs (
          [
            tool
            "update"
            "--product"
            "antigravity"
            "--mode"
            mode
            "--flake"
            "${claude.flake}"
            "--host"
            claude.host
            "--user"
            user
            "--group"
            account.group
            "--candidate"
            "${userState}/candidate.pins"
            "--pins"
            pinFile
            "--cli-manifest"
            cfg.cliManifest
            "--app-manifest"
            cfg.appManifest
            "--state"
            rootState
          ]
          ++ lib.concatLists (
            lib.mapAttrsToList (n: p: [
              "--override"
              "${n}=${p}"
            ]) claude.overrideInputs
          )
        );
      };
    };

    systemd.timers.ravnix-antigravity-update = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.times;
        Persistent = true;
      };
    };

    # The laptop's follow, again, while it waits: root writes the marker when
    # a run ends with 75 or with a failed build or switch, and removes it
    # when a run gets through.
    systemd.services.ravnix-antigravity-update-retry = lib.mkIf (!server) {
      description = "Antigravity update: try the follow again while it waits";
      unitConfig.ConditionPathExists = "${rootState}/pending";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${config.systemd.package}/bin/systemctl start --no-block ravnix-antigravity-update.service";
      };
    };
    systemd.timers.ravnix-antigravity-update-retry = lib.mkIf (!server) {
      wantedBy = [ "timers.target" ];
      timerConfig.OnCalendar = "hourly";
    };

    home-manager.users.${user} = {
      systemd.user.services = {
        ravnix-antigravity-update-prepare = {
          Unit.Description = "Antigravity update, the user's side: fetch the private flake${lib.optionalString server " and write the newer pins"}";
          Service = {
            Type = "oneshot";
            Environment = userEnv;
            ExecStart = lib.escapeShellArgs (
              [
                tool
                "update-prepare"
                "--host"
                claude.host
                "--pins"
                pinFile
                "--cli-manifest"
                cfg.cliManifest
                "--app-manifest"
                cfg.appManifest
              ]
              ++ common
            );
          };
        };
        ravnix-antigravity-update-finish = {
          Unit.Description = "Antigravity update, the user's side: ${lib.optionalString server "commit and push the pin, and "}tell the user";
          Service = {
            Type = "oneshot";
            Environment = userEnv;
            ExecStart = lib.escapeShellArgs (
              [
                tool
                "update-finish"
                "--pins"
                pinFile
                "--result"
                "${rootState}/result.json"
              ]
              ++ common
            );
          };
        };
      };
    };
  };
}
