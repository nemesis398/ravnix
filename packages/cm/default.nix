# cm: runs Claude Code on the MiniMax plan or, with --deepseek, on DeepSeek's
# Anthropic-compatible API, with the key from the user's vault or environment.
# README.md has what it exports and keeps out of reach. claude and rbw are the
# user's profile's and are looked up on the PATH, so a missing one is a message
# and not an error.
{
  lib,
  writeShellApplication,
}:
writeShellApplication {
  name = "cm";
  # The script sets its own options (set -uo pipefail) and turns tracing off;
  # errexit would end it at the first rbw that fails, which is a case it handles.
  bashOptions = [ ];
  runtimeInputs = [ ];
  text = lib.removePrefix "#!/usr/bin/env bash\n" (builtins.readFile ./cm.sh);
  meta = {
    description = "Runs Claude Code on the MiniMax plan or DeepSeek's API";
    license = lib.licenses.agpl3Plus;
    mainProgram = "cm";
  };
}
