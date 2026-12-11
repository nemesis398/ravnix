# ravnix-update: brings the flake inputs of huginn and muninn up to date
# through a branch, the gate and the private flake (README.md). Its
# options live in modules/workbench/update.nix.
{ buildOdinTool, ... }:
buildOdinTool {
  name = "ravnix-update";
  src = ./.;
  tests = ./tests;
  bench = ./bench;
  # Until lock-diff (Task 4) the bench counts the words of bench/input.txt.
  benchArgs = [
    "count"
    "input.txt"
  ];
}
