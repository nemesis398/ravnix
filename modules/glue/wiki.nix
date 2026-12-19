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
#   - A run that fails, skips a file or finds the lock held shows as a failed
#     unit, and the journal says why.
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

  command = pkgs.writeShellApplication {
    name = "ravnix-wiki";
    text = ''
      exec ${lib.getExe pkgs.ravnix.ravnix-wiki} --vault ${lib.escapeShellArg (toString vault)} "$@"
    '';
  };
in
{
  config = lib.mkIf (cfg.enable && os.ravnix.shape == "server") {
    assertions = [
      {
        assertion = vault != null;
        message = "ravnix.wiki.enable needs the vault: set ravnix.link.vault, or leave ravnix.wiki.enable off.";
      }
    ];

    home-manager.users.${user} = {
      home.packages = [ command ];
      systemd.user.services.ravnix-wiki = {
        Unit = {
          Description = "Write the generated parts of the notes vault";
          # A switch must not start a run by restarting the unit.
          X-SwitchMethod = "keep-old";
        };
        Service = {
          Type = "oneshot";
          Environment = [ "PATH=${path}" ];
          ExecStart = "${lib.getExe command} run";
          # The commit may wait for ten minutes (tools/ravnix-wiki/README.md).
          TimeoutStartSec = "20min";
        };
      };
      systemd.user.timers.ravnix-wiki = {
        Unit.Description = "Write the generated parts of the notes vault at night";
        Timer = {
          OnCalendar = cfg.times;
          Persistent = true;
        };
        Install.WantedBy = [ "timers.target" ];
      };
    };
  };
}
