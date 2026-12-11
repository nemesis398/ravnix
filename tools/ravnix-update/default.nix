# ravnix-update: brings the flake inputs of huginn and muninn up to date
# through a branch, the gate and the private flake (README.md). Its
# options live in modules/workbench/update.nix.
{ buildOdinTool, ... }:
buildOdinTool {
  name = "ravnix-update";
  src = ./.;
  tests = ./tests;
  bench = ./bench;
  benchArgs = [
    "lock-diff"
    "old.lock"
    "new.lock"
  ];
}
