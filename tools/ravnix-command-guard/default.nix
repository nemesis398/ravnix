# ravnix-command-guard: the PreToolUse command guard (README.md). It reads
# Claude Code's PreToolUse JSON on standard input and answers allow (no
# output), ask or deny; it needs no configuration and no program on PATH.
{ buildOdinTool, ... }:
buildOdinTool {
  name = "ravnix-command-guard";
  src = ./.;
  tests = ./tests;
  bench = ./bench;
  benchStdin = "input.json";
}
