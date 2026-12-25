# Who the model servers of ask answer (modules/desktop/ask.nix): the real
# llama-server, with the command lines the module writes, on the processor and
# with a model of a few kilobytes (helpers/tiny-gguf.py).
#
# Every web page the user opens can send requests to 127.0.0.1. By default
# llama-server answers each of them and lets the page read the answer; the
# prompt it works on holds the user's notes. So a page must get nothing: not
# with its own Origin, not as a page without one, and not under a name of its
# own that it made lead to 127.0.0.1 (DNS rebinding), which only the Host tells.
# This holds the pinned llama.cpp to it, since a new version may change it.
{
  self,
  inputs,
  lib,
  system,
  ...
}:
let
  pkgs = inputs.nixpkgs.legacyPackages.${system};
  user = (import ../../templates/default/me.nix).ravnix.user.username;
  small = [
    "--device"
    "none"
    "--ctx-size"
    "1024"
    "--threads"
    "1"
  ];
  host = inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = import ../flake/helpers/host-modules.nix { inherit lib; } ++ [
      self.nixosModules.common
      ../../modules/desktop/ask.nix
      {
        ravnix.shape = "laptop";
        ravnix.ask = lib.mapAttrs (_: lib.mkForce) {
          enable = true;
          model = {
            file = "/MODELS/model.gguf";
            args = small ++ [ "--slots" ];
          };
          embed = {
            file = "/MODELS/embed.gguf";
            args = small ++ [
              "--pooling"
              "mean"
            ];
          };
        };
      }
    ];
  };
  units = host.config.home-manager.users.${user}.systemd.user.services;
  start =
    name: pkgs.writeText "start-${name}" "exec ${toString units."ask-${name}-server".Service.ExecStart}\n";
in
pkgs.runCommand "desktop-ask-server"
  {
    nativeBuildInputs = [
      pkgs.curl
      pkgs.python3
    ];
  }
  ''
    export HOME=$PWD
    python3 ${./helpers/tiny-gguf.py} model.gguf
    cp model.gguf embed.gguf
    sed "s|/MODELS/|$PWD/|" ${start "model"} >start-model
    sed "s|/MODELS/|$PWD/|" ${start "embed"} >start-embed
    bash start-model >model.log 2>&1 &
    bash start-embed >embed.log 2>&1 &
    for port in 18099 18081; do
      for _ in $(seq 150); do
        curl -fs -o /dev/null "http://127.0.0.1:$port/health" && continue 2
        sleep 0.2
      done
      echo "no server on $port" >&2
      cat model.log embed.log >&2
      exit 1
    done

    status=0
    # expect STATUS WHAT CURL_ARGUMENT...: the answer has STATUS, and one that
    # is refused has no line that lets a page read it.
    expect() {
      local wanted=$1 what=$2 got
      shift 2
      got=$(curl -q -s --max-time 30 -D head -o body -w '%{http_code}' "$@") || true
      if [ "$got" != "$wanted" ]; then
        echo "$what: HTTP $got, not $wanted: $(head -c 200 body)" >&2
        status=1
      fi
      if [ "$wanted" != 200 ] && grep -i '^access-control-allow-origin' head >&2; then
        echo "$what: the page may read the answer" >&2
        status=1
      fi
    }

    chat='{"messages":[{"role":"user","content":"A NOTE OF THE USER"}],"max_tokens":3}'
    embed='{"input":"A NOTE OF THE USER","model":"embed"}'
    # ask and qmd reach a server through the proxy, so the Host has its port.
    expect 200 "ask" -H 'Host: 127.0.0.1:8099' -d "$chat" http://127.0.0.1:18099/v1/chat/completions
    expect 200 "qmd" -H 'Host: 127.0.0.1:8081' -d "$embed" http://127.0.0.1:18081/v1/embeddings

    for server in "18099 8099 /v1/chat/completions $chat" "18081 8081 /v1/embeddings $embed"; do
      read -r port outside path body <<<"$server"
      at=http://127.0.0.1:$port
      page="a page at $outside"
      for origin in https://page.example http://localhost:3000 "http://page.example:$outside" null; do
        expect 403 "$page, Origin $origin" -H "Host: 127.0.0.1:$outside" -H "Origin: $origin" \
          -H 'Content-Type: text/plain' -d "$body" "$at$path"
      done
      expect 403 "$page, without an Origin" -H "Host: 127.0.0.1:$outside" -H 'Sec-Fetch-Site: cross-site' "$at/props"
      expect 403 "$page, rebound" -H "Host: page.example:$outside" -H "Origin: http://page.example:$outside" \
        -d "$body" "$at$path"
      for what in /props /slots /v1/models; do
        expect 403 "$page, rebound, GET $what" -H "Host: page.example:$outside" "$at$what"
      done
      # Nor does anything else read what the slots hold.
      expect 501 "the slots at $outside" "$at/slots"
    done

    [ $status = 0 ] || exit 1
    touch $out
  ''
