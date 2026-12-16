# lib/antigravity-mcp.nix: Claude Code's MCP server entries translated into
# the ones Antigravity's mcp_config.json takes. The four shapes: a stdio
# server, an http server with no reference in its headers, an http server
# whose only reference is Authorization = "Bearer ${NAME}" (which becomes the
# token bridge, so no reference or token lands in the file), and the same with
# extra plain headers passed to the bridge in order. A header that carries any
# other reference is refused at evaluation, naming the server and not
# repeating the value.
#
# The servers are made up: mcp.example.test is reserved for documentation,
# and so are the variables.
{
  inputs,
  pkgs,
  lib,
  ...
}:
let
  inherit (import ../../lib/antigravity-mcp.nix { inherit lib; }) toAntigravity;
  url = "https://mcp.example.test/mcp";

  stdio = toAntigravity "local" {
    type = "stdio";
    command = "example-mcp";
    args = [
      "--flag"
      "x y"
    ];
    env.EXAMPLE = "\${EXAMPLE_KEY}";
  };
  stdioWant = {
    command = "example-mcp";
    args = [
      "--flag"
      "x y"
    ];
    env.EXAMPLE = "\${EXAMPLE_KEY}";
  };
  stdioBare = toAntigravity "bare" {
    type = "stdio";
    command = "bare-mcp";
  };
  stdioBareWant = {
    command = "bare-mcp";
    args = [ ];
    env = { };
  };

  httpPlain = toAntigravity "plain" {
    type = "http";
    url = url;
    headers = {
      x-workspace-slug = "personal";
      Authorization = "Bearer literal-no-reference";
    };
  };
  httpPlainWant = {
    serverUrl = url;
    headers = {
      x-workspace-slug = "personal";
      Authorization = "Bearer literal-no-reference";
    };
  };
  httpBare = toAntigravity "noheaders" {
    type = "http";
    url = url;
  };
  httpBareWant = {
    serverUrl = url;
    headers = { };
  };

  bridged = toAntigravity "scrapling" {
    type = "http";
    url = url;
    headers.Authorization = "Bearer \${SCRAPLING_TOKEN}";
  };
  bridgedWant = {
    command = "ravnix-mcp-bridge";
    args = [
      "--token-var"
      "SCRAPLING_TOKEN"
      "--url"
      url
    ];
    env = { };
  };
  bridgedHeaders = toAntigravity "scrapling" {
    type = "http";
    url = url;
    headers = {
      Authorization = "Bearer \${SCRAPLING_TOKEN}";
      x-workspace-slug = "personal";
      x-extra = "a b";
    };
  };
  bridgedHeadersWant = {
    command = "ravnix-mcp-bridge";
    args = [
      "--token-var"
      "SCRAPLING_TOKEN"
      "--url"
      url
      "--header"
      "x-extra"
      "a b"
      "--header"
      "x-workspace-slug"
      "personal"
    ];
    env = { };
  };

  refused =
    name: server:
    !(builtins.tryEval (builtins.deepSeq (toAntigravity name server) true)).success;

  checks = [
    {
      name = "a stdio server becomes command, args and env, without its type";
      ok = stdio == stdioWant && !(stdio ? type);
    }
    {
      name = "a stdio server without args and env still has both, empty";
      ok = stdioBare == stdioBareWant;
    }
    {
      name = "an http server with no reference becomes serverUrl and headers as they are, without url or type";
      ok = httpPlain == httpPlainWant && !(httpPlain ? url) && !(httpPlain ? type);
    }
    {
      name = "an http server without headers gets an empty headers object";
      ok = httpBare == httpBareWant;
    }
    {
      name = "an http server with Authorization = Bearer \${NAME} becomes the bridge, with --token-var, --url and no reference in the JSON";
      ok =
        bridged == bridgedWant
        && lib.hasInfix "ravnix-mcp-bridge" (builtins.toJSON bridged)
        && !(lib.hasInfix "\${" (builtins.toJSON bridged));
    }
    {
      name = "the other plain headers of a bridged server go to the bridge as --header KEY VALUE, in key order, Authorization left out";
      ok =
        bridgedHeaders == bridgedHeadersWant
        && !(lib.hasInfix "\${" (builtins.toJSON bridgedHeaders))
        && !lib.any (arg: arg == "Authorization") bridgedHeaders.args;
    }
    {
      name = "another header with a reference is refused, naming the server";
      ok =
        refused "leaky" {
          type = "http";
          url = url;
          headers = {
            Authorization = "Bearer \${A}";
            x-other = "\${OTHER}";
          };
        }
        && refused "leaky" {
          type = "http";
          url = url;
          headers.x-api-key = "\${API_KEY}";
        };
    }
    {
      name = "a reference in Authorization that is not exactly Bearer \${NAME} is refused";
      ok =
        lib.all
          (value:
            refused "leaky" {
              type = "http";
              url = url;
              headers.Authorization = value;
            }
          )
          [
            "Basic \${A}"
            "\${A}"
            "Bearer \${A}\${B}"
            "Bearer \${A} \${B}"
            "Bearer  \${A}"
            "bearer \${A}"
            "Bearer \${A} "
            "Bearer \${A}-\${B}"
          ];
    }
    {
      name = "a type other than stdio or http is refused, naming the server";
      ok =
        refused "leaky" {
          type = "sse";
          url = url;
        }
        && refused "leaky" {
          type = "http";
          url = url;
          headers = "not a set";
        };
    }
  ];
  failures = lib.filter (c: !c.ok) checks;

  # The message a caller sees, read by nix-instantiate because an evaluation
  # error is not a value a Nix expression can read. The canary is assembled in
  # the expression so the message can be checked for not repeating it.
  errorExpression = ''
    let
      lib = import ${inputs.nixpkgs}/lib;
      inherit (import ${../../lib/antigravity-mcp.nix} { inherit lib; }) toAntigravity;
      dollar = "$";
      canary = builtins.concatStringsSep "-" [ "s3cr3t" "canary" "0123" ];
    in
    toAntigravity "leaky" {
      type = "http";
      url = "https://mcp.example.test/mcp";
      headers = {
        Authorization = "Bearer " + dollar + "{A}-" + canary;
        x-other = dollar + "{OTHER}";
      };
    }
  '';
in
if failures != [ ] then
  throw "antigravity-mcp:\n${lib.concatMapStrings (c: "- ${c.name}\n") failures}"
else
  pkgs.runCommand "antigravity-mcp"
    {
      nativeBuildInputs = [
        pkgs.nix
        pkgs.gnugrep
        pkgs.coreutils
      ];
      inherit errorExpression;
    }
    ''
      export HOME=$TMPDIR NIX_STATE_DIR=$TMPDIR/state NIX_LOG_DIR=$TMPDIR/log
      fail=0
      if nix-instantiate --eval --strict --store dummy:// --expr "$errorExpression" > err.out 2> err.txt; then
        echo "  FAIL a header with a foreign reference was accepted" >&2
        cat err.out >&2
        fail=1
      else
        echo "  ok   a header with a foreign reference is an evaluation error"
        for text in leaky header; do
          if grep -qF -- "$text" err.txt; then
            echo "  ok   the error names $text"
          else
            echo "  FAIL the error message lacks: $text" >&2
            fail=1
          fi
        done
        if grep -qF -- 's3cr3t-canary-0123' err.txt; then
          echo "  FAIL the error repeats the header value" >&2
          fail=1
        fi
      fi
      if [ "$fail" != 0 ]; then
        cat err.txt >&2
        exit 1
      fi
      touch "$out"
    ''
