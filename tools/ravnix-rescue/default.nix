# ravnix-rescue: the command of the rescue system, which opens huginn's disk,
# restores from a backup and reinstalls huginn (README.md).
# hosts/rescue/default.nix gives it its configuration.
{ buildOdinTool, ... }:
buildOdinTool {
  name = "ravnix-rescue";
  src = ./.;
  tests = ./tests;
  bench = ./bench;
  # The bench reads a command line and prints the usage: everything after that
  # needs root and a disk.
  benchArgs = [
    "--config"
    "/etc/ravnix/rescue.json"
    "restore"
    "--from"
    "local"
    "--path"
    "/home/alice/projects/../../alice"
    "--to"
    "/mnt/huginn"
    "--overwrite"
    "--help"
  ];
}
