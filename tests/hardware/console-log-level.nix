# The IdeaPad's firmware errors stay in the journal and off the login screen:
# the module sets the console's log level to 3 (modules/hardware/
# ideapad-pro-5-16ahp9/console.nix), and the kernel gets it on its command line.
{
  self,
  inputs,
  pkgs,
  ...
}:
let
  huginn = inputs.nixpkgs.lib.nixosSystem {
    modules = [
      ../../templates/default/me.nix
      { system.stateVersion = "26.05"; }
      self.nixosModules.laptop
      self.nixosModules.hardware-ideapad-pro-5-16ahp9
    ];
  };
  level = huginn.config.boot.consoleLogLevel;
  params = huginn.config.boot.kernelParams;
in
pkgs.runCommand "hardware-console-log-level" { } ''
  [ ${toString level} = 3 ] || { echo "FAIL: boot.consoleLogLevel is ${toString level}, not 3" >&2; exit 1; }
  case " ${toString params} " in
    *" loglevel=3 "*) ;;
    *) echo "FAIL: the kernel command line has no loglevel=3: ${toString params}" >&2; exit 1 ;;
  esac
  echo "loglevel=3" > $out
''
