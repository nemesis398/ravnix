# The timers of ravnix-raw (tools/ravnix-raw), which keeps the conversations
# with the agents in ravnix.raw.dir on the server.
#
#   - The server keeps its own every night. The command on its PATH has the
#     directory filled in, so `ravnix-raw capture` by hand does what the
#     timer's run does. The search in the files is ./wiki.nix's.
#   - The laptop keeps its own in ~/.local/state/ravnix-raw, masked, and hands
#     them to the server every hour (./raw/send.bash), over the ssh connection
#     it has anyway (ravnix.serverAccess): it needs no key or port of its own,
#     and the server never reaches into the laptop.
#
# A session that cannot be kept shows as a failed unit, and the journal says
# which; it quotes nothing of the conversation.
{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  os = config;
  cfg = os.ravnix.raw;
  server = os.ravnix.shape == "server";
  # Where the Nextcloud copy lives, as in ../workbench/nextcloud-sync.nix, and
  # with ravnix.nextcloud null where it would.
  localRoot = os.ravnix.nextcloud.localRoot or null;
  nextcloud =
    if localRoot != null then
      localRoot
    else
      "${os.users.users.${os.ravnix.user.username}.home}/Nextcloud";
  command = pkgs.writeShellApplication {
    name = "ravnix-raw";
    text = ''
      if [ "''${1-}" = capture ]; then
        shift
        set -- capture --out ${lib.escapeShellArg (toString cfg.dir)} "$@"
      fi
      exec ${lib.getExe pkgs.ravnix.ravnix-raw} "$@"
    '';
  };
  send = pkgs.writeShellApplication {
    name = "ravnix-raw-send";
    runtimeInputs = [
      pkgs.openssh
      pkgs.ravnix.ravnix-raw
      pkgs.rsync
    ];
    text = builtins.readFile ./raw/send.bash;
  };
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.dir != null;
        message = "ravnix.raw.enable needs a place for the conversations: set ravnix.raw.dir, or leave ravnix.raw.enable off.";
      }
      {
        assertion =
          cfg.dir == null
          || !lib.any (synced: synced != null && lib.hasPrefix "${toString synced}/" "${cfg.dir}/") [
            os.ravnix.link.vault
            nextcloud
          ];
        message = "ravnix.raw.dir is in the notes vault or in the Nextcloud copy (ravnix.nextcloud.localRoot), which are synced to every device: name a directory outside of them.";
      }
      {
        assertion = server || os.ravnix.serverAccess.identityFile != null;
        message = "ravnix.raw.enable on a laptop needs a key of its own for the server, since its timer has nobody to unlock one: set ravnix.serverAccess.identityFile, or leave ravnix.raw.enable off there.";
      }
    ];
    home-manager.users.${os.ravnix.user.username} = {
      home.packages = [ (if server then command else send) ];
      systemd.user = {
        services.ravnix-raw = {
          Unit = {
            Description = "Keep the conversations with the agents";
            # A switch must not start a run by restarting the unit.
            X-SwitchMethod = "keep-old";
          };
          Service = {
            Type = "oneshot";
            ExecStart =
              if server then
                "${lib.getExe command} capture"
              else
                "${lib.getExe send} %S/ravnix-raw ${utils.escapeSystemdExecArg (toString cfg.dir)}";
            TimeoutStartSec = "30min";
            UMask = "0077";
          };
        };
        timers.ravnix-raw = {
          Unit.Description = "Keep the conversations with the agents";
          Timer = {
            # The laptop is often shut or away, so it tries every hour.
            OnCalendar = if server then cfg.time else "*:50";
            Persistent = true;
          };
          Install.WantedBy = [ "timers.target" ];
        };
      };
    };
  };
}
