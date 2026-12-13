# The colemak-dh layout at exact times, in kanata's own simulator: the same
# state machine as the service, with a clock that the test sets, 1 ms a tick.
# A VM adds a jitter of its own, so the limit between F7 and F10, which the
# firmware types as Super+P and Super+L, and a person's Super is measured here;
# helpers/laptop-layout-timing.py holds the cases. The simulator has no reader
# and no idle loop: tests/hardware/laptop-layout-vm.nix runs the real one.
{ pkgs, lib, ... }:
let
  # nixpkgs builds only the program itself; this is another one of its source.
  simulator = pkgs.kanata.overrideAttrs (old: {
    name = "kanata-simulated-input-${old.version}";
    cargoBuildFlags = [ "--package=kanata-sim" ];
    doCheck = false;
    doInstallCheck = false;
    postInstall = "";
  });
in
pkgs.runCommand "hardware-laptop-layout-timing" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  python3 ${./helpers/laptop-layout-timing.py} \
    ${lib.getExe' simulator "kanata_simulated_input"} \
    ${../../modules/hardware/ideapad-pro-5-16ahp9/laptop-layout.kbd} | tee $out
''
