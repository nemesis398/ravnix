# The built-in keyboard's layout in huginn's configuration, evaluated as the
# private flake builds huginn, with the template's values. By default there is
# no laptop-layout service and copilot-key-super runs. With
# ravnix.laptop.keyboardLayout = "colemak-dh" nixpkgs' kanata, with one patch,
# runs on the built-in keyboard alone, hardened, before the login screen, with
# a restart limit and no key or layer in its log, copilot-key-super is masked,
# and Sway's config has a block for kanata's output device: EurKEY, and the
# repeat and Num Lock of the raw keyboard, whose German block stays as the
# fallback.
# tests/hardware/laptop-layout-vm.nix runs it.
{
  self,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  huginnOf =
    modules:
    (inputs.nixpkgs.lib.nixosSystem {
      modules = [
        ../../templates/default/me.nix
        { system.stateVersion = "26.05"; }
        self.nixosModules.laptop
        self.nixosModules.hardware-ideapad-pro-5-16ahp9
      ]
      ++ modules;
    }).config;
  german = huginnOf [ ];
  colemak = huginnOf [ { ravnix.laptop.keyboardLayout = lib.mkForce "colemak-dh"; } ];

  unit = colemak.systemd.services.laptop-layout or { };
  lines = lib.splitString "\n" (colemak.systemd.units."laptop-layout.service".text or "");
  has = line: lib.elem line lines;
  exec = builtins.unsafeDiscardStringContext (unit.serviceConfig.ExecStart or "");
  check = cond: msg: lib.optional (!cond) msg;

  # nixpkgs' kanata with the one patch, which makes a kanata without the keyboard
  # end. No option that logs keys or layers may come with it (layout.nix).
  kanata = pkgs.kanata.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ../../modules/hardware/ideapad-pro-5-16ahp9/kanata-no-keyboard.patch
    ];
  });

  kbd = builtins.readFile ../../modules/hardware/ideapad-pro-5-16ahp9/laptop-layout.kbd;

  # A block of Sway's config: its settings, one per line, without the braces.
  sway = builtins.readFile ../../modules/desktop/sway/config;
  block =
    device:
    let
      after = lib.splitString "\ninput \"${device}\" {\n" sway;
    in
    if lib.length after != 2 then
      [ ]
    else
      map (line: lib.concatStringsSep " " (lib.filter (w: w != "") (lib.splitString " " line))) (
        lib.filter (line: line != "") (
          lib.splitString "\n" (lib.head (lib.splitString "}" (lib.elemAt after 1)))
        )
      );
  output = block "1:1:laptop-layout";
  raw = block "1:1:AT_Translated_Set_2_keyboard";
  shared = lib.filter (line: !lib.hasPrefix "xkb_layout" line && !lib.hasPrefix "xkb_options" line);

  failures =
    # Without the option, as before it.
    check (!(german.systemd.services ? laptop-layout)) "huginn has a laptop-layout service by default"
    ++ check german.systemd.services.copilot-key-super.enable "copilot-key-super is off by default"

    # With it, one filter holds the keyboard, and it is kanata.
    ++ check (!colemak.systemd.services.copilot-key-super.enable) "copilot-key-super runs beside kanata"
    ++ check (lib.hasPrefix (builtins.unsafeDiscardStringContext (lib.getExe kanata) + " --nodelay --no-wait --cfg /nix/store/") exec) "laptop-layout runs ${exec}, not nixpkgs' kanata with kanata-no-keyboard.patch and these options"
    ++ check (lib.hasInfix "\n  linux-continue-if-no-devs-found no\n" kbd) "kanata goes on without the keyboard"
    ++ check (lib.hasInfix "\n  log-layer-changes no\n" kbd) "kanata logs every press of the Copilot key"
    ++ check (lib.hasInfix ''linux-dev-names-include ("AT Translated Set 2 keyboard")'' kbd) "kanata is not held to the built-in keyboard"
    ++ check (lib.hasInfix "linux-output-device-name \"laptop-layout\"" kbd) "kanata's output device is not named laptop-layout"
    ++ check (lib.elem "multi-user.target" (unit.wantedBy or [ ])) "laptop-layout is not wanted by multi-user.target"
    ++ check (lib.elem "greetd.service" (unit.before or [ ])) "laptop-layout does not start before the login screen"
    ++ check colemak.hardware.uinput.enable "hardware.uinput is off"

    # A crash, and a start that gets no keyboard, restarts it, at most 15 starts
    # in 300 s. The quit chord ends kanata by SIGTERM, a clean end for systemd,
    # so on-failure leaves it stopped; always would take the way back to German
    # away.
    ++ map (line: "laptop-layout's unit lacks ${line}") (
      lib.filter (line: !has line) [
        "Type=exec"
        "Restart=on-failure"
        "RestartSec=2"
        "StartLimitBurst=15"
        "StartLimitIntervalSec=300"
        "DynamicUser=true"
        "SupplementaryGroups=input"
        "SupplementaryGroups=uinput"
        "DevicePolicy=closed"
        "DeviceAllow=char-input r"
        "DeviceAllow=/dev/uinput rw"
        "CapabilityBoundingSet="
        "PrivateNetwork=true"
        "PrivateUsers=true"
        "RestrictAddressFamilies=none"
        "ProtectSystem=strict"
        "ProtectHome=true"
        "NoNewPrivileges=true"
      ]
    )

    # Sway: kanata sends US keys and Esc itself.
    ++ check (lib.elem ''xkb_layout "eu"'' output) "Sway does not give 1:1:laptop-layout EurKEY"
    ++ check (!lib.any (lib.hasPrefix "xkb_options") output) "Sway's block for 1:1:laptop-layout has xkb_options"
    ++ check (output != [ ] && shared output == shared raw) "1:1:laptop-layout and the raw keyboard differ in repeat or Num Lock: ${toString (shared output)} against ${toString (shared raw)}"
    ++ check (lib.elem ''xkb_layout "de,us"'' raw) "the raw keyboard, the fallback, is not German";
in
pkgs.runCommand "hardware-laptop-layout" { } (
  if failures == [ ] then
    ''
      echo "huginn is german by default, and kanata types colemak-dh when asked" > $out
    ''
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
