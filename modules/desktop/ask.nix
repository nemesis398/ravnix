# ask, the offline helper (tools/ask): what it needs around it on the laptop.
# The program holds no server logic; it talks to two ports on the loopback and
# to ravnix-wiki, and reads where they are from /etc/xdg/ravnix/ask.json.
# Nothing is there until ravnix.ask.enable says so (modules/options/ask.nix).
#
# The units of the user, for each of the two models (model on 8099, the
# embedding model on 8081):
#
#   ask-model.socket          listens, so nothing runs until something asks
#   ask-model.service         systemd-socket-proxyd in front of the server;
#                             it exits after ravnix.ask.idle without a request
#   ask-model-server.service  llama-server, or ravnix.ask.model.command, on
#                             18099; it starts with the proxy
#                             and stops when no unit needs it any more, so the
#                             proxy's exit frees the memory
#
# ExecStartPost holds the proxy back until the server answers /health, so the
# first request waits for the model to load and gets its answer.
#
# A server can fail: the graphics card is full, the file is gone, it is killed.
# FlushPending= on the socket then closes the connections that wait in it, so
# the caller has its error at once, nothing is started again until something
# asks, and the reason is in the journal of the server's unit. Without it a
# waiting connection starts the server over and over until systemd fails the
# socket for good. BindsTo= stops a proxy whose server died under it, which
# would otherwise answer from a dead port until the idle time was over. The
# proxy has no start limit, because a proxy that hits one takes its socket down
# with it.
#
# Who may use a server: every program of this machine, and no web page. A page
# in the user's browser can send requests to the loopback too, and by default
# llama-server answers it. --cors-origins localhost refuses each request that
# names another origin or another host, and --no-slots shows nobody what the
# server works on. There is no key: qmd takes one from its environment alone,
# where other programs of the user could read it.
#
# A server reads model files from strangers in C++, so it runs in a sandbox: it
# writes its cache, a /tmp of its own and /dev/shm, and no other file. The
# directory with the sockets of the user's session is out of its reach, since
# anyone who gets to systemd or D-Bus there starts a unit without a sandbox.
# What the sandbox leaves out:
#   PrivateDevices, MemoryDenyWriteExecute  the driver of the graphics card
#                                           needs its devices and makes code
#   ProtectHome=tmpfs, ProcSubset=pid       the user's arguments may name files
#                                           in the home; the driver reads /proc
#   IPAddressDeny, DeviceAllow              have no effect in a user's unit
#   ProtectKernel*, ProtectClock            guard what a user may not touch
#                                           anyway
#   SystemCallFilter                        the driver's calls change with its
#                                           version
#
# The index: ask-index.timer has ravnix-wiki refresh the laptop's own search
# index every 15 minutes on mains power, with --index-only, so nothing is
# written into the vault. Its search file holds the embedding server above and
# neither a model nor the conversations.
{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  os = config;
  cfg = os.ravnix.ask;
  vault = os.ravnix.link.vault;
  systemd = os.systemd.package;
  command = utils.escapeSystemdExecArgs;

  # The index keeps the embeddings of one model under its name, so the name is
  # the file's: another file is another model.
  embedName = lib.strings.sanitizeDerivationName (
    lib.removeSuffix ".gguf" (baseNameOf (toString cfg.embed.file))
  );

  # The socket's port is the one ask and qmd know; the server's is behind it.
  servers = {
    model = {
      what = "the model that answers ask";
      port = 8099;
      behind = 18099;
      inherit (cfg.model)
        file
        args
        readAhead
        command
        ;
      # Thoughts come in a field of their own, whatever args says: ask neither
      # prints nor keeps them.
      own = [
        "--reasoning-format"
        "deepseek"
      ];
    };
    embed = {
      what = "the embedding model of ask";
      port = 8081;
      behind = 18081;
      inherit (cfg.embed) file args readAhead;
      command = null;
      own = [
        "--embedding"
        "--alias"
        embedName
      ];
    };
  };

  searchUrl = "http://127.0.0.1:${toString servers.embed.port}/v1#${embedName}";

  # Until the server answers, or until it has ended. It prints nothing but that
  # the file is missing, so the last error in the unit's journal stays the
  # server's own.
  # With a file as its second argument it reads that file meanwhile, in eight
  # parts at once, so the server finds it in memory instead of fetching it from
  # the disk page by page.
  waitForHealth = pkgs.writeShellScript "ask-wait-for-server" ''
    if [ -n "''${2:-}" ]; then
      size=$(${pkgs.coreutils}/bin/stat -c %s -- "$2" 2>/dev/null) || {
        echo "error: the model $2 is not there" >&2
        exit 1
      }
      part=$((size / 8 / 1048576 + 1))
      for i in 0 1 2 3 4 5 6 7; do
        ${pkgs.coreutils}/bin/dd if="$2" of=/dev/null bs=1M skip=$((i * part)) count=$part status=none &
      done
    fi
    while kill -0 "$MAINPID" 2>/dev/null; do
      ${lib.getExe pkgs.curl} -fs --noproxy '*' --max-time 2 -o /dev/null "http://127.0.0.1:$1/health" && exit 0
      ${pkgs.coreutils}/bin/sleep 0.2
    done
    exit 1
  '';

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
    # The shaders the driver compiles, which would else be compiled at each start.
    CacheDirectory = "ask";
    CacheDirectoryMode = "0700";
    Environment = [
      "MESA_SHADER_CACHE_DIR=%C/ask"
      "__GL_SHADER_DISK_CACHE_PATH=%C/ask"
    ];
  };

  units = name: s: {
    sockets."ask-${name}" = {
      Unit.Description = "Socket of ${s.what}";
      Socket = {
        ListenStream = "127.0.0.1:${toString s.port}";
        FlushPending = true;
      };
      Install.WantedBy = [ "sockets.target" ];
    };

    services."ask-${name}" = {
      Unit = {
        Description = "Proxy to ${s.what}";
        StartLimitIntervalSec = 0;
        Requires = [ "ask-${name}-server.service" ];
        BindsTo = [ "ask-${name}-server.service" ];
        After = [ "ask-${name}-server.service" ];
      };
      Service.ExecStart = command [
        "${systemd}/lib/systemd/systemd-socket-proxyd"
        "--exit-idle-time=${cfg.idle}"
        "127.0.0.1:${toString s.behind}"
      ];
    };

    services."ask-${name}-server" = {
      Unit = {
        Description = "Server of ${s.what}";
        StopWhenUnneeded = true;
      };
      Service = {
        # The module's arguments come last and win over the user's, so the
        # server cannot be moved off the loopback. A command of the user's own
        # (ravnix.ask.model.command) has to see to that itself.
        ExecStart = command (
          if s.command != null then
            s.command (toString s.behind)
          else
            [
              (lib.getExe' pkgs.llama-cpp-vulkan "llama-server")
              "-m"
              (toString s.file)
            ]
            ++ s.args
            ++ s.own
            ++ [
              "--host"
              "127.0.0.1"
              "--port"
              (toString s.behind)
              "--offline"
              "--no-ui"
              "--no-slots"
              "--cors-origins"
              "localhost"
            ]
        );
        ExecStartPost = command (
          [
            "${waitForHealth}"
            (toString s.behind)
          ]
          ++ lib.optional s.readAhead (toString s.file)
        );
        TimeoutStartSec = 120;
      }
      // sandbox;
    };
  };

  # tools/ravnix-wiki/search.odin reads this file.
  searchFile = pkgs.writeText "ask-search.json" (
    builtins.toJSON {
      qmd = lib.getExe pkgs.ravnix.qmd;
      # Named, and not run: the index alone is refreshed.
      check = "vault-check";
      embed = searchUrl;
      rerank = null;
      expand = null;
      inherit (os.ravnix.wiki.search) also records;
      raw = null;
      modelUrl = null;
      model = null;
    }
  );

  searxng = os.ravnix.claude.skillValues.web.searxngUrl or "";

  # tools/ask/config.odin reads this file.
  askFile = builtins.toJSON {
    wiki = lib.getExe pkgs.ravnix.ravnix-wiki;
    search = "${searchFile}";
    vault = toString vault;
    modelUrl = "http://127.0.0.1:${toString servers.model.port}";
    searx = if searxng == "" then null else lib.getExe pkgs.ravnix.searx;
    open = lib.getExe' pkgs.xdg-utils "xdg-open";
    inherit (cfg) think;
  };

  index = {
    services.ask-index = {
      Unit = {
        Description = "Refresh ask's search index of the notes vault";
        ConditionACPower = true;
        After = [ "ask-embed.socket" ];
        # A switch must not start a run by restarting the unit.
        X-SwitchMethod = "keep-old";
      };
      Service = {
        Type = "oneshot";
        ExecStart = command [
          (lib.getExe pkgs.ravnix.ravnix-wiki)
          "--vault"
          (toString vault)
          "--search"
          "${searchFile}"
          "refresh"
          "--index-only"
        ];
        # The first run embeds every note: half an hour. ravnix-wiki gives up
        # before this does, and the next run goes on where it stopped.
        TimeoutStartSec = "45min";
      };
    };
    timers.ask-index = {
      Unit.Description = "Refresh ask's search index every 15 minutes";
      Timer.OnCalendar = "*:0/15";
      Install.WantedBy = [ "timers.target" ];
    };
  };
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.embed.file != null;
        message = "ravnix.ask.enable needs the embedding model: set ravnix.ask.embed.file, or leave ravnix.ask.enable off.";
      }
      {
        assertion = cfg.model.file != null;
        message = "ravnix.ask.enable needs the model that answers: set ravnix.ask.model.file, or leave ravnix.ask.enable off.";
      }
      {
        assertion = vault != null;
        message = "ravnix.ask.enable needs the vault: set ravnix.link.vault, or leave ravnix.ask.enable off.";
      }
    ];

    environment.etc."xdg/ravnix/ask.json".text = askFile;

    home-manager.sharedModules = [
      (
        { lib, pkgs, ... }:
        {
          home.packages = [ pkgs.ravnix.ask ];
          systemd.user = lib.mkMerge (lib.mapAttrsToList units servers ++ [ index ]);
          xdg.configFile = lib.mkIf (cfg.key != null) {
            "sway/config.d/60-ask.conf".text = ''
              bindsym ${cfg.key} exec ghostty-float -e ask
            '';
          };
        }
      )
    ];
  };
}
