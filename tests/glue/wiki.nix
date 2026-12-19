# ravnix-wiki (modules/glue/wiki.nix, tools/ravnix-wiki) in a VM of the
# server shape, with the real vault-commit, ravnix-link and git, in a vault
# that signs its commits with an ssh key in an agent.
#
# The service writes the index and the block of a hub, keeps the hub's own
# text, and shows in the journal what it wrote. While the agent is away its
# commit waits in the link's queue; it is made, signed, once the agent is
# there, with the files of the run alone: an open change of another session
# stays open. The next run writes nothing. A dry run writes one line into the
# night's log note and commits that note alone. A run while another holds the
# lock ends with 75 and writes nothing.
#
# The digest's timer waits too. With only the tool's own lines in the log it
# has nothing to say; with another line, and rbw locked as it always is here,
# the digest waits without failing, and the hourly service runs then and only
# then. No model and no homeserver is ever asked.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  user = (import ../../templates/default/me.nix).ravnix.user.username;
  home = "/home/${user}";
  # Made for this test alone.
  keys = pkgs.runCommand "wiki-test-keys" { nativeBuildInputs = [ pkgs.openssh ]; } ''
    mkdir "$out"
    ssh-keygen -q -t ed25519 -N "" -C wiki-sign -f "$out/sign"
  '';
  config = pkgs.writeText "ravnix-wiki.json" (
    builtins.toJSON {
      areas = [ "Garden" ];
      closed = [ ];
      counted = [ ];
    }
  );
