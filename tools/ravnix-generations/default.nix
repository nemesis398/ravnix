# ravnix-generations: names the entries of the boot menu and decides which
# systems stay in it (README.md).
{ buildOdinTool, ... }:
buildOdinTool {
  name = "ravnix-generations";
  src = ./.;
  tests = ./tests;
  bench = ./bench;
  # Nine entries get their titles, as after each run of the builder, in a copy
  # of bench/ that stands in for the root of a machine.
  benchArgs = [
    "titles"
    "--in-builder"
    "--root"
    "."
    "--esp"
    "esp"
    "--host"
    "alpha"
  ];
}
