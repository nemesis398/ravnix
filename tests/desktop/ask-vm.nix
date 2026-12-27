# The model servers of ask on a running host (modules/desktop/ask.nix), with a
# small program in place of llama-server (helpers/llama-server.py):
#
#   - nothing runs before the first request;
#   - a request starts the server, waits while it loads and gets its answer,
#     on the loopback only;
#   - after the idle time the server is gone, and the next request starts it
#     again;
#   - a server that ends at once (the graphics card is full) gives an error
#     within seconds, is not started over and over, and the next request after
#     the cause is gone works;
#   - a server that is killed does not leave a dead port behind;
#   - a server writes nothing in the home but its cache, and does not reach the
#     user's systemd or D-Bus;
#   - ask itself, with ravnix-wiki and qmd, answers from a note of the vault and
#     names it.
#
# Whom the real llama-server answers is checks.desktop-ask-server.
#
# The VM imports common and the module, not nixosModules.desktop: it needs no
# Sway. common brings home-manager, which the units are.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  me = (import ../../templates/default/me.nix).ravnix;
  user = me.user.username;
  idle = 3;

  fakes = final: _: {
    llama-cpp-vulkan = final.writeShellScriptBin "llama-server" ''
      exec ${final.python3}/bin/python3 ${./helpers/llama-server.py} "$@"
    '';
  };
