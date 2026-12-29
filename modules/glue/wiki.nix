# The timer of ravnix-wiki (tools/ravnix-wiki), which writes the generated
# parts of the notes vault: Index.md, a block in each hub note, Topics/ and the
# night's log note. On the server only, where the vault's git history is; the
# laptop gets the files through the file sync. Off until ravnix.wiki.enable
# says so.
#
#   - The command on the PATH is the tool with the vault filled in, so
#     `ravnix-wiki run --dry-run` by hand does what the timer's run does.
#   - The unit sets PATH and nothing else, so the rest is the user manager's:
#     a commit that is signed needs SSH_AUTH_SOCK (./link.nix says the same).
#     vault-commit is the one of the user's profile (./vault.nix), so a commit
#     waits its turn in the link's queue, and one that cannot be signed
#     because the key is locked is tried again there.
#   - The digest of the day (ravnix.wiki.digest) has two units of its own: one
#     makes it at its time, the other tries every hour to send one that waits
#     for the Bitwarden vault or the homeserver, and does not start while none
#     waits. The command has the digest's configuration filled in as well. It
#     names the Bitwarden item of the API's key; the key is in no file.
#   - The search (ravnix.wiki.search) is a third unit, every minute: it has
#     qmd index what changed. A timer and not a path unit, since a path unit
#     watches one folder and not the ones below it. Without a change it
#     leaves no line in the journal, systemd's own included.
#     Its configuration names the embedding server, which the nightly run needs
#     for the topic pages, once .ravnix-wiki.json names a subject.
#   - The night's run ends with a step that commits what nobody committed
#     (ravnix.wiki.leftovers). It asks git in the vault, which is why the vault
#     here must be the repository, and commits through vault-commit too.
#   - A run that fails, skips a file or finds the lock held shows as a failed
#     unit, and the journal says why. An error that the vault's check finds
#     after a refresh is in the journal too, and fails no unit; nor does an
#     embedding server that is down, of which it tells the start and the end.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  os = config;
  cfg = os.ravnix.wiki;
  vault = os.ravnix.link.vault;
  user = os.ravnix.user.username;
  path = "/etc/profiles/per-user/${user}/bin:/run/current-system/sw/bin";

  # tools/ravnix-wiki/model.odin reads this file.
  digestFile = pkgs.writeText "ravnix-wiki-digest.json" (
    builtins.toJSON {
      inherit (cfg.digest.model)
        url
        keyItem
        thinking
        effort
        ;
      model = cfg.digest.model.name;
      inherit (cfg.digest) topic;
      notify =
        if cfg.digest.poster == null then
          lib.getExe pkgs.ravnix.ravnix-notify
        else
          toString cfg.digest.poster;
      rbw = lib.getExe' os.home-manager.users.${user}.programs.rbw.package "rbw";
    }
  );

  # tools/ravnix-wiki/search.odin reads this file.
  searchFile = pkgs.writeText "ravnix-wiki-search.json" (
    builtins.toJSON {
      inherit (cfg.search) embed also records;
      qmd = lib.getExe pkgs.ravnix.qmd;
      check = "vault-check";
      rerank = cfg.search.rerankModel;
      expand = cfg.search.expansionModel;
      raw = if os.ravnix.raw.enable then os.ravnix.raw.dir else null;
      modelUrl = cfg.search.model.url;
      model = cfg.search.model.name;
    }
  );

  # tools/ravnix-wiki/leftovers.odin reads this file.
  leftoversFile = pkgs.writeText "ravnix-wiki-leftovers.json" (
    builtins.toJSON { inherit (cfg.leftovers) hours unlisted; }
  );

  command = pkgs.writeShellApplication {
    name = "ravnix-wiki";
    text = ''
      exec ${lib.getExe pkgs.ravnix.ravnix-wiki} --vault ${lib.escapeShellArg (toString vault)}${lib.optionalString cfg.digest.enable " --digest ${digestFile}"}${lib.optionalString cfg.search.enable " --search ${searchFile}"}${lib.optionalString cfg.leftovers.enable " --leftovers ${leftoversFile}"} "$@"
    '';
  };

  service = description: args: timeout: {
    Unit = {
      Description = description;
      # A switch must not start a run by restarting the unit.
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      Environment = [ "PATH=${path}" ];
      ExecStart = "${lib.getExe command} ${args}";
      TimeoutStartSec = timeout;
    };
  };
  # For the lock, the two requests with their waits, the message, and the
  # commit of the log line when the step fails.
  digestTimeout = "45min";
