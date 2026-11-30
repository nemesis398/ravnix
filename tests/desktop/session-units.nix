# Every user unit that sway-session.target starts also stops with it.
#
# A logout stops sway-session.target (sway-powermenu), and with it
# graphical-session-pre.target, but graphical-session.target stays active. A
# unit that is only part of graphical-session.target outlives the logout and
# keeps the SWAYSOCK and WAYLAND_DISPLAY of the sway that is gone. The next
# login's start of sway-session.target finds it running and starts nothing
# (2026-11-30: energy-watch kept the old SWAYSOCK for a day and a half, so the
# swayidle it spawns ran lock-screen with a swaymsg that could not connect,
# and the lock screen came up without its image).
#
# The check evaluates huginn from the template and looks at the units of both
# NixOS (systemd.user.services) and home-manager (the user's
# systemd.user.services): each that sway-session.target wants must be part of
# it.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  me = import ../../templates/default/me.nix;
  user = me.ravnix.user.username;
  target = "sway-session.target";

  huginn = inputs.nixpkgs.lib.nixosSystem {
    modules = [
      me
      { system.stateVersion = "26.05"; }
      self.nixosModules.laptop
      self.nixosModules.hardware-ideapad-pro-5-16ahp9
    ];
  };

  nixosUnits = lib.filterAttrs (_: u: lib.elem target u.wantedBy) huginn.config.systemd.user.services;
  homeUnits = lib.filterAttrs (
    _: u: lib.elem target (lib.toList (u.Install.WantedBy or [ ]))
  ) huginn.config.home-manager.users.${user}.systemd.user.services;

  started = lib.attrNames nixosUnits ++ lib.attrNames homeUnits;
  loose =
    lib.attrNames (lib.filterAttrs (_: u: !(lib.elem target u.partOf)) nixosUnits)
    ++ lib.attrNames (lib.filterAttrs (_: u: !(lib.elem target (lib.toList (u.Unit.PartOf or [ ])))) homeUnits);

  failures =
    lib.optional (!(lib.elem "energy-watch" started)) "energy-watch is not among the units ${target} starts: the check looks in the wrong place"
    ++ map (name: "${name} is started by ${target} but not part of it, so it outlives a logout") loose;
in
pkgs.runCommand "desktop-session-units" { } ''
  ${lib.optionalString (failures != [ ]) ''
    printf '%s\n' ${lib.escapeShellArgs failures} >&2
    exit 1
  ''}
  touch $out
''