in
pkgs.testers.runNixOSTest {
  name = "desktop-ask-vm";

  node.pkgs = lib.mkForce (pkgs.extend (lib.composeExtensions self.overlays.default fakes));

  nodes.machine =
    { pkgs, ... }:
    {
      imports = [
        ../../templates/default/me.nix
        self.nixosModules.common
        ../../modules/desktop/ask.nix
      ];
      warnings = lib.mkForce [ ];
      ravnix.shape = "laptop";
      ravnix.ask = {
        enable = lib.mkForce true;
        embed.file = lib.mkForce "/home/${user}/models/embed.gguf";
        model.file = lib.mkForce "/home/${user}/models/model.gguf";
        model.readAhead = lib.mkForce true;
        idle = lib.mkForce "${toString idle}s";
      };
      # The user manager runs while someone is logged in; here nobody is.
      users.users.${user}.linger = true;
      environment.systemPackages = [
        pkgs.curl
        pkgs.iproute2
      ];
      # qmd runs on bun, which is large.
      virtualisation.memorySize = 2048;
      system.stateVersion = "26.05";
    };

  testScript = ''
    import json
    import shlex
    import time

    USER = "${user}"
    MODELS = "/home/" + USER + "/models"
    CACHE = "/home/" + USER + "/.cache/ask"
    VAULT = "${me.link.vault}"

    def as_user(cmd, check=True):
      script = "su - " + USER + " -c " + shlex.quote("export XDG_RUNTIME_DIR=/run/user/$(id -u); " + cmd)
      return machine.succeed(script) if check else machine.execute(script)

    def state(unit):
      return as_user("systemctl --user show -p ActiveState --value " + unit).strip()

    def starts(port):
      # Without the file nothing has started; machine.succeed runs under pipefail.
      return int(machine.succeed("cat " + CACHE + "/llama-starts-" + str(port) + " 2>/dev/null | wc -l || true"))

    def server(port):
      return json.loads(as_user("curl -fsS --max-time 30 http://127.0.0.1:" + str(port) + "/"))

    def ask(port):
      return server(port)["args"]

    def listening(name):
      machine.wait_until_succeeds(
        "su - " + USER + " -c 'XDG_RUNTIME_DIR=/run/user/" + uid + " systemctl --user is-active ask-" + name + ".socket'",
        timeout=30)

    def refused(port):
      begin = time.monotonic()
      status, out = as_user("curl -sS --max-time 40 http://127.0.0.1:" + str(port) + "/ 2>&1", check=False)
      took = time.monotonic() - begin
      # 28 is curl's own timeout: the request hung.
      assert status not in (0, 28), "curl " + str(status) + " after " + str(took) + " s: " + out
      assert took < 20, "the error took " + str(took) + " s: " + out

    def gone(unit):
      machine.wait_until_succeeds(
        "su - " + USER + " -c 'XDG_RUNTIME_DIR=/run/user/" + uid + " systemctl --user show -p ActiveState --value "
        + unit + "' | grep -qxE 'inactive|failed'", timeout=30)

    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("home-manager-" + USER + ".service")
    uid = machine.succeed("id -u " + USER).strip()
    machine.wait_for_unit("user@" + uid + ".service")
    # The index has a subtest of its own; the timer may not run into it.
    as_user("systemctl --user stop ask-index.timer ask-index.service")
    as_user("mkdir -p " + VAULT + "/.obsidian " + VAULT + "/Garden && cd " + VAULT
      + """ && echo '{"areas":["Garden"],"closed":[],"counted":[]}' >.ravnix-wiki.json"""
      + " && printf '# Apples\\n\\nThe apples need ten liters of water a week.\\n' >Garden/Apples.md"
      + " && printf '# Shears\\n\\nThe shears hang behind the door of the shed.\\n' >Garden/Shears.md")
    as_user("mkdir -p " + MODELS + " && echo weights > " + MODELS + "/model.gguf && echo weights > " + MODELS + "/embed.gguf")

    with subtest("nothing runs before the first request"):
      for name in ["model", "embed"]:
        listening(name)
        assert state("ask-" + name + "-server.service") == "inactive", name
        assert state("ask-" + name + ".service") == "inactive", name
      assert starts(18099) == 0 and starts(18081) == 0

    with subtest("the first request starts the server, waits for it and is answered"):
      args = ask(8099)
      assert args == ["-m", MODELS + "/model.gguf", "--reasoning-format", "deepseek", "--host", "127.0.0.1", "--port", "18099", "--offline", "--no-ui", "--no-slots", "--cors-origins", "localhost"], args
      assert state("ask-model-server.service") == "active"
      assert state("ask-embed-server.service") == "inactive", "one model started the other"
      listeners = machine.succeed("ss -Hltn '( sport = :8099 or sport = :18099 or sport = :8081 )'")
      for line in listeners.strip().splitlines():
        assert line.split()[3].startswith("127.0.0.1:"), listeners
      assert len(listeners.strip().splitlines()) == 3, listeners

    with subtest("the server writes nothing but its cache, and gains no privilege"):
      told = server(8099)
      assert told["wrote"] == {CACHE: True, "/home/" + USER: False, VAULT: False, "/tmp": True}, told
      assert machine.execute("ls /tmp/llama-was-here")[0] != 0, "the server shares /tmp"
      assert told["no_new_privileges"] == "1", told
      # systemd-run over one of these would start a program without the sandbox.
      assert told["reached"] == [], told
      as_user("test -S $XDG_RUNTIME_DIR/bus && test -S $XDG_RUNTIME_DIR/systemd/private")
      assert machine.succeed("stat -c %a " + CACHE + "/llama-was-here").strip() == "600"

    with subtest("after the idle time the server is gone, and the next request starts it again"):
      time.sleep(${toString idle} - 1)
      ask(8099)
      assert starts(18099) == 1, "the server was not kept between two requests"
      gone("ask-model-server.service")
      gone("ask-model.service")
      assert state("ask-model-server.service") == "inactive", "an idle stop left a failed unit"
      assert state("ask-model.socket") == "active"
      ask(8099)
      assert starts(18099) == 2

    with subtest("the embedding server does the same"):
      args = ask(8081)
      assert "--embedding" in args and args[args.index("--alias") + 1] == "embed", args
      gone("ask-embed-server.service")

    with subtest("a server that ends at once gives an error, and no endless restart"):
      gone("ask-model-server.service")
      machine.succeed("echo broken > " + MODELS + "/model.gguf")
      before = starts(18099)
      refused(8099)
      time.sleep(10)
      after = starts(18099)
      assert after - before == 1, "one request started the server " + str(after - before) + " times"
      time.sleep(5)
      assert starts(18099) == after, "the server is started again with nobody asking"
      assert state("ask-model.socket") == "active", as_user("systemctl --user status ask-model.socket", check=False)[1]
      journal = as_user("journalctl --user -u ask-model-server.service --no-pager")
      assert "failed to allocate" in journal, journal[-1500:]

    with subtest("a model that is not there is named in the journal"):
      machine.succeed("mv " + MODELS + "/model.gguf " + MODELS + "/away")
      listening("model")
      refused(8099)
      journal = as_user("journalctl --user -u ask-model-server.service --no-pager")
      assert "error: the model " + MODELS + "/model.gguf is not there" in journal, journal[-1500:]
      machine.succeed("mv " + MODELS + "/away " + MODELS + "/model.gguf")

    with subtest("asking again and again keeps the socket, and it works once the cause is gone"):
      before = starts(18099)
      for _ in range(7):
        listening("model")
        refused(8099)
      time.sleep(15)
      after = starts(18099)
      # systemd's start limit may refuse the last ones; each still gets its error.
      assert 1 <= after - before <= 7, "seven requests started the server " + str(after - before) + " times"
      time.sleep(5)
      assert starts(18099) == after, "the server is started again with nobody asking"
      assert state("ask-model.socket") == "active", as_user("systemctl --user status ask-model.socket", check=False)[1]
      machine.succeed("echo weights > " + MODELS + "/model.gguf")
      ask(8099)

    with subtest("a server that is killed does not leave a dead port behind"):
      ask(8099)
      as_user("systemctl --user kill --kill-whom=main --signal=SIGKILL ask-model-server.service")
      gone("ask-model-server.service")
      listening("model")
      time.sleep(1)
      ask(8099)
      assert state("ask-model-server.service") == "active"

    with subtest("ask answers from a note, with both servers started by it"):
      as_user("systemctl --user start ask-index.service")
      for name in ["model", "embed"]:
        gone("ask-" + name + "-server.service")
      before = [starts(18099), starts(18081)]
      status, out = as_user("ask How much water do the apples need? 2>&1", check=False)
      assert status == 0, out
      lines = out.splitlines()
      assert "The note says: The apples need ten liters of water a week." in lines, out
      assert "1  Garden/Apples.md" in lines, out
      assert [starts(18099), starts(18081)] == [n + 1 for n in before], "ask did not start each server once"
  '';
}
