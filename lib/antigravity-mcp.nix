# Translation of Claude Code's MCP server entries (ravnix.claude.mcpServers
# and ravnix.claude.projectMcpServers) into the ones Antigravity's
# mcp_config.json takes (mcpServers): a stdio server as command, args and env;
# an http server as serverUrl and headers.
#
# Antigravity does not expand ${VAR} in an HTTP server's headers from its
# environment (Task 2.0, Step 3: it sent the reference literally), so a
# server whose Authorization header is the reference "Bearer ${NAME}" becomes
# a stdio server running ravnix-mcp-bridge, which reads NAME's value from the
# environment or the Bitwarden vault and hands it to mcp-proxy through
# API_ACCESS_TOKEN. Its other plain headers go to the bridge as --header KEY
# VALUE in key order. Any other ${...} reference where Antigravity would pass
# it literally -- a header, an http server's url, a stdio command, an
# argument or an env value -- is refused at evaluation, naming the server and
# the field; the message never repeats the value.
#
# Usage:
#   let inherit (import ../lib/antigravity-mcp.nix { inherit lib; }) toAntigravity;
#   in lib.mapAttrs toAntigravity config.ravnix.claude.mcpServers
{ lib }:
let
  # Whether a header value holds a ${...} reference.
  hasReference = v: builtins.isString v && lib.hasInfix "\${" v;

  # Exactly "Bearer ${NAME}", where NAME is a shell variable name: one match
  # group, NAME, or null.
  bearerPattern = "Bearer [$][{]([A-Za-z_][A-Za-z0-9_]*)[}]";
  bearerName = v: if builtins.isString v then builtins.match bearerPattern v else null;

  fail = name: what: throw "lib/antigravity-mcp.nix: server \"${name}\": ${what}";

  toAntigravity =
    name: server:
    let
      type = server.type or null;
    in
    if !builtins.isAttrs server then
      fail name "must be a set, the JSON of one Claude Code MCP server"
    else if type == "stdio" then
      let
        args = server.args or [ ];
        env = server.env or { };
        indexedArgs = lib.imap0 (i: value: { inherit i value; }) args;
        badArg = lib.findFirst (p: hasReference p.value) null indexedArgs;
        badEnvKey = lib.findFirst (key: hasReference env.${key}) null (lib.attrNames env);
      in
      (
        if !(server ? command) || !builtins.isString server.command then
          fail name "a stdio server needs a string command"
        else if (server ? args) && !builtins.isList server.args then
          fail name "a stdio server's args must be a list"
        else if (server ? env) && !builtins.isAttrs server.env then
          fail name "a stdio server's env must be a set"
        else if hasReference server.command then
          fail name "command holds a reference; Antigravity passes it literally, and ravnix-mcp-bridge handles only an http server's Authorization"
        else if badArg != null then
          fail name "args[${toString badArg.i}] holds a reference; Antigravity passes arguments literally"
        else if badEnvKey != null then
          fail name "env.${badEnvKey} holds a reference; Antigravity passes environment values literally"
        else
          {
            command = server.command;
            args = args;
            env = env;
          }
      )
    else if type == "http" then
      let
        url = server.url or null;
        headers = server.headers or { };
        headersAreSet = builtins.isAttrs headers;
        headerNames = if headersAreSet then lib.attrNames headers else [ ];
        nonStringHeaders = lib.filter (key: !builtins.isString headers.${key}) headerNames;
        referencedHeaders = lib.filter (key: hasReference headers.${key}) headerNames;
        otherReferences = lib.filter (key: key != "Authorization") referencedHeaders;
        authorization = if headersAreSet then headers.Authorization or null else null;
        authName = bearerName authorization;
        authHasOtherReference = hasReference authorization && authName == null;
        otherHeaders = lib.filter (key: key != "Authorization") headerNames;
        headerArgs = lib.concatMap (key: [
          "--header"
          key
          headers.${key}
        ]) otherHeaders;
      in
      if !builtins.isString url then
        fail name "an http server needs a string url"
      else if hasReference url then
        fail name "url holds a reference; Antigravity passes it literally"
      else if !headersAreSet then
        fail name "its headers must be a set of strings"
      else if nonStringHeaders != [ ] then
        fail name "header \"${lib.head nonStringHeaders}\" is not a string"
      else if otherReferences != [ ] then
        fail name "header \"${lib.head otherReferences}\" holds a reference; only Authorization = \"Bearer \${NAME}\" can be carried by ravnix-mcp-bridge"
      else if authHasOtherReference then
        fail name "header \"Authorization\" holds a reference that is not exactly \"Bearer \${NAME}\""
      else if authName != null then
        {
          command = "ravnix-mcp-bridge";
          args = [
            "--token-var"
            (lib.head authName)
            "--url"
            url
          ]
          ++ headerArgs;
          env = { };
        }
      else
        {
          serverUrl = url;
          headers = headers;
        }
    else
      fail name "has type ${builtins.toJSON type}, which is neither \"stdio\" nor \"http\"";
in
{
  inherit toAntigravity;
}
