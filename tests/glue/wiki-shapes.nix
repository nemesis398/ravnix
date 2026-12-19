# The timer of ravnix-wiki (modules/glue/wiki.nix) on the two shapes,
# evaluated as the private flake builds them, with the template's values:
# with ravnix.wiki.enable off neither host has the command, the service or
# the timer; on, the server has all three and the laptop none; the command
# names the vault; the unit sets PATH alone, so a signed commit finds its
# agent in the user manager's environment; ravnix.wiki.times is the timer's;
# and enabling it without a vault is an assertion that names the option.
# tests/glue/wiki.nix runs it in a VM.
{
  self,
  inputs,
  lib,
  pkgs,
  system,
  ...
}:
let
  me = ../../templates/default/me.nix;
  user = (import me).ravnix.user.username;
  vault = (import me).ravnix.link.vault;
  build =
    modules:
    (inputs.nixpkgs.lib.nixosSystem {
      modules = [
        me
        {
          nixpkgs.hostPlatform = system;
          system.stateVersion = "26.05";
        }
      ]
      ++ modules;
    }).config;
  server = [ self.nixosModules.server ];
  laptop = [
    self.nixosModules.laptop
    self.nixosModules.hardware-ideapad-pro-5-16ahp9
  ];
  on = {
    ravnix.wiki = {
      enable = lib.mkForce true;
      times = lib.mkForce [
        "02:15"
        "14:15"
      ];
    };
  };
  off = build server;
  m = build (server ++ [ on ]);
  h = build (laptop ++ [ on ]);
  noVault = build (
    server
    ++ [
      on
      { ravnix.link.vault = lib.mkForce null; }
    ]
  );

  check = cond: msg: lib.optional (!cond) msg;
  plain = builtins.unsafeDiscardStringContext;
  infix = a: b: lib.hasInfix (plain a) (plain b);
  home = c: c.home-manager.users.${user};
  commands = c: lib.filter (p: lib.getName p == "ravnix-wiki") (home c).home.packages;
  service = c: (home c).systemd.user.services.ravnix-wiki or null;
  timer = c: (home c).systemd.user.timers.ravnix-wiki or null;
  none = c: commands c == [ ] && service c == null && timer c == null;
  execOf = u: lib.concatStringsSep " " (lib.toList u.Service.ExecStart);
  text = (lib.head (commands m ++ [ { } ])).text or "";
  failed = c: map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);

  failures =
    check (none off) "the server has ravnix-wiki although ravnix.wiki.enable is off"
    ++ check (none h) "the laptop has ravnix-wiki, which is the server's"
    ++ check (lib.length (commands m) == 1) "the server has no ravnix-wiki command"
    ++ check (infix "--vault ${vault} " text) "the server's ravnix-wiki does not name the vault"
    ++ check (service m != null && lib.hasSuffix "/bin/ravnix-wiki run" (execOf (service m))) "the service does not run `ravnix-wiki run`"
    ++ check (
      service m != null && lib.all (e: lib.hasPrefix "PATH=" e) (lib.toList (service m).Service.Environment)
    ) "the service sets more than PATH, and hides the user manager's environment"
    ++ check (service m != null && !((service m) ? Install)) "the service starts at boot, not from its timer alone"
    ++ check (
      timer m != null
      && (timer m).Timer.OnCalendar == [
        "02:15"
        "14:15"
      ]
    ) "the timer does not run at ravnix.wiki.times"
    ++ check (timer m != null && (timer m).Timer.Persistent) "a run missed while the server was off is lost"
    ++ check (timer m != null && (timer m).Install.WantedBy == [ "timers.target" ]) "the timer is never started"
    ++ check (lib.any (lib.hasInfix "ravnix.wiki.enable") (failed noVault)) "ravnix.wiki.enable without a vault is not refused";
in
pkgs.runCommand "glue-wiki-shapes" { } (
  if failures == [ ] then
    ''
      touch $out
    ''
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
