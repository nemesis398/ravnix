# ravnix-mcp-bridge (packages/ravnix-mcp-bridge): rbw and mcp-proxy are
# stand-ins, so no vault is read and no connection is made. What matters is
# what the bridge keeps out of reach (the token on no command line, in no log
# or trace, and reaching mcp-proxy only through API_ACCESS_TOKEN), that a
# locked vault is an exit 75 and never a prompt, and that the mapping is the
# one of ravnix.shell.secretEnv that with-secret-env uses too.
{
  self,
  pkgs,
  system,
  ...
}:
pkgs.runCommand "bin-ravnix-mcp-bridge"
  {
    nativeBuildInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gnused
    ];
    RAVNIX_MCP_BRIDGE_UNDER_TEST = "${self.packages.${system}.ravnix-mcp-bridge}/bin/ravnix-mcp-bridge";
  }
  ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    bash ${../../packages/ravnix-mcp-bridge/tests/ravnix-mcp-bridge.test.sh}
    # The package carries its own mcp-proxy and rbw, not the PATH's. Its rbw
    # is ravnix's rbw-ng, the agent's default: an rbw client of another
    # version stops the agent it meets.
    grep -qF 'RAVNIX_MCP_PROXY:=${pkgs.lib.getExe pkgs.mcp-proxy}' "$RAVNIX_MCP_BRIDGE_UNDER_TEST"
    grep -qF 'RAVNIX_RBW:=${pkgs.lib.getExe self.packages.${system}.rbw-ng}' "$RAVNIX_MCP_BRIDGE_UNDER_TEST"
    touch "$out"
  ''