in
pkgs.testers.runNixOSTest {
  name = "glue-wiki";
  # The node reads pkgs.ravnix; runNixOSTest sets node.pkgs itself.
  node.pkgs = lib.mkForce (pkgs.extend self.overlays.default);

  nodes.muninn = {
    imports = [
      ../../templates/default/me.nix
      self.nixosModules.server
    ];
    warnings = lib.mkForce [ ];
    ravnix.shape = "server";
    ravnix.editor.languages = lib.mkForce [ "nix" ];
    ravnix.link.vault = lib.mkForce "${home}/vault";
    ravnix.wiki.enable = lib.mkForce true;
    ravnix.wiki.digest.enable = lib.mkForce true;
    ravnix.matrix.rooms.services.roomId = lib.mkForce "!digest:example.org";
    ravnix.server.remoteControlFolders = lib.mkForce [ ];
    ravnix.nextcloud = lib.mkForce null;
    # The driver needs no root password, and the server shape refuses one.
    users.users.root.hashedPasswordFile = lib.mkForce null;
    users.users.${user}.linger = true;
    # The test's own agent, over rbw's, which holds nothing here.
    home-manager.users.${user}.systemd.user.sessionVariables.SSH_AUTH_SOCK =
      lib.mkForce "\${XDG_RUNTIME_DIR}/test-agent.sock";
    virtualisation = {
      cores = 2;
      memorySize = 2048;
      diskSize = 4096;
    };
    system.stateVersion = "26.05";
  };

  testScript = ''
    import shlex

    USER = "${user}"


    def as_user(cmd):
        uid = muninn.succeed("id -u " + USER).strip()
        env = "export XDG_RUNTIME_DIR=/run/user/" + uid + "; "
        return muninn.succeed("su - " + USER + " -c " + shlex.quote(env + cmd))


    def unit_run(args, want=0):
        # As the timer's run: in the user manager's environment, with the PATH
        # of the unit, which has to find vault-commit.
        got = as_user(
            "systemd-run --user --quiet --wait --pipe"
            + " --setenv=\"$(systemctl --user show ravnix-wiki.service -p Environment --value)\""
            + " ravnix-wiki "
            + args + " 2>&1; echo \"status $?\""
        )
        assert got.rstrip().endswith("status " + str(want)), got
        return got


    def log_lines():
        return [l for l in as_user("cat ~/vault/Log/*").splitlines() if l.startswith("- ")]


    def subjects():
        return as_user("git -C ~/vault log --format=%s").splitlines()


    muninn.start()
    muninn.wait_for_unit("multi-user.target")
    muninn.wait_for_unit("user@" + muninn.succeed("id -u " + USER).strip() + ".service")

    with subtest("a vault that signs its commits, with another session's open change"):
        as_user(
            "mkdir -p ~/vault/.obsidian && cd ~/vault && git init -q"
            + " && echo '{}' >.obsidian/app.json && echo alt >Note.md && mkdir Garden"
            + " && cp ${config} .ravnix-wiki.json && chmod 644 .ravnix-wiki.json"
            + " && printf -- '---\\ndescription: The garden.\\n---\\n\\nBy hand.\\n' >Garden/Garden.md"
            + " && printf -- '---\\ndescription: When to prune.\\n---\\n' >Garden/Apples.md"
            + " && git add -A && git -c commit.gpgsign=false commit -qm init"
            + " && install -D -m 600 ${keys}/sign ~/.ssh/sign"
            + " && git config commit.gpgsign true && git config gpg.format ssh"
            + " && git config user.signingkey \"key::$(cat ${keys}/sign.pub)\""
            + " && printf '%s %s\\n' \"$(git config user.email)\" \"$(cat ${keys}/sign.pub)\" >~/.ssh/allowed_signers"
            + " && git config gpg.ssh.allowedSignersFile ~/.ssh/allowed_signers"
            + " && echo offen >>Note.md"
        )
        muninn.wait_for_unit("ravnix-link-deliver.service", user=USER)

    with subtest("the timer waits, and without the agent the service writes and its commit waits"):
        muninn.wait_for_unit("ravnix-wiki.timer", user=USER)
        as_user("systemctl --user start ravnix-wiki.service")
        journal = as_user("journalctl --user -u ravnix-wiki.service -o cat --no-pager")
        assert "[[Index]], [[Garden]]: written." in journal, journal
        assert "- [[Garden]] (1 note): The garden." in as_user("cat ~/vault/Index.md")
        hub = as_user("cat ~/vault/Garden/Garden.md")
        assert hub.startswith("---\ndescription: The garden.\n---\n\nBy hand.\n\n<!-- wiki-notes:begin -->\n"), hub
        assert "> - [[Apples]]: When to prune." in hub, hub
        files = as_user("ls ~/vault/Log").splitlines()
        assert len(files) == 1 and files[0].endswith(" – night.md"), files
        assert len(log_lines()) == 1, log_lines()
        assert subjects() == ["init"]
        assert "1 request waits" in as_user("ravnix-link status")

    with subtest("once the agent is there, the commit is made, signed, with the run's files alone"):
        as_user(
            "${pkgs.openssh}/bin/ssh-agent -a \"$XDG_RUNTIME_DIR/test-agent.sock\" </dev/null >/dev/null 2>&1"
            + " && SSH_AUTH_SOCK=\"$XDG_RUNTIME_DIR/test-agent.sock\" ${pkgs.openssh}/bin/ssh-add -q ~/.ssh/sign"
        )
        muninn.wait_until_succeeds(
            "su - " + USER + " -c 'git -C ~/vault log -1 --format=%s' | grep -qF 'chore(wiki): write 3 files'",
            timeout=300,
        )
        assert as_user("git -C ~/vault log -1 --format=%G?").strip() == "G"
        named = as_user("git -C ~/vault -c core.quotepath=off show --format= --name-only HEAD").splitlines()
        assert named == ["Garden/Garden.md", "Index.md", "Log/" + files[0]], named
        assert as_user("git -C ~/vault status --porcelain").split() == ["M", "Note.md"]

    with subtest("the next run of the service has nothing to write"):
        as_user("systemctl --user start ravnix-wiki.service")
        journal = as_user("journalctl --user -u ravnix-wiki.service -o cat --no-pager")
        assert "nothing to write" in journal, journal
        assert len(subjects()) == 2 and len(log_lines()) == 1, log_lines()

    with subtest("a dry run writes its line alone, and commits at once"):
        unit_run("run --dry-run")
        assert subjects() == ["chore(wiki): log a dry run", "chore(wiki): write 3 files", "init"], subjects()
        named = as_user("git -C ~/vault -c core.quotepath=off show --format= --name-only HEAD").splitlines()
        assert named == ["Log/" + files[0]], named
        assert len(log_lines()) == 2 and "dry run, nothing to write" in log_lines()[1], log_lines()
        assert as_user("git -C ~/vault status --porcelain").split() == ["M", "Note.md"]

    with subtest("a run while another holds the lock ends with 75 and writes nothing"):
        as_user(
            "systemd-run --user --quiet --unit holder ${pkgs.util-linux}/bin/flock"
            + " $HOME/.local/state/ravnix-wiki/lock sleep 300"
        )
        muninn.wait_until_succeeds("pgrep -u " + USER + " -x sleep")
        unit_run("run --dry-run", want=75)
        assert len(subjects()) == 3 and len(log_lines()) == 2, log_lines()
        as_user("systemctl --user stop holder.service")

    state = "~/.local/state/ravnix-wiki/"


    def digest_journal(unit):
        return as_user("journalctl --user -u " + unit + ".service -o cat --no-pager")


    def waiting_started():
        as_user("systemctl --user start ravnix-wiki-digest-waiting.service")
        shown = as_user("systemctl --user show ravnix-wiki-digest-waiting.service -p ConditionResult --value")
        return shown.strip() == "yes"


    with subtest("the digest's timers wait, and the tool's own lines make no digest"):
        muninn.wait_for_unit("ravnix-wiki-digest.timer", user=USER)
        muninn.wait_for_unit("ravnix-wiki-digest-waiting.timer", user=USER)
        as_user("systemctl --user start ravnix-wiki-digest.service")
        assert "nothing to write" in digest_journal("ravnix-wiki-digest"), digest_journal("ravnix-wiki-digest")
        as_user("test -s " + state + "digest-from && ! test -e " + state + "digest-waiting")
        assert not waiting_started()

    with subtest("with a line in the log and rbw locked, the digest waits and does not fail"):
        as_user(
            "rm " + state + "digest-from && cd ~/vault/Log"
            + " && printf -- '- %s Beds dug.\\n' \"$(date -d '1 hour ago' +%H:%M)\""
            + " >\"Log $(date -d '1 hour ago' +%F) – alice.md\""
        )
        as_user("systemctl --user start ravnix-wiki-digest.service")
        assert "waits: Bitwarden is locked" in digest_journal("ravnix-wiki-digest"), digest_journal("ravnix-wiki-digest")
        waiting = as_user("cat " + state + "digest-waiting")
        assert len(waiting) == len("2026-12-19 21:00\n"), waiting
        assert waiting_started()
        journal = digest_journal("ravnix-wiki-digest-waiting")
        assert "waits: Bitwarden is locked" in journal, journal
        assert as_user("cat " + state + "digest-waiting") == waiting
        assert len(subjects()) == 3 and len(log_lines()) == 3, log_lines()
  '';
}
