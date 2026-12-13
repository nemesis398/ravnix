# The built-in keyboard's layout, when ravnix.laptop.keyboardLayout asks for
# one that is not printed on it. "german", the default, changes nothing here:
# keys.nix stays as it is.
#
# "colemak-dh" runs kanata on the built-in keyboard and on no other, with
# laptop-layout.kbd. kanata grabs the raw keyboard and types US keys on its
# own virtual keyboard, 1:1:laptop-layout, which Sway's config sets up with
# EurKEY for the umlauts. Only one program can hold the keyboard, so
# copilot-key-super is masked then, and the Copilot key is kanata's: it holds
# the Symbols layer and is no second Super any more.
#
# THE WAY BACK. Whenever kanata is not running, the kernel hands the raw
# keyboard back, and Sway's block for it types German, as printed:
#   - Left Ctrl, Space and Esc (the key printed Esc, not Caps Lock), held
#     together, quit kanata. The keys are kanata's and cannot be changed. It
#     ends itself with SIGTERM, which systemd counts as a clean end, so
#     Restart=on-failure leaves it stopped: the keyboard stays German until
#     the next start of the service, which is the next boot, a switch to a
#     new system, or `systemctl start laptop-layout`. Do not set
#     Restart=always, it would take this way out away.
#   - A crash or a kill restarts it after 2 s, at most 15 starts in 300 s, and
#     then it stays off as well. systemd then refuses a start by hand too, until
#     the 300 s are over or after `systemctl reset-failed laptop-layout`.
#   - A kanata whose reader hangs while it holds the keyboard does not crash:
#     every key is dead, the quit chord too, which the reader looks for. The
#     only ways out are another keyboard, or the power button and the generation
#     before in the boot menu.
#
# A start that finds no keyboard ends with an error, so the restart tries again:
# at boot before the keyboard is there, or when its node cannot be read yet. 15
# starts are about half a minute; a keyboard that takes longer stays German
# until the next start of the service, with a reset-failed before it.
#
# One that goes away while kanata runs is taken again when it comes back, but
# not always. In three cases kanata 1.12 stays up without the keyboard, which
# then stays German until `systemctl restart laptop-layout`:
#   - Another program holds the keyboard when kanata starts.
#   - The keyboard comes back, and udev needs more than about 200 ms to make its
#     node readable: kanata looks once, after that time.
#   - The keyboard comes back for the second time, and no other input device
#     came in between: kanata misses that return.
# If suspend turns out to make the keyboard go away on the laptop, the fix for
# the last two is a `systemctl try-restart laptop-layout` after resume, which
# leaves a kanata alone that was quit on purpose.
#
# The service starts before the login screen, and the console reads US keys, so
# the password is typed in the layout there too. The passphrase of the disk is
# asked before any service runs, with the keys as they always were. kanata's
# message to systemd that it is ready comes before it takes the keyboard, so
# the unit does not wait for it: Type=exec, and no socket is needed.
#
# The hardening is copilot-key-super's (keys.nix has the reasons), with two
# differences: kanata opens /dev/uinput to read and write, and it runs in a user
# namespace of its own. It has no address family, so it reaches neither the
# D-Bus nor the journal's socket, only its own output.
#
# WHAT THE JOURNAL GETS. kanata reads every password, so nothing about a key may
# be logged, and no time of one. By itself it logs each change of the layer,
# which is every press and release of the Copilot key; laptop-layout.kbd turns
# that off. What is left at its normal level is about devices, its start and the
# quit chord. --debug and --trace log every key, --log-layer-changes the layers,
# and a start without --nodelay the keys let go in its first half second: never
# for this unit.
#
# The build runs kanata's own check on the layout, so a broken one never
# reaches a laptop. tests/hardware/laptop-layout-vm.nix types every key in a
# VM under exactly this unit; tests/hardware/laptop-layout.nix checks huginn.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  layout = pkgs.runCommand "laptop-layout.kbd" { } ''
    ${lib.getExe pkgs.kanata} --check --no-wait --cfg ${./laptop-layout.kbd}
    cp ${./laptop-layout.kbd} $out
  '';
in
{
  config = lib.mkIf (config.ravnix.laptop.keyboardLayout == "colemak-dh") {
    hardware.uinput.enable = true;

    systemd.services.copilot-key-super.enable = false;

    systemd.services.laptop-layout = {
      description = "Colemak-DH on the built-in keyboard (kanata)";
      wantedBy = [ "multi-user.target" ];
      before = [ "greetd.service" ];
      startLimitBurst = 15;
      startLimitIntervalSec = 300;
      serviceConfig = {
        Type = "exec";
        # --nodelay: no 2 s pause at the start. The pause is for a start by
        # hand, whose Enter is still down. It is not needed for that either:
        # kanata itself waits until all keys are up before it grabs the
        # keyboard, for 5 s at most.
        ExecStart = "${lib.getExe pkgs.kanata} --nodelay --no-wait --cfg ${layout}";
        Restart = "on-failure";
        RestartSec = 2;
        # F7 and F10 are told from typed keys by a few milliseconds
        # (laptop-layout.kbd), so kanata goes before a build that fills the CPU.
        Nice = -10;

        DynamicUser = true;
        SupplementaryGroups = [
          "input"
          "uinput"
        ];
        DevicePolicy = "closed";
        DeviceAllow = [
          "char-input r"
          "/dev/uinput rw"
        ];
        CapabilityBoundingSet = [ "" ];
        AmbientCapabilities = [ "" ];
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateNetwork = true;
        PrivateIPC = true;
        PrivateUsers = true;
        IPAddressDeny = "any";
        RestrictAddressFamilies = [ "none" ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        ProtectClock = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectControlGroups = true;
        ProtectProc = "invisible";
        ProcSubset = "pid";
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged @resources"
        ];
        # No core dump with the last keys in it: kanata aborts when it panics.
        LimitCORE = 0;
        UMask = "0077";
      };
    };
  };
}