in
{
  config = lib.mkIf (os.ravnix.shape == "server") (
    lib.mkMerge [
      (lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = vault != null;
            message = "ravnix.wiki.enable needs the vault: set ravnix.link.vault, or leave ravnix.wiki.enable off.";
          }
        ];

        home-manager.users.${user} = {
          home.packages = [ command ];
          # A commit may wait for ten minutes (tools/ravnix-wiki/README.md), and
          # the step leftovers makes one more, or several after a long pause or
          # when one is refused.
          systemd.user.services.ravnix-wiki = service "Write the generated parts of the notes vault" "run" (
            if cfg.leftovers.enable then "45min" else "20min"
          );
          systemd.user.timers.ravnix-wiki = {
            Unit.Description = "Write the generated parts of the notes vault at night";
            Timer = {
              OnCalendar = cfg.times;
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
        };
      })

      (lib.mkIf cfg.leftovers.enable {
        assertions = [
          {
            assertion = cfg.enable;
            message = "ravnix.wiki.leftovers.enable needs ravnix.wiki.enable: set it too, or leave ravnix.wiki.leftovers.enable off.";
          }
        ];
      })

      (lib.mkIf cfg.digest.enable {
        assertions = [
          {
            assertion = cfg.enable;
            message = "ravnix.wiki.digest.enable needs ravnix.wiki.enable: set it too, or leave ravnix.wiki.digest.enable off.";
          }
          {
            assertion = cfg.digest.poster != null || os.ravnix.matrix.rooms.${cfg.digest.topic}.roomId != null;
            message = "ravnix.wiki.digest.enable needs a room: set ravnix.matrix.rooms.${cfg.digest.topic}.roomId, or leave ravnix.wiki.digest.enable off.";
          }
          {
            assertion = cfg.digest.model.keyItem == null || lib.hasPrefix "https://" cfg.digest.model.url;
            message = "ravnix.wiki.digest.model.keyItem names a key, and ravnix.wiki.digest.model.url does not start with https://, so the key would go out in clear text: use an https address, or set keyItem to null for a server that wants no key.";
          }
        ];
      })

      (lib.mkIf cfg.search.enable {
        assertions = [
          {
            assertion = cfg.enable;
            message = "ravnix.wiki.search.enable needs ravnix.wiki.enable: set it too, or leave ravnix.wiki.search.enable off.";
          }
          {
            assertion = cfg.search.embed != null;
            message = "ravnix.wiki.search.enable needs the embedding server: set ravnix.wiki.search.embed, or leave ravnix.wiki.search.enable off.";
          }
          {
            assertion = (cfg.search.model.url == null) == (cfg.search.model.name == null);
            message = "ravnix.wiki.search.model needs its address and its name: set ravnix.wiki.search.model.url and ravnix.wiki.search.model.name, or neither.";
          }
        ];
      })

      (lib.mkIf (cfg.enable && cfg.search.enable) {
        home-manager.users.${user} = {
          home.packages = [ pkgs.ravnix.qmd ];
          systemd.user = {
            # The first run embeds every note, which takes minutes.
            services.ravnix-wiki-refresh =
              lib.recursiveUpdate (service "Refresh the search index of the notes vault" "refresh" "45min")
                {
                  Service = {
                    SyslogLevel = "notice";
                    LogLevelMax = "notice";
                  };
                };
            timers.ravnix-wiki-refresh = {
              Unit.Description = "Refresh the search index of the notes vault every minute";
              Timer = {
                OnCalendar = "minutely";
                AccuracySec = "5s";
              };
              Install.WantedBy = [ "timers.target" ];
            };
          };
        };
      })

      (lib.mkIf (cfg.enable && cfg.digest.enable) {
        home-manager.users.${user}.systemd.user = {
          services = {
            ravnix-wiki-digest = service "Post the digest of the notes vault" "run digest" digestTimeout;
            ravnix-wiki-digest-waiting = lib.recursiveUpdate (service
              "Post the digest of the notes vault that waits"
              "run digest-waiting"
              digestTimeout
            ) { Unit.ConditionPathExists = "%S/ravnix-wiki/digest-waiting"; };
          };
          timers = {
            ravnix-wiki-digest = {
              Unit.Description = "Post the digest of the notes vault once a day";
              Timer = {
                OnCalendar = cfg.digest.time;
                Persistent = true;
              };
              Install.WantedBy = [ "timers.target" ];
            };
            ravnix-wiki-digest-waiting = {
              Unit.Description = "Look every hour for a digest that waits";
              # Not on the hour, where the digest and the night's run begin.
              Timer.OnCalendar = "*:15";
              Install.WantedBy = [ "timers.target" ];
            };
          };
        };
      })
    ]
  );
}
