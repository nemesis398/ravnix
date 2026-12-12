# ravnix-generations: names the entries of the boot menu and decides which
# systems stay in it (README.md).
{ buildOdinTool, ... }:
buildOdinTool {
  name = "ravnix-generations";
  src = ./.;
  tests = ./tests;
  bench = ./bench;
  # Nine entries get their titles, in a copy of bench/ that stands in for the
  # root of a machine.
  benchArgs = [
    "titles"
    "--root"
    "."
    "--esp"
    "esp"
    "--host"
    "alpha"
  ];
}
