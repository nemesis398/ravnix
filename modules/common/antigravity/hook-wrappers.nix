# Thin store wrappers around the vendored hook shim and ravnix-command-guard.
# Antigravity runs a hook command through sh -c without the user's profile on
# PATH, so these wrappers supply the tools from the store. hooks.nix uses
# them for the user-level hooks file and tests/antigravity/hooks.nix builds a
# crash variant with the same builder.
{ pkgs, lib }:
{
  # shim SHIM: sets PATH to coreutils and jq for the shim, then execs the
  # unchanged shim with its arguments.
  shim =
    shim:
    let
      shimPath = "${shim}";
      path = lib.makeBinPath [ pkgs.coreutils pkgs.jq ];
    in
    pkgs.writeShellScript "ravnix-antigravity-hook-shim" ''
      export PATH=${lib.escapeShellArg path}
      exec ${lib.escapeShellArg shimPath} "$@"
    '';

  # guard GUARD: runs the guard with its arguments and exits 0. The guard's
  # own exit 0 output passes through unchanged; a non-zero exit or a signal
  # (shell status 128 + N) becomes Claude's PreToolUse deny JSON on stdout, so
  # a crashed or missing guard is a deny.
  guard =
    guard:
    let
      guardPath = "${guard}";
    in
    pkgs.writeShellScript "ravnix-command-guard-wrapper" ''
      set -u
      # Held until the guard exits: a guard that printed half an answer and
      # then crashed would leave text the shim cannot parse, which it reads
      # as a plain reply, an allow.
      out=$(${lib.escapeShellArg guardPath} "$@")
      status=$?
      if [ "$status" -ne 0 ]; then
        printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"ravnix-command-guard failed (exit %d); refusing"}}\n' "$status"
        exit 0
      fi
      if [ -n "$out" ]; then
        printf '%s\n' "$out"
      fi
      exit 0
    '';
}
