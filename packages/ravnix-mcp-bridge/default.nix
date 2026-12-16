# ravnix-mcp-bridge: runs mcp-proxy's streamable-HTTP client with a bearer
# token from the environment or the Bitwarden vault, without the token ever
# reaching an argument list. README.md has the mapping it shares with
# with-secret-env and what it keeps out of reach. mcp-proxy and rbw are this
# package's own: RAVNIX_MCP_PROXY and RAVNIX_RBW default to their store paths,
# since nothing else puts them on the PATH of an MCP client.
{
  lib,
  writeShellApplication,
  mcp-proxy,
  rbw,
}:
writeShellApplication {
  name = "ravnix-mcp-bridge";
  # The script sets its own options (set -uo pipefail) and turns tracing off;
  # errexit would end it at the first rbw that fails, which is a case it handles.
  bashOptions = [ ];
  runtimeInputs = [ ];
  text = ''
    : "''${RAVNIX_MCP_PROXY:=${lib.getExe mcp-proxy}}"
    : "''${RAVNIX_RBW:=${lib.getExe rbw}}"
  ''
  + lib.removePrefix "#!/usr/bin/env bash\n" (builtins.readFile ./ravnix-mcp-bridge.sh);
  meta = {
    description = "Runs mcp-proxy with a bearer token from the environment or the Bitwarden vault";
    license = lib.licenses.agpl3Plus;
    mainProgram = "ravnix-mcp-bridge";
  };
}
