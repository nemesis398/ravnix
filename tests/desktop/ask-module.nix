# What modules/desktop/ask.nix makes of ravnix.ask: the two sockets on the
# loopback, the proxies and model servers behind them, the timer of the index,
# /etc/xdg/ravnix/ask.json with the search file it names, the Sway binding, and
# nothing at all without ravnix.ask.enable. What the units do at run time is
# checks.desktop-ask-vm.
#
# pkgs.ravnix.ask stands in as a stub: what is checked here is the module.
{
  self,
  inputs,
  lib,
  system,
  ...
}:
let
  pkgs = inputs.nixpkgs.legacyPackages.${system};
  hostModules = import ../flake/helpers/host-modules.nix { inherit lib; };

  stub = {
    nixpkgs.overlays = lib.mkAfter [
      (final: prev: {
        ravnix = (prev.ravnix or { }) // {
          ask = final.writeShellScriptBin "ask" "exit 0";
        };
      })
    ];
  };

  nixos =
    modules:
    inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = hostModules ++ [ stub ] ++ modules;
    };
  host =
    extra:
    nixos (
      [
        self.nixosModules.common
        ../../modules/desktop/ask.nix
        { ravnix.shape = lib.mkDefault "laptop"; }
      ]
      ++ extra
    );

  # Characters that systemd would read in a command line: they must arrive as
  # they were written.
  files = {
    embed.file = "/home/alice/.local/share/ask/embed-1.gguf";
    model.file = "/home/alice/.local/share/ask/a model 100%.gguf";
  };
  enabled =
    extra:
    host [
      {
        ravnix.ask = lib.mapAttrs (_: lib.mkForce) (
          {
            enable = true;
          }
          // files
          // extra
        );
      }
    ];

  plain = enabled { };
  off = host [ ];
  set = enabled {
    embed = files.embed // {
      args = [
        "--pooling"
        "last"
      ];
    };
    model = files.model // {
      readAhead = true;
      args = [
        "-ot"
        "a$b c"
      ];
    };
    idle = "3s";
    key = "$mod+i";
    think = true;
  };
  # Another server for the model: its own command, and nothing of llama-server's.
  other = enabled {
    model = files.model // {
      readAhead = true;
      args = [ "-ngl" ];
      command = port: [
        "/bin/other server"
        "--port=${port}"
      ];
    };
  };
  searched = host [
    {
      ravnix.ask = lib.mapAttrs (_: lib.mkForce) ({ enable = true; } // files);
      ravnix.claude.skillValues = lib.mkForce { web.searxngUrl = "https://search.example.org"; };
      ravnix.wiki.search.also = lib.mkForce [ "Ideas" ];
      ravnix.wiki.search.records = lib.mkForce [ "Sessions" ];
    }
  ];
  noFiles = host [ { ravnix.ask.enable = lib.mkForce true; } ];
  noModel = host [
    {
      ravnix.ask = {
        enable = lib.mkForce true;
        embed.file = lib.mkForce files.embed.file;
      };
    }
  ];
  noVault = host [
    {
      ravnix.ask = lib.mapAttrs (_: lib.mkForce) ({ enable = true; } // files);
      ravnix.link.vault = lib.mkForce null;
    }
  ];
  # The server shape as it is built, which imports no desktop module: a me.nix
  # that both hosts share must not switch ask on there without a word.
  server = nixos [
    self.nixosModules.server
    { ravnix.ask = lib.mapAttrs (_: lib.mkForce) ({ enable = true; } // files); }
  ];
  serverShape = host [
    {
      ravnix.shape = "server";
      ravnix.ask = lib.mapAttrs (_: lib.mkForce) ({ enable = true; } // files);
    }
  ];
  # The whole desktop, so that sway --validate reads the binding.
  desktop = nixos [
    self.nixosModules.desktop
    {
      ravnix.shape = "laptop";
      ravnix.ask = lib.mapAttrs (_: lib.mkForce) (
        {
          enable = true;
          key = "$mod+i";
        }
        // files
      );
    }
  ];

  user = (import ../../templates/default/me.nix).ravnix.user.username;
  homeOf = h: h.config.home-manager.users.${user};
  unitsOf = h: (homeOf h).systemd.user;
  askUnits =
    h:
    lib.concatMap
      (
        kind:
        map (name: "${name}.${kind}") (
          lib.filter (lib.hasPrefix "ask") (lib.attrNames (unitsOf h)."${kind}s")
        )
      )
      [
        "service"
        "socket"
        "timer"
      ];
  refusals =
    h:
    map (a: a.message) (
      lib.filter (a: !a.assertion && lib.hasInfix "ravnix.ask" a.message) h.config.assertions
    );
  has = name: h: h.config.environment.etc ? ${name};
  etcName = "xdg/ravnix/ask.json";
  jsonFile = h: h.config.environment.etc.${etcName}.source;
  json =
    h: builtins.fromJSON (builtins.unsafeDiscardStringContext h.config.environment.etc.${etcName}.text);
  packaged = h: lib.any (p: lib.getName p == "ask") (homeOf h).home.packages;
  keyFile = "sway/config.d/60-ask.conf";

  one = value: lib.concatStringsSep "\n" (map toString (lib.toList value));
  commandOf = h: unit: one (unitsOf h).services.${unit}.Service.ExecStart;
  proxyd = h: "${h.config.systemd.package}/lib/systemd/systemd-socket-proxyd";
  llama = h: "${h.pkgs.llama-cpp-vulkan}/bin/llama-server";
  command = args: lib.concatMapStringsSep " " (a: ''"${a}"'') args;
  discard = builtins.unsafeDiscardStringContext;

  expect =
    what: got: wanted:
    lib.optional (got != wanted) "${what}: ${builtins.toJSON got}, not ${builtins.toJSON wanted}";

  serverUnits =
    h:
    {
      name,
      port,
      behind,
      idle,
      args,
      ahead ? [ ],
    }:
    let
      socket = (unitsOf h).sockets."ask-${name}";
      proxy = (unitsOf h).services."ask-${name}";
      model = (unitsOf h).services."ask-${name}-server";
      post = discard (one model.Service.ExecStartPost);
    in
    expect "${name}: the socket listens" (lib.toList socket.Socket.ListenStream) [ "127.0.0.1:${port}" ]
    ++ expect "${name}: the socket is wanted by" socket.Install.WantedBy [ "sockets.target" ]
    ++ expect "${name}: the proxy's command" (discard (commandOf h "ask-${name}")) (
      discard (command [
        (proxyd h)
        "--exit-idle-time=${idle}"
        "127.0.0.1:${behind}"
      ])
    )
    ++ expect "${name}: the proxy requires" (lib.toList proxy.Unit.Requires) [
      "ask-${name}-server.service"
    ]
    ++ expect "${name}: the proxy comes after" (lib.toList proxy.Unit.After) [
      "ask-${name}-server.service"
    ]
    ++ lib.optional (proxy ? Install) "${name}: the proxy starts without a request"
    ++ expect "${name}: the server's command" (discard (commandOf h "ask-${name}-server")) (
      discard (command args)
    )
    ++ expect "${name}: the server stops when unneeded" model.Unit.StopWhenUnneeded true
    ++ expect "${name}: the server's time to load" model.Service.TimeoutStartSec 120
    ++ expect "${name}: a failed start drops what waits" socket.Socket.FlushPending true
    ++ expect "${name}: the proxy ends with its server" (lib.toList proxy.Unit.BindsTo) [
      "ask-${name}-server.service"
    ]
    ++ expect "${name}: the proxy has no start limit" (proxy.Unit.StartLimitIntervalSec or null) 0
    ++ lib.optional (
      !lib.hasSuffix (discard " ${command ([ behind ] ++ ahead)}") post
    ) "${name}: ExecStartPost does not wait for port ${behind}, or reads the wrong file: ${post}"
    ++ lib.optional (model ? Install) "${name}: the server starts without a request"
    ++ lib.optional (model.Service ? Restart) "${name}: the server restarts by itself"
    ++ expect "${name}: the sandbox" (builtins.intersectAttrs sandbox model.Service) sandbox;

  own = port: [
    "--host"
    "127.0.0.1"
    "--port"
    port
    "--offline"
    "--no-ui"
    "--no-slots"
    "--cors-origins"
    "localhost"
  ];

  # The sandbox of the servers. It has no PrivateDevices: they need the graphics
  # card.
  sandbox = {
    NoNewPrivileges = true;
    PrivateTmp = true;
    ProtectSystem = "strict";
    ProtectHome = "read-only";
    InaccessiblePaths = "%t";
    RestrictAddressFamilies = "AF_INET AF_INET6 AF_UNIX";
    RestrictNamespaces = true;
    RestrictSUIDSGID = true;
    LockPersonality = true;
    SystemCallArchitectures = "native";
    UMask = "0077";
    CacheDirectory = "ask";
    CacheDirectoryMode = "0700";
    Environment = [
      "MESA_SHADER_CACHE_DIR=%C/ask"
      "__GL_SHADER_DISK_CACHE_PATH=%C/ask"
    ];
  };

  failures =
    # Off: nothing.
    expect "units without enable" (askUnits off) [ ]
    ++ lib.optional (has etcName off) "ask.json is written without enable"
    ++ lib.optional (packaged off) "ask is installed without enable"
    ++ lib.optional ((homeOf off).xdg.configFile ? ${keyFile}) "the key is bound without enable"
    ++ expect "refusals without enable" (refusals off) [ ]
    ++ expect "ravnix.ask.idle by default" off.config.ravnix.ask.idle "10min"
    ++ expect "ravnix.ask.key by default" off.config.ravnix.ask.key null
    ++ expect "ravnix.ask.think by default" off.config.ravnix.ask.think false

    # On.
    ++ expect "refusals of a whole host" (refusals plain) [ ]
    ++ lib.optional (!packaged plain) "ask is not installed"
    ++ expect "the units" (lib.sort lib.lessThan (askUnits plain)) [
      "ask-embed-server.service"
      "ask-embed.service"
      "ask-embed.socket"
      "ask-index.service"
      "ask-index.timer"
      "ask-model-server.service"
      "ask-model.service"
      "ask-model.socket"
    ]
    ++ serverUnits plain {
      name = "model";
      port = "8099";
      behind = "18099";
      idle = "10min";
      args = [
        (llama plain)
        "-m"
        "/home/alice/.local/share/ask/a model 100%%.gguf"
        "--reasoning-format"
        "deepseek"
      ]
      ++ own "18099";
    }
    ++ serverUnits plain {
      name = "embed";
      port = "8081";
      behind = "18081";
      idle = "10min";
      args = [
        (llama plain)
        "-m"
        files.embed.file
        "--embedding"
        "--alias"
        "embed-1"
      ]
      ++ own "18081";
    }
    # The user's arguments come before the module's, so that none of them can
    # move a server off the loopback.
    ++ serverUnits set {
      name = "model";
      port = "8099";
      behind = "18099";
      idle = "3s";
      ahead = [ "/home/alice/.local/share/ask/a model 100%%.gguf" ];
      args = [
        (llama set)
        "-m"
        "/home/alice/.local/share/ask/a model 100%%.gguf"
        "-ot"
        "a$$b c"
        "--reasoning-format"
        "deepseek"
      ]
      ++ own "18099";
    }
    ++ serverUnits set {
      name = "embed";
      port = "8081";
      behind = "18081";
      idle = "3s";
      args = [
        (llama set)
        "-m"
        files.embed.file
        "--pooling"
        "last"
        "--embedding"
        "--alias"
        "embed-1"
      ]
      ++ own "18081";
    }

    ++ serverUnits other {
      name = "model";
      port = "8099";
      behind = "18099";
      idle = "10min";
      ahead = [ "/home/alice/.local/share/ask/a model 100%%.gguf" ];
      args = [
        "/bin/other server"
        "--port=18099"
      ];
    }
    ++ expect "the embedding server beside another server" (commandOf other "ask-embed-server") (
      commandOf plain "ask-embed-server"
    )

    # The index.
    ++
      expect "the index only on mains power" (unitsOf plain).services.ask-index.Unit.ConditionACPower
        true
    ++ expect "the index is one run" (unitsOf plain).services.ask-index.Service.Type "oneshot"
    ++ lib.optional (
      !lib.hasSuffix ''"refresh" "--index-only"'' (discard (commandOf plain "ask-index"))
    ) "the index does not refresh the index alone: ${commandOf plain "ask-index"}"
    ++ lib.optional (
      !lib.hasPrefix (discard ''"${lib.getExe plain.pkgs.ravnix.ravnix-wiki}" "--vault" "/home/alice/notes" "--search" "'') (
        discard (commandOf plain "ask-index")
      )
    ) "the index does not run ravnix-wiki on the vault: ${commandOf plain "ask-index"}"
    ++ expect "the index's times" (lib.toList (unitsOf plain).timers.ask-index.Timer.OnCalendar) [
      "*:0/15"
    ]
    ++ expect "the index's timer is wanted by" (unitsOf plain).timers.ask-index.Install.WantedBy [
      "timers.target"
    ]

    # ask.json.
    ++ lib.optional (!has etcName plain) "no /etc/${etcName}"
    ++ lib.optionals (has etcName plain) (
      expect "the keys of ask.json" (lib.attrNames (json plain)) [
        "modelUrl"
        "open"
        "search"
        "searx"
        "think"
        "vault"
        "wiki"
      ]
      ++ expect "think off" (json plain).think false
      ++ expect "think on" (json set).think true
      ++ expect "wiki" (json plain).wiki (discard (lib.getExe plain.pkgs.ravnix.ravnix-wiki))
      ++ expect "vault" (json plain).vault "/home/alice/notes"
      ++ expect "modelUrl" (json plain).modelUrl "http://127.0.0.1:8099"
      ++ expect "searx without a SearXNG" (json plain).searx null
      ++ expect "searx with one" (json searched).searx (discard (lib.getExe searched.pkgs.ravnix.searx))
      ++ expect "open" (json plain).open (discard "${plain.pkgs.xdg-utils}/bin/xdg-open")
      ++ lib.optional (
        !lib.hasInfix (json plain).search (discard (commandOf plain "ask-index"))
      ) "ask and the index do not read the same search file"
    )

    # The key.
    ++ lib.optional (
      (homeOf plain).xdg.configFile ? ${keyFile}
    ) "a key is bound while ravnix.ask.key is null"
    ++ expect "the binding" (((homeOf set).xdg.configFile.${keyFile} or { }).text or null
    ) "bindsym $mod+i exec ghostty-float -e ask\n"

    # What is refused.
    ++ expect "refusals without files" (lib.length (refusals noFiles)) 2
    ++ expect "refusals without the model's file" (lib.length (refusals noModel)) 1
    ++ expect "refusals without a vault" (lib.length (refusals noVault)) 1
    ++ expect "refusals on the server" (lib.length (refusals server)) 1
    ++ expect "refusals of the server shape with the desktop module" (lib.length (
      refusals serverShape
    )) 1
    ++
      lib.concatMap
        (
          value:
          lib.optional
            (builtins.tryEval (
              builtins.deepSeq (host [ { ravnix.ask = lib.mapAttrs (_: lib.mkForce) value; } ]).config.ravnix.ask
                true
            )).success
            "accepted: ${lib.generators.toPretty { multiline = false; } value}"
        )
        [
          { embed.file = "models/embed.gguf"; }
          { model.args = "-ngl 99"; }
          { model.command = [ "/bin/server" ]; }
          # Two servers, which would else become one command line.
          {
            model = lib.mkMerge [
              { command = _: [ "/bin/one" ]; }
              { command = _: [ "/bin/two" ]; }
            ];
          }
          { idle = "soon"; }
          { idle = "0"; }
          { key = "$mod+i exec rm"; }
          { key = "$mod+i\nexec rm"; }
        ];

  expectedSearch =
    h: also: records:
    pkgs.writeText "expected-search.json" (
      discard (
        builtins.toJSON {
          qmd = lib.getExe h.pkgs.ravnix.qmd;
          check = "vault-check";
          embed = "http://127.0.0.1:8081/v1#embed-1";
          rerank = null;
          expand = null;
          inherit also records;
          raw = null;
          modelUrl = null;
          model = null;
        }
      )
    );
in
pkgs.runCommand "desktop-ask-module"
  {
    nativeBuildInputs = [ pkgs.jq ];
  }
  ''
    status=0
    ${lib.optionalString (failures != [ ]) ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      status=1
    ''}

    # The search file: the embedding server on the loopback, no conversations
    # and no model, and the folders of ravnix.wiki.search.
    diff <(jq -S . "$(jq -r .search ${jsonFile plain})") <(jq -S . ${expectedSearch plain [ ] [ ]}) \
      || { echo "the search file differs" >&2; status=1; }
    diff <(jq -S . "$(jq -r .search ${jsonFile searched})") \
      <(jq -S . ${expectedSearch searched [ "Ideas" ] [ "Sessions" ]}) \
      || { echo "the search file has not the folders of ravnix.wiki.search" >&2; status=1; }

    # sway --validate has read the config with the binding in it.
    test -s ${(homeOf desktop).xdg.configFile."sway/config".source} || status=1

    [ $status = 0 ] || exit 1
    touch $out
  ''
