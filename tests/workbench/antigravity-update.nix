# The Antigravity update timer (Task 2.7) in three VMs: muninn, the server
# shape, which bumps the pin file, builds, switches, commits and pushes;
# huginn, which follows the pins it pushed; and forge, which stands in for
# Forgejo and for Google's two release manifests. Nothing reaches the
# network.
#
# The pin file is the one in the private flake (antigravity-pins.json at the
# flake root), holding both pins. The fake private flake builds a derivation
# whose version is the pair of pins, and whose switch-to-configuration writes
# down what it was asked to switch to. The vault and rbw are real, as in
# workbench-rbw: the write token is muninn's, the read token huginn's, and
# the commit is signed with the vault's SSH key through rbw's agent.
#
# What is checked: the timers' times (06:30 and 18:30, half an hour after Claude Code's, Persistent); running
# pins that are current do nothing; an unreachable manifest exits 75 and
# switches nothing; new pins are bumped into the fetched private flake's pin
# file, checked by root against the manifests it fetched itself, built with
# only the pin file replaced, switched, committed with a signature onto the
# remote's branch (the pin file alone) and pushed with the write token;
# huginn fetches with the read token, validates the pins against the
# manifests it fetches itself, builds and switches, pushing nothing; a
# tampered pin (a hash the manifest does not give) and a push that changed
# another file beside the pin file are refused and told once, with nothing
# switched; a locked vault waits quietly with the pending marker and the
# hourly retry gets through once unlocked.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  me = import ../../templates/default/me.nix;
  user = me.ravnix.user.username;
  # The test vault's password and signing key are the ones workbench-rbw's
  # other test uses; read here from that test rather than written twice.
  claudeTestLines = lib.splitString "\n" (builtins.readFile ./claude-update.nix);
  claudeTestLiteral =
    prefix:
    let
      line = lib.findFirst (l: lib.hasPrefix prefix l) (throw "no line starting ${prefix} in claude-update.nix") claudeTestLines;
    in
    builtins.head (builtins.match ".* = \"(.*)\";" line);
  password = claudeTestLiteral "  password = ";
  writeToken = "stub-write-token-0123456789";
  readToken = "stub-read-token-9876543210";
  forgeUser = "alice-admin";
  writeItem = "Forge - API token (private, write)";
  readItem = "Forge - API token (private, read)";
  remote = "https://forge/${user}/private.git";
  cliManifest = "https://forge/antigravity/cli.json";
  appManifest = "https://forge/antigravity/app.yml";
  # The public half of make-vault.py's key from the seed "signing", as in
  # workbench-rbw; it is the one the test vault's signing item holds.
  signingKey = claudeTestLiteral "  signingKey = ";

  vault =
    items:
    import ./rbw/vault.nix {
      inherit pkgs;
      spec = {
        email = me.ravnix.secrets.rbwEmail;
        inherit password items;
        iterations = 5000;
      };
    };
  muninnVault = vault [
    {
      name = writeItem;
      login = {
        username = forgeUser;
        password = writeToken;
      };
    }
    {
      name = "SSH - signing";
      ssh = "signing";
    }
  ];
  huginnVault = vault [
    {
      name = readItem;
      login = {
        username = forgeUser;
        password = readToken;
      };
    }
  ];

  pinentryStub = pkgs.writeShellApplication {
    name = "pinentry-stub";
    text = ''
      echo "OK stub"
      while IFS= read -r line; do
        case $line in
          GETPIN*) printf 'D %s\nOK\n' ${lib.escapeShellArg password} ;;
          BYE*) echo OK; exit 0 ;;
          *) echo OK ;;
        esac
      done
    '';
  };

  notifyStub = pkgs.writeShellScript "ravnix-notify-stub" ''
    printf '%s\t%s\n' "$2" "$4" >>"$HOME/notify.log"
  '';

  cert = pkgs.runCommand "forge-cert" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir $out
    openssl req -x509 -newkey rsa:2048 -nodes -days 36500 -subj /CN=forge \
      -addext subjectAltName=DNS:forge -keyout $out/key.pem -out $out/cert.pem 2>/dev/null
  '';

  forgeServer = pkgs.writeText "forge.py" ''
    import base64, http.server, os, ssl, subprocess


    def basic(token):
        return "Basic " + base64.b64encode(("${forgeUser}:" + token).encode()).decode()


    TOKENS = {basic("${writeToken}"): "write", basic("${readToken}"): "read"}

    class H(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def record(self, access, status):
            with open("/var/log/forge.log", "a") as f:
                f.write("%s %s %s %d\n" % (access, self.command, self.path, status))

        def reply(self, status, body=b"", headers=()):
            self.send_response(status)
            for k, v in headers:
                self.send_header(k, v)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def body(self):
            if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
                out = b""
                while True:
                    size = int(self.rfile.readline().strip(), 16)
                    if size == 0:
                        self.rfile.readline()
                        return out
                    out += self.rfile.read(size)
                    self.rfile.readline()
            n = int(self.headers.get("Content-Length") or 0)
            return self.rfile.read(n) if n else b""

        def handle_any(self):
            path, _, query = self.path.partition("?")
            if path.startswith("/antigravity/"):
                f = "/srv/antigravity/" + path[len("/antigravity/"):]
                if ".." in path or not os.path.isfile(f):
                    self.record("manifest", 404)
                    return self.reply(404)
                self.record("manifest", 200)
                with open(f, "rb") as fh:
                    return self.reply(200, fh.read())
            auth = self.headers.get("Authorization")
            access = TOKENS.get(auth, "none" if auth is None else "bad")
            push = "receive-pack" in self.path
            if path.startswith("/${user}/private.git/"):
                if access in ("none", "bad"):
                    self.record(access, 401)
                    return self.reply(401, headers=[("WWW-Authenticate", 'Basic realm="forge"')])
                if push and access != "write":
                    self.record(access, 403)
                    return self.reply(403)
            else:
                self.record(access, 404)
                return self.reply(404)
            data = self.body()
            env = {
                "GIT_PROJECT_ROOT": "/srv/git",
                "GIT_HTTP_EXPORT_ALL": "1",
                "PATH_INFO": path,
                "QUERY_STRING": query,
                "REQUEST_METHOD": self.command,
                "CONTENT_TYPE": self.headers.get("Content-Type", ""),
                "CONTENT_LENGTH": str(len(data)),
                "HTTP_CONTENT_ENCODING": self.headers.get("Content-Encoding", ""),
                "GIT_PROTOCOL": self.headers.get("Git-Protocol", ""),
                "REMOTE_USER": "${user}",
                "REMOTE_ADDR": self.client_address[0],
                "PATH": os.environ["PATH"],
            }
            p = subprocess.run(["git", "http-backend"], input=data, env=env, capture_output=True)
            sep = b"\r\n\r\n" if b"\r\n\r\n" in p.stdout else b"\n\n"
            head, _, out = p.stdout.partition(sep)
            status, headers = 200, []
            for line in head.decode().splitlines():
                k, _, v = line.partition(":")
                if k.lower() == "status":
                    status = int(v.split()[0])
                elif k:
                    headers.append((k, v.strip()))
            self.record(access, status)
            self.reply(status, out, headers)

        do_GET = handle_any
        do_POST = handle_any

    s = http.server.ThreadingHTTPServer(("0.0.0.0", 443), H)
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    c.load_cert_chain("${cert}/cert.pem", "${cert}/key.pem")
    s.socket = c.wrap_socket(s.socket, server_side=True)
    s.serve_forever()
  '';

  sh = "${pkgs.bash}/bin/bash";
  bin = "${pkgs.coreutils}/bin";
  # The private flake: it holds the Antigravity pin file, and its hosts are
  # derivations whose switch-to-configuration writes down what they were
  # asked to switch to. Their closure carries store paths named like the
  # Antigravity packages of the pin file, so root's closure check sees the
  # version the build actually has.
  # Every builder ends with bash's own `exit`, as claude-update.nix explains.
  fakePrivate = pkgs.writeTextDir "flake.nix" ''
    {
      outputs = { self }:
        let
          pins = builtins.fromJSON (builtins.readFile ./antigravity-pins.json);
          cliVersion = if builtins.pathExists ./wrong-cli then "0.0.0" else pins.cli.version;
          appVersion = if builtins.pathExists ./wrong-app then "0.0.0" else pins.app.version;
          cli = builtins.derivation {
            name = "antigravity-cli-''${cliVersion}";
            system = "x86_64-linux";
            builder = "${sh}";
            args = [ "-c" "${bin}/mkdir -p $out && exit" ];
          };
          app = builtins.derivation {
            name = "antigravity-app-''${appVersion}";
            system = "x86_64-linux";
            builder = "${sh}";
            args = [ "-c" "${bin}/mkdir -p $out && exit" ];
          };
          host = name:
            let
              refs = if name == "huginn" then "''${cli} ''${app}" else "''${cli}";
            in {
              config.system.build.toplevel = builtins.derivation {
                name = "fake-system-''${name}";
                system = "x86_64-linux";
                builder = "${sh}";
                line = "''${name} ''${pins.cli.version} ''${pins.app.version} ''${pins.cli.sha512} ''${pins.app.sha512}";
                refs = refs;
                args = [ "-c" '''
                  ${bin}/mkdir -p $out/bin
                  printf '%s\n' "$refs" > $out/packages
                  printf '#!${sh}\necho "%s $1 %s" >> /var/lib/fake-switch.log\n' "$line" "$out" > $out/bin/switch-to-configuration
                  ${bin}/chmod +x $out/bin/switch-to-configuration && exit
                ''' ];
              };
            };
        in {
          nixosConfigurations.muninn = host "muninn";
          nixosConfigurations.huginn = host "huginn";
        };
    }
  '';

  updateHost =
    { tokenUrl, tokenItem }:
    { pkgs, ... }:
    {
      warnings = lib.mkForce [ ];
      users.users.root.hashedPasswordFile = lib.mkForce null;
      ravnix.editor.languages = lib.mkForce [ "nix" ];
      ravnix.user.signingKey = lib.mkForce "${signingKey} ${me.ravnix.user.email}";
      ravnix.secrets.gitTokens = lib.mkForce [
        {
          url = tokenUrl;
          username = forgeUser;
          item = tokenItem;
        }
      ];
      ravnix.claudeUpdate = {
        enable = true;
        flake = "/var/lib/ravnix-test/deployed";
        inherit remote;
        runningVersion = "2.1.0";
        overrideInputs = lib.mkForce { };
        notify = "${notifyStub}";
      };
      ravnix.antigravity = {
        enable = true;
        pins = "/var/lib/ravnix-test/deployed/antigravity-pins.json";
      };
      ravnix.antigravityUpdate = {
        enable = true;
        inherit cliManifest appManifest;
        notify = "${notifyStub}";
      };
      security.pki.certificateFiles = [ "${cert}/cert.pem" ];
      nix.settings = {
        sandbox = false;
        substituters = lib.mkForce [ ];
        experimental-features = [
          "nix-command"
          "flakes"
        ];
      };
      system.extraDependencies = [
        pkgs.bash
        pkgs.coreutils
      ];
      environment.systemPackages = [
        pkgs.git
        pkgs.jq
        pkgs.util-linux
      ];
      home-manager.users.${user} = {
        # The pin file lives in the test's deployed flake, written at run
        # time, so the home module must not read it at evaluation; the
        # update builds the real packages from its own copy.
        ravnix.antigravity.package = lib.mkForce pkgs.coreutils;
        ravnix.rbw.pinentry = pinentryStub;
        systemd.user.timers = lib.genAttrs [ "nextcloud-sync" "vdirsyncer" ] (_: {
          Timer = {
            OnCalendar = lib.mkForce "2099-01-01 00:00:00";
            OnBootSec = lib.mkForce "1y";
          };
        });
      };
      virtualisation = {
        cores = 2;
        diskSize = 4096;
      };
      system.stateVersion = "26.05";
    };
in
pkgs.testers.runNixOSTest {
  name = "workbench-antigravity-update";

  node.pkgs = lib.mkForce (pkgs.extend self.overlays.default);

  nodes.forge =
    { pkgs, ... }:
    {
      networking.firewall.allowedTCPPorts = [ 443 ];
      systemd.services.forge = {
        wantedBy = [ "multi-user.target" ];
        path = [ pkgs.git ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${forgeServer}";
      };
      environment.systemPackages = [ pkgs.git ];
      virtualisation.memorySize = 768;
      system.stateVersion = "26.05";
    };

  nodes.muninn =
    { ... }:
    {
      imports = [
        self.nixosModules.server
        ../../templates/default/me.nix
        (updateHost {
          tokenUrl = remote;
          tokenItem = writeItem;
        })
      ];
      virtualisation.memorySize = 2048;
    };

  nodes.huginn =
    { ... }:
    {
      imports = [
        self.nixosModules.common
        (import ../../modules/workbench/claude-update.nix { inherit self; })
        (import ../../modules/workbench/antigravity-update.nix { inherit self; })
        ../../templates/default/me.nix
        (updateHost {
          tokenUrl = remote;
          tokenItem = readItem;
        })
      ];
      ravnix.shape = "laptop";
      users.users.${user}.linger = true;
      virtualisation.memorySize = 1536;
    };

  testScript = ''
    import json
    import shlex

    USER = "${user}"
    STATE = "/home/" + USER + "/.local/state/ravnix/antigravity-update"
    PRIVATE = "/srv/git/" + USER + "/private.git"
    PINS_FILE = "antigravity-pins.json"
    CLI_PREFIX = "https://storage.googleapis.com/antigravity-public/"
    CLI_URL = CLI_PREFIX + "antigravity-cli/1.5.32/linux_amd64.tar.gz"
    APP_URL = CLI_PREFIX + "antigravity-hub/2.39.0-1/linux-x64/Antigravity.deb"


    def as_user(machine, cmd, check=True):
        script = "su - " + USER + " -c " + shlex.quote("export XDG_RUNTIME_DIR=/run/user/$(id -u); " + cmd)
        return machine.succeed(script) if check else machine.execute(script)


    def unlock(machine, vault):
        machine.wait_for_unit("multi-user.target")
        machine.wait_for_unit("home-manager-" + USER + ".service")
        uid = machine.succeed("id -u " + USER).strip()
        machine.wait_for_unit("user@" + uid + ".service")
        machine.wait_for_unit("rbw-agent.service", USER)
        config = json.loads(as_user(machine, "rbw config show"))
        path = as_user(machine, "bash -ic _ravnix_rbw_db 2>/dev/null").strip()
        assert path.endswith(":" + config["email"] + ".json"), path
        as_user(machine, "mkdir -p " + shlex.quote(path.rsplit("/", 1)[0]) + " && install -m 600 " + vault + "/db.json " + shlex.quote(path))
        out = as_user(machine, "script -qec " + shlex.quote("bash -ic ai-unlock") + " /dev/null")
        assert "unlocked" in out, out
        as_user(machine, "rbw unlocked")


    def pins_json(cli_version="1.5.31", cli_url="", cli_sha="", app_version="2.38.0", app_url="", app_sha=""):
        cli_url = cli_url or (CLI_PREFIX + "antigravity-cli/" + cli_version + "/linux_amd64.tar.gz")
        cli_sha = cli_sha or ("cli-sha-" + cli_version)
        app_url = app_url or (CLI_PREFIX + "antigravity-hub/" + app_version + "-1/linux-x64/Antigravity.deb")
        app_sha = app_sha or ("app-sha-" + app_version)
        return {"cli": {"version": cli_version, "url": cli_url, "sha512": cli_sha},
                "app": {"version": app_version, "url": app_url, "sha512": app_sha}}


    def manifests(cli_version, cli_sha, app_version, app_sha):
        cli_url = CLI_PREFIX + "antigravity-cli/" + cli_version + "/linux_amd64.tar.gz"
        app_url = CLI_PREFIX + "antigravity-hub/" + app_version + "-1/linux-x64/Antigravity.deb"
        cli = json.dumps({"version": cli_version, "url": cli_url, "sha512": cli_sha})
        yml = ("version: " + app_version + "\n"
               + "files:\n"
               + "  - url: " + CLI_PREFIX + "antigravity-hub/" + app_version + "-1/linux-x64/Antigravity.AppImage\n"
               + "    sha512: appimage-sha-" + app_version + "\n"
               + "    size: 237976693\n"
               + "  - url: " + app_url + "\n"
               + "    sha512: " + app_sha + "\n"
               + "    size: 197684508\n"
               + "path: Antigravity.AppImage\n")
        forge.succeed("mkdir -p /srv/antigravity && printf %s " + shlex.quote(cli) + " > /srv/antigravity/cli.json && printf %s " + shlex.quote(yml) + " > /srv/antigravity/app.yml")


    def head():
        return forge.succeed("git --git-dir=" + PRIVATE + " rev-parse main").strip()


    def switches(machine):
        return machine.succeed("cat /var/lib/fake-switch.log 2>/dev/null || true").splitlines()


    def notes(machine):
        return as_user(machine, "cat ~/notify.log 2>/dev/null || true")


    def wait_note(machine, text):
        machine.wait_until_succeeds("grep -qF " + shlex.quote(text) + " /home/" + USER + "/notify.log", timeout=180)


    def forge_log():
        return forge.succeed("cat /var/log/forge.log 2>/dev/null || true")


    def deploy(machine, pins):
        machine.succeed(
            "mkdir -p /var/lib/ravnix-test/deployed"
            + " && cp ${fakePrivate}/flake.nix /var/lib/ravnix-test/deployed/"
            + " && printf %s " + shlex.quote('{"nodes":{"root":{}},"root":"root","version":7}\n') + " > /var/lib/ravnix-test/deployed/flake.lock"
            + " && printf %s " + shlex.quote(json.dumps(pins, indent=2) + "\n") + " > /var/lib/ravnix-test/deployed/" + PINS_FILE
        )


    def set_deployed_pins(machine, pins):
        machine.succeed("printf %s " + shlex.quote(json.dumps(pins, indent=2) + "\n") + " > /var/lib/ravnix-test/deployed/" + PINS_FILE)


    def canonical_pins(pins):
        return json.dumps(pins, separators=(",", ":")) + "\n"


    def push_file_commit(pins, extra=None):
        # A commit pushed to the private flake's branch directly, as a
        # compromised agent or a stray edit could.
        forge.succeed(
            "cd /srv/work/private && git fetch -q origin && git reset -q --hard origin/main"
            + " && printf %s " + shlex.quote(canonical_pins(pins)) + " > " + PINS_FILE
            + ((" && printf '\\n# changed beside the pin file\\n' >> flake.nix") if extra else "")
            + " && git add -A && git commit -qm 'pins' && git push -q origin HEAD:main"
        )


    start_all()
    forge.wait_for_unit("forge.service")
    forge.wait_for_open_port(443)
    forge.succeed(
        "git config --global user.email forge@forge && git config --global user.name forge"
        + " && git config --global init.defaultBranch main"
        + " && mkdir -p /srv/git/" + USER + " /srv/work /srv/antigravity"
        + " && git init -q --bare " + PRIVATE
        + " && git -C " + PRIVATE + " config http.receivepack true"
        + " && git clone -q " + PRIVATE + " /srv/work/private"
        + " && cp ${fakePrivate}/flake.nix /srv/work/private/"
        + " && printf %s " + shlex.quote('{"nodes":{"root":{}},"root":"root","version":7}\n') + " > /srv/work/private/flake.lock"
        + " && printf %s " + shlex.quote(json.dumps(pins_json(), indent=2) + "\n") + " > /srv/work/private/" + PINS_FILE
        + " && cd /srv/work/private && git add -A && git commit -qm init && git push -q origin HEAD:main"
    )
    initial_pins = pins_json()
    manifests("1.5.31", "cli-sha-1.5.31", "2.38.0", "app-sha-2.38.0")

    unlock(muninn, "${muninnVault}")
    unlock(huginn, "${huginnVault}")
    deploy(muninn, initial_pins)
    deploy(huginn, initial_pins)
    base = head()
    forge.succeed(": > /var/log/forge.log")

    with subtest("both timers run staggered at 06:30 and 18:30 and are Persistent"):
        for m in (muninn, huginn):
            out = m.succeed("systemctl show ravnix-antigravity-update.timer -p TimersCalendar -p Persistent")
            assert "OnCalendar=*-*-* 06:30:00" in out and "OnCalendar=*-*-* 18:30:00" in out, out
            assert "Persistent=yes" in out, out
            m.succeed("systemctl is-active ravnix-antigravity-update.timer")
            out = m.succeed("systemctl show ravnix-claude-update.timer -p TimersCalendar -p Persistent")
            assert "OnCalendar=*-*-* 06:00:00" in out and "OnCalendar=*-*-* 18:00:00" in out, out
            assert "Persistent=yes" in out, out
            m.succeed("systemctl is-active ravnix-claude-update.timer")

    with subtest("running pins that are current do nothing"):
        muninn.succeed("systemctl start ravnix-antigravity-update.service")
        assert "private.git" not in forge_log(), forge_log()
        assert switches(muninn) == []
        assert head() == base
        muninn.succeed("journalctl -u ravnix-antigravity-update.service | grep -q 'nothing to do'")
        # Both manifests were fetched by root itself.
        assert "manifest GET /antigravity/cli.json 200" in forge_log(), forge_log()
        assert "manifest GET /antigravity/app.yml 200" in forge_log(), forge_log()

    with subtest("an unreachable manifest exits 75 and switches nothing"):
        manifests("1.5.32", "cli-sha-1.5.32", "2.39.0", "app-sha-2.39.0")
        forge.block()
        muninn.fail("systemctl start ravnix-antigravity-update.service")
        forge.unblock()
        assert muninn.succeed("systemctl show -p ExecMainStatus --value ravnix-antigravity-update.service").strip() == "75"
        muninn.succeed("journalctl -u ravnix-antigravity-update.service | grep -q 'cannot read the manifest'")
        assert "private.git" not in forge_log(), forge_log()
        assert switches(muninn) == []

    with subtest("new pins are bumped, built with only the pin file replaced, switched, committed and pushed"):
        new_pins = pins_json("1.5.32", CLI_URL, "cli-sha-1.5.32", "2.39.0", APP_URL, "app-sha-2.39.0")
        muninn.succeed("systemctl start ravnix-antigravity-update.service")
        wait_note(muninn, "muninn runs Antigravity 1.5.32/2.39.0 now (was 1.5.31/2.38.0)")
        lines = switches(muninn)
        assert len(lines) == 1, lines
        parts = lines[0].split()
        assert parts[:6] == ["muninn", "1.5.32", "2.39.0", "cli-sha-1.5.32", "app-sha-2.39.0", "switch"], lines
        assert muninn.succeed("readlink -f /nix/var/nix/profiles/system").strip() == parts[6]
        new = head()
        assert new != base
        assert "write POST /" + USER + "/private.git/git-receive-pack 200" in forge_log(), forge_log()
        git = "git --git-dir=" + PRIVATE + " "
        assert forge.succeed(git + "rev-parse " + new + "^").strip() == base
        assert forge.succeed(git + "log -1 --format=%s " + new).strip() == "chore: update Antigravity to 1.5.32/2.39.0"
        assert forge.succeed(git + "diff --name-only " + base + " " + new).split() == [PINS_FILE]
        pushed = json.loads(forge.succeed(git + "show " + new + ":" + PINS_FILE))
        assert pushed["cli"]["version"] == "1.5.32" and pushed["app"]["version"] == "2.39.0", pushed
        assert pushed["cli"]["sha512"] == "cli-sha-1.5.32" and pushed["app"]["sha512"] == "app-sha-2.39.0", pushed
        assert "gpgsig" in forge.succeed(git + "cat-file commit " + new)
        as_user(muninn, "git --git-dir=" + STATE + "/flake.git verify-commit " + new)
        # The deployed copy moves to the new generation's flake for the next run.
        set_deployed_pins(muninn, new_pins)
        muninn.succeed("systemctl start ravnix-antigravity-update.service")
        muninn.succeed("journalctl -u ravnix-antigravity-update.service | grep -q 'nothing to do'")
        assert len(switches(muninn)) == 1

    with subtest("huginn fetches the pins with the read token and switches, pushing nothing"):
        pushes = forge_log().count("receive-pack")
        forge.succeed(": > /var/log/forge.log")
        huginn.succeed("systemctl start ravnix-antigravity-update.service")
        wait_note(huginn, "huginn runs Antigravity 1.5.32/2.39.0 now (was 1.5.31/2.38.0)")
        lines = switches(huginn)
        assert len(lines) == 1, lines
        parts = lines[0].split()
        assert parts[:6] == ["huginn", "1.5.32", "2.39.0", "cli-sha-1.5.32", "app-sha-2.39.0", "switch"], lines
        log = forge_log()
        assert "read GET /" + USER + "/private.git/info/refs?service=git-upload-pack 200" in log, log
        assert "read POST /" + USER + "/private.git/git-receive-pack" not in log, log
        assert log.count("receive-pack") == 0, log
        assert "manifest GET /antigravity/cli.json 200" in log, log
        assert "manifest GET /antigravity/app.yml 200" in log, log
        assert head() == new
        set_deployed_pins(huginn, new_pins)
        huginn.succeed("systemctl start ravnix-antigravity-update.service")
        huginn.succeed("journalctl -u ravnix-antigravity-update.service | grep -q 'nothing to follow'")
        assert len(switches(huginn)) == 1

    with subtest("a tampered pin is refused and told once, with nothing switched"):
        manifests("1.5.33", "cli-sha-1.5.33", "2.39.0", "app-sha-2.39.0")
        tampered = pins_json("1.5.33", CLI_PREFIX + "antigravity-cli/1.5.33/linux_amd64.tar.gz", "wrong-sha", "2.39.0", APP_URL, "app-sha-2.39.0")
        push_file_commit(tampered)
        n = len(switches(huginn))
        huginn.fail("systemctl start ravnix-antigravity-update.service")
        wait_note(huginn, "refused the pin candidate")
        assert "sha512" in notes(huginn), notes(huginn)
        assert len(switches(huginn)) == n, switches(huginn)
        huginn.succeed("test ! -e /var/lib/ravnix-antigravity-update/pending")
        # The same push again: handled, and nobody is told twice.
        before = notes(huginn)
        huginn.succeed("systemctl reset-failed ravnix-antigravity-update.service")
        huginn.succeed("systemctl start ravnix-antigravity-update.service")
        huginn.succeed("journalctl -u ravnix-antigravity-update.service | grep -q 'followed already'")
        assert len(switches(huginn)) == n
        assert notes(huginn) == before, notes(huginn)

    with subtest("a change beside the pin file is refused and told once"):
        manifests("1.5.34", "cli-sha-1.5.34", "2.39.0", "app-sha-2.39.0")
        beside = pins_json("1.5.34", CLI_PREFIX + "antigravity-cli/1.5.34/linux_amd64.tar.gz", "cli-sha-1.5.34", "2.39.0", APP_URL, "app-sha-2.39.0")
        push_file_commit(beside, extra=True)
        n = len(switches(huginn))
        huginn.succeed("systemctl reset-failed ravnix-antigravity-update.service")
        huginn.fail("systemctl start ravnix-antigravity-update.service")
        wait_note(huginn, "flake.nix")
        assert len(switches(huginn)) == n, switches(huginn)
        before = notes(huginn)
        huginn.succeed("systemctl reset-failed ravnix-antigravity-update.service")
        huginn.succeed("systemctl start ravnix-antigravity-update.service")
        huginn.succeed("journalctl -u ravnix-antigravity-update.service | grep -q 'followed already'")
        assert len(switches(huginn)) == n
        assert notes(huginn) == before, notes(huginn)

    with subtest("a locked vault waits quietly and the retry switches once unlocked"):
        manifests("1.5.35", "cli-sha-1.5.35", "2.40.0", "app-sha-2.40.0")
        next_pins = pins_json("1.5.35", CLI_PREFIX + "antigravity-cli/1.5.35/linux_amd64.tar.gz", "cli-sha-1.5.35", "2.40.0", CLI_PREFIX + "antigravity-hub/2.40.0-1/linux-x64/Antigravity.deb", "app-sha-2.40.0")
        push_file_commit(next_pins)
        as_user(huginn, "rbw lock")
        before = notes(huginn)
        n = len(switches(huginn))
        huginn.succeed("systemctl reset-failed ravnix-antigravity-update.service")
        huginn.fail("systemctl start ravnix-antigravity-update.service")
        assert huginn.succeed("systemctl show -p ExecMainStatus --value ravnix-antigravity-update.service").strip() == "75"
        huginn.succeed("journalctl -u ravnix-antigravity-update.service | grep -q 'vault is locked, or no manager of theirs runs'")
        huginn.succeed("test -e /var/lib/ravnix-antigravity-update/pending")
        assert notes(huginn) == before, notes(huginn)
        assert len(switches(huginn)) == n
        out = huginn.succeed("systemctl show ravnix-antigravity-update-retry.timer -p TimersCalendar")
        assert "OnCalendar=*-*-* *:00:00" in out, out
        out = as_user(huginn, "script -qec " + shlex.quote("bash -ic ai-unlock") + " /dev/null")
        assert "unlocked" in out, out
        huginn.succeed("systemctl reset-failed ravnix-antigravity-update.service")
        huginn.succeed("systemctl start ravnix-antigravity-update-retry.service")
        wait_note(huginn, "huginn runs Antigravity 1.5.35/2.40.0 now (was 1.5.32/2.39.0)")
        lines = switches(huginn)
        assert lines[-1].split()[:6] == ["huginn", "1.5.35", "2.40.0", "cli-sha-1.5.35", "app-sha-2.40.0", "switch"], lines
        huginn.wait_until_fails("test -e /var/lib/ravnix-antigravity-update/pending")

    with subtest("a build whose closure lacks the candidate version is refused and switches nothing"):
        manifests("1.5.36", "cli-sha-1.5.36", "2.41.0", "app-sha-2.41.0")
        muninn.succeed("touch /var/lib/ravnix-test/deployed/wrong-cli")
        m = head()
        n = len(switches(muninn))
        pushes = forge_log().count("receive-pack")
        muninn.succeed("systemctl reset-failed ravnix-antigravity-update.service")
        muninn.fail("systemctl start ravnix-antigravity-update.service")
        wait_note(muninn, "does not carry antigravity-cli-1.5.36")
        assert head() == m, "the refused pin was pushed"
        assert forge_log().count("receive-pack") == pushes, forge_log()
        assert len(switches(muninn)) == n, switches(muninn)
        muninn.succeed("rm -f /var/lib/ravnix-test/deployed/wrong-cli")

    with subtest("both timers are on and a run that finds the shared lock held exits 75"):
        huginn.succeed("systemd-run --unit=hold -- ${pkgs.util-linux}/bin/flock /run/ravnix-update.lock ${pkgs.coreutils}/bin/sleep 300")
        huginn.wait_until_succeeds("systemctl is-active hold")
        n = len(switches(huginn))
        before = notes(huginn)
        huginn.succeed("systemctl reset-failed ravnix-antigravity-update.service")
        huginn.succeed("systemctl reset-failed ravnix-claude-update.service || true")
        huginn.fail("systemctl start ravnix-antigravity-update.service")
        assert huginn.succeed("systemctl show -p ExecMainStatus --value ravnix-antigravity-update.service").strip() == "75"
        huginn.succeed("journalctl -u ravnix-antigravity-update.service | grep -q 'another update is running'")
        huginn.succeed("test -e /var/lib/ravnix-antigravity-update/pending")
        huginn.fail("systemctl start ravnix-claude-update.service")
        assert huginn.succeed("systemctl show -p ExecMainStatus --value ravnix-claude-update.service").strip() == "75"
        huginn.succeed("journalctl -u ravnix-claude-update.service | grep -q 'another update is running'")
        huginn.succeed("test -e /var/lib/ravnix-claude-update/pending")
        huginn.succeed("systemctl stop hold")
        assert len(switches(huginn)) == n, switches(huginn)
        assert notes(huginn) == before, notes(huginn)
  '';
}
