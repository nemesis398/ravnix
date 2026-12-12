# ravnix-update: brings the flake inputs of huginn and muninn up to date
# through a branch, the gate and the private flake (README.md). Its
# options live in modules/workbench/update.nix.
{ buildOdinTool, pkgs, ... }:
let
  tool = buildOdinTool {
    name = "ravnix-update";
    src = ./.;
    tests = ./tests;
    bench = ./bench;
    benchArgs = [
      "lock-diff"
      "old.lock"
      "new.lock"
    ];
  };
in
tool
// {
  checks = tool.checks // {
    # tests/git_test.odin runs the tool on real repositories.
    ravnix-update-tests = tool.checks.ravnix-update-tests.overrideAttrs (old: {
      nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.gitMinimal ];
    });
  };
}
