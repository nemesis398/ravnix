# ravnix-wiki: writes the generated parts of a notes vault (README.md).
{ buildOdinTool, pkgs, ... }:
buildOdinTool {
  name = "ravnix-wiki";
  src = ./.;
  tests = ./tests;
  bench = ./bench;
  # A dry run in the small vault in bench/ writes one log note and commits it
  # through true, which needs no PATH.
  benchArgs = [
    "--vault"
    "vault"
    "--state"
    "state"
    "--commit"
    "${pkgs.coreutils}/bin/true"
    "run"
    "--dry-run"
  ];
}
