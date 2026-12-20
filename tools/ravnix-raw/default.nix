# ravnix-raw: keeps the conversations of the agents (README.md).
{
  buildOdinTool,
  lib,
  pkgs,
  ...
}:
buildOdinTool {
  name = "ravnix-raw";
  src = ./.;
  tests = ./tests;
  bench = ./bench;
  odinFlags = [
    "-define:GITLEAKS=${lib.getExe pkgs.gitleaks}"
    "-define:RULES=${./rules.toml}"
  ];
  # One session, read record by record. Its last record says that a program
  # started it, so nothing is written and gitleaks is not run: the count of a
  # run that waits for another process is never the same twice.
  benchArgs = [
    "capture"
    "--out"
    "out"
    "--claude-code"
    "claude-code"
    "--antigravity"
    "none"
  ];
}
