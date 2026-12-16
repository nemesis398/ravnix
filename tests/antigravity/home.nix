# The Antigravity home-manager module (modules/common/antigravity): with
# ravnix.antigravity.enable the CLI is in home.packages, its auto-updater
# switch is in the shell's and the user manager's environment, and the
# activation tightens ~/.gemini to 0700 and merges
# ~/.gemini/antigravity-cli/settings.json through cas.sh. The pins option
# selects the cli pin from a pin file. The server shape (muninn) allows the
# unfree CLI by name and installs it; the desktop (the laptop) allows and
# installs the App when app.enable is set. The settings merge itself and the
# disabled cleanup are tests/antigravity/settings.nix.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  user = {
    home = {
      username = "alice";
      homeDirectory = "/home/alice";
      stateVersion = "26.05";
    };
  };
  hmWith =
    base: modules:
    inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = base ++ modules;
    };
  hm = hmWith [
    self.homeModules.options
    ../../templates/default/me.nix
    user
    { warnings = lib.mkForce [ ]; }
  ];
  evaluates = home: (builtins.tryEval (builtins.deepSeq home.config.home.username true)).success;

  home = hm [
    self.homeModules.antigravity
    { ravnix.antigravity.enable = true; }
  ];
  config = home.config;
  cli = self.packages.${system}.antigravity-cli;

  pinsFixture = ./fixtures/pins.json;
  pinsJson = lib.importJSON pinsFixture;
  defaultCliPin = lib.importJSON ../../packages/antigravity-cli/pin.json;
  defaultAppPin = lib.importJSON ../../packages/antigravity-app/pin.json;
  pinned = hm [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.antigravity.pins = pinsFixture;
    }
  ];

  dirStep = config.home.activation.ravnixAntigravityDir or { data = ""; };
  settingsStep = config.home.activation.ravnixAntigravitySettings or { data = ""; };
  settingsPath = "/home/alice/.gemini/antigravity-cli/settings.json";

  # Hosts: the server shape and the desktop module, evaluated without a VM.
  hostModules = import ../flake/helpers/host-modules.nix { inherit lib; };
  host =
    modules:
    inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = hostModules ++ modules;
    };
  server = host [
    self.nixosModules.server
    { ravnix.antigravity.enable = true; }
  ];
  serverOff = host [ self.nixosModules.server ];
  serverUser = server.config.ravnix.user.username;
  serverHome = server.config.home-manager.users.${serverUser};
  serverCli = lib.findFirst (p: lib.getName p == "antigravity-cli") null serverHome.home.packages;

  desktop = host [
    self.nixosModules.desktop
    {
      ravnix.antigravity.enable = true;
      ravnix.antigravity.app.enable = true;
      ravnix.antigravity.pins = pinsFixture;
    }
  ];
  desktopApp = lib.findFirst (p: lib.getName p == "antigravity-app") null desktop.config.environment.systemPackages;
  desktopDefault = host [
    self.nixosModules.desktop
    {
      ravnix.antigravity.enable = true;
      ravnix.antigravity.app.enable = true;
    }
  ];
  desktopDefaultApp = lib.findFirst (p: lib.getName p == "antigravity-app") null desktopDefault.config.environment.systemPackages;
  desktopOff = host [
    self.nixosModules.desktop
    { ravnix.antigravity.enable = true; }
  ];

  drvOk = p: p != null && (builtins.tryEval (builtins.unsafeDiscardStringContext p.drvPath)).success;

  checks = [
    {
      name = "the module evaluates";
      ok = evaluates home;
    }
    {
      name = "the CLI is in home.packages";
      ok = lib.any (p: p.outPath == config.ravnix.antigravity.package.outPath) config.home.packages;
    }
    {
      name = "the package is ravnix's antigravity-cli with ravnix's own pin";
      ok =
        config.ravnix.antigravity.package.pname == "antigravity-cli"
        && config.ravnix.antigravity.package.passthru.pin.version == defaultCliPin.version
        && config.ravnix.antigravity.package.outPath == cli.outPath;
    }
    {
      name = "pins selects the cli pin from a pin file";
      ok =
        pinned.config.ravnix.antigravity.package.passthru.pin.version == pinsJson.cli.version
        && pinned.config.ravnix.antigravity.package.passthru.pin.url == pinsJson.cli.url
        && pinned.config.ravnix.antigravity.package.passthru.pin.sha512 == pinsJson.cli.sha512;
    }
    {
      name = "AGY_CLI_DISABLE_AUTO_UPDATE=true is in the shell's and the user manager's environment";
      ok =
        config.home.sessionVariables.AGY_CLI_DISABLE_AUTO_UPDATE or null == "true"
        && config.systemd.user.sessionVariables.AGY_CLI_DISABLE_AUTO_UPDATE or null == "true";
    }
    {
      name = "the activation tightens ~/.gemini to 0700";
      ok =
        lib.hasInfix "chmod 0700" dirStep.data
        && lib.hasInfix "/home/alice/.gemini" dirStep.data;
    }
    {
      name = "the activation merges ~/.gemini/antigravity-cli/settings.json";
      ok =
        lib.hasInfix settingsPath settingsStep.data
        && lib.hasInfix "ravnix-antigravity-settings" settingsStep.data;
    }
    {
      name = "the server shape allows the unfree CLI by name and installs it";
      ok =
        lib.elem "antigravity-cli" (server.config.nixpkgs.config.allowUnfreePackages or [ ])
        && serverCli != null
        && drvOk serverCli
        && server.config.ravnix.antigravity.enable
        && serverHome.ravnix.antigravity.enable;
    }
    {
      name = "the server shape without the module allows no Antigravity package";
      ok =
        !(lib.elem "antigravity-cli" (serverOff.config.nixpkgs.config.allowUnfreePackages or [ ]))
        && !(lib.elem "antigravity-app" (serverOff.config.nixpkgs.config.allowUnfreePackages or [ ]));
    }
    {
      name = "the desktop installs the App with the pins file when app.enable is set";
      ok =
        desktopApp != null
        && desktopApp.passthru.pin.version == pinsJson.app.version
        && desktopApp.passthru.pin.url == pinsJson.app.url
        && drvOk desktopApp;
    }
    {
      name = "the desktop installs the App with ravnix's own pin when pins is null";
      ok =
        desktopDefaultApp != null
        && desktopDefaultApp.passthru.pin.version == defaultAppPin.version
        && drvOk desktopDefaultApp;
    }
    {
      name = "the desktop installs no App when app.enable is off";
      ok = !(lib.any (p: lib.getName p == "antigravity-app") desktopOff.config.environment.systemPackages);
    }
  ];
  failures = lib.filter (c: !c.ok) checks;
in
if failures != [ ] then
  throw "antigravity-home:\n${lib.concatMapStrings (c: "- ${c.name}\n") failures}"
else
  pkgs.runCommand "antigravity-home" { } ''
    printf '%s\n' ${lib.escapeShellArgs (map (c: "  ok   ${c.name}") checks)}
    touch "$out"
  ''
