# atuin on a half-wide terminal, and sync by an explicit address.
#
# Two configs come from the same settings and differ only in ui.columns; the
# widget's `atuin search -i` reads the narrow one (through ATUIN_CONFIG_DIR)
# when the terminal has under 120 columns at the moment of the key, and every
# other atuin call reads the usual one. The function that decides is cut out
# of the generated bashrc and run in a shell on a pseudo-terminal of a given
# size, over a stand-in that prints which columns it was given. Then
# ravnix.services.<name>.publicUrl: https only, taken for url, host and port
# optional with it, and atuin's sync_address follows url.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  hm = import ./helpers/hm.nix {
    inherit
      self
      inputs
      pkgs
      lib
      ;
  };
  base = (hm [ ]).config;

  withUrl =
    extra:
    (hm [
      {
        ravnix.services.atuin = {
          enable = true;
          publicUrl = "https://atuin.example.org";
        }
        // extra;
      }
    ]).config;
  only = withUrl { };
  both = withUrl {
    host = "nas";
    port = 8888;
  };
  plain =
    (hm [
      {
        ravnix.services.atuin = {
          enable = true;
          host = "nas";
          port = 8888;
        };
      }
    ]).config;
  insecure =
    (hm [
      {
        ravnix.services.atuin = {
          enable = true;
          publicUrl = "http://atuin.example.org";
        };
      }
    ]).config;
  refused = builtins.tryEval (
    builtins.deepSeq [
      insecure.ravnix.services.atuin.url
      insecure.programs.atuin.settings.sync_address
    ] true
  );
  # Not a URL at all, and a host-less one.
  refusedOther = map (
    u:
    (builtins.tryEval (
      (hm [
        {
          ravnix.services.atuin = {
            enable = true;
            publicUrl = u;
          };
        }
      ]).config.ravnix.services.atuin.url
    )).success
  ) [ "atuin.example.org" "https://" "ftp://x.example.org" ];

  failures =
    lib.optional (only.ravnix.services.atuin.url != "https://atuin.example.org") "publicUrl is not the url: ${only.ravnix.services.atuin.url}"
    ++ lib.optional (only.programs.atuin.settings.sync_address != "https://atuin.example.org") "sync_address does not follow publicUrl"
    ++ lib.optional (both.ravnix.services.atuin.url != "https://atuin.example.org") "publicUrl does not win over host and port"
    ++ lib.optional (plain.ravnix.services.atuin.url != "http://192.0.2.30:8888") "without publicUrl the url is not derived: ${plain.ravnix.services.atuin.url}"
    ++ lib.optional (base.ravnix.services ? atuin) "a service in the default configuration"
    ++ lib.optional refused.success "an http:// publicUrl was accepted"
    ++ lib.optional (lib.any (x: x) refusedOther) "a publicUrl that is no https URL was accepted"
    ++ lib.optional (
      (map (c: c.type) base.programs.atuin.settings.ui.columns) != [ "time" "host" "user" "directory" "exit" "command" ]
    ) "the wide columns are not time, host, user, directory, exit, command"
    ++ lib.optional (
      (map (c: c.width or null) base.programs.atuin.settings.ui.columns) != [ 8 12 8 30 3 null ]
    ) "the wide column widths are not 8, 12, 8, 30, 3";

  # Home-manager's own tree of ~/, to read both config directories from.
  home = base.home-files;
  # The shell function, between the markers of bash.nix.
  bashrc = base.home.file.".bashrc".source;
  atuin = base.programs.atuin.package;
in
if failures != [ ] then
  pkgs.runCommand "common-atuin" { } ''
    printf '%s\n' ${lib.escapeShellArgs failures} >&2
    exit 1
  ''
else
  pkgs.runCommand "common-atuin"
    {
      nativeBuildInputs = [
        pkgs.python3
        pkgs.bash
        pkgs.gnused
        pkgs.coreutils
      ];
      inherit home bashrc atuin;
      narrowDir = "${base.xdg.configHome}/atuin-narrow";
    }
    ''
      export HOME=$TMPDIR/home XDG_CONFIG_HOME=$TMPDIR/home/.config XDG_DATA_HOME=$TMPDIR/home/.local/share
      mkdir -p "$HOME/.config" "$XDG_DATA_HOME" bin
      cp -rL "$home/.config/atuin" "$home/.config/atuin-narrow" "$HOME/.config/"
      chmod -R u+w "$HOME/.config"

      # The function, cut out of the bashrc by its markers.
      sed -n '/^# --- ravnix atuin width begin/,/^# --- ravnix atuin width end/p' "$bashrc" > widget.bash
      test -s widget.bash || { echo "no atuin width function between its markers in the bashrc" >&2; exit 1; }
      # The bashrc names the narrow directory by its path in ~; here that is $HOME.
      grep -qF "$narrowDir" widget.bash || { echo "the function does not name $narrowDir" >&2; exit 1; }
      sed -i "s|$narrowDir|$HOME/.config/atuin-narrow|g" widget.bash

      # The stand-in: which config directory, and which columns it holds.
      cat > bin/atuin <<'PY'
      #!${pkgs.python3}/bin/python3
      import os, sys, tomllib
      d = os.environ.get("ATUIN_CONFIG_DIR") or os.path.join(os.environ["XDG_CONFIG_HOME"], "atuin")
      with open(os.path.join(d, "config.toml"), "rb") as f:
          cols = tomllib.load(f)["ui"]["columns"]
      print(" ".join(c["type"] + (":" + str(c["width"]) if "width" in c else "") for c in cols), "|", " ".join(sys.argv[1:]))
      PY
      chmod +x bin/atuin

      cat > drive.py <<'PY'
      import fcntl, os, pty, struct, subprocess, sys, termios
      NARROW = "time:8 host:8 exit:3 command"
      WIDE = "time:8 host:12 user:8 directory:30 exit:3 command"
      errs = []
      def run(cols, script, extra=None, ctty=True):
          # ctty False: a session without a controlling terminal, /dev/tty fails.
          m, s = pty.openpty()
          fcntl.ioctl(s, termios.TIOCSWINSZ, struct.pack("HHHH", 24, cols, 0, 0))
          def pre():
              os.setsid()
              if ctty:
                  fcntl.ioctl(0, termios.TIOCSCTTY, 0)
          env = dict(os.environ, PATH=os.environ["BIN"] + ":" + os.environ["PATH"])
          env.pop("COLUMNS", None); env.pop("ATUIN_CONFIG_DIR", None)
          env.update(extra or {})
          p = subprocess.run(["bash", "-c", ". ./widget.bash; " + script], stdin=(s if ctty else subprocess.DEVNULL), stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, preexec_fn=pre, env=env, text=True)
          os.close(m); os.close(s)
          errs.append(p.stderr)
          if p.returncode:
              sys.exit("bash failed at %d columns: %s" % (cols, p.stderr))
          return p.stdout.splitlines()
      bad = []
      def expect(what, got, want):
          if got != want:
              bad.append("%s: got %r, want %r" % (what, got, want))
      for cols, want in [(40, NARROW), (80, NARROW), (119, NARROW), (120, WIDE), (200, WIDE)]:
          out = run(cols, "atuin search -i -- x; atuin search --interactive; atuin history list; atuin search plain")
          expect("%d columns, search -i" % cols, out[0].split(" |")[0], want)
          expect("%d columns, search --interactive" % cols, out[1].split(" |")[0], want)
          # Every other call reads the usual settings.
          expect("%d columns, history list" % cols, out[2].split(" |")[0], WIDE)
          expect("%d columns, search without -i" % cols, out[3].split(" |")[0], WIDE)
          expect("%d columns, arguments kept" % cols, out[0].split("| ")[1], "search -i -- x")
      # A resize between two keys in one shell is seen at the second.
      out = run(150, "atuin search -i; stty cols 90 </dev/tty; atuin search -i; stty cols 130 </dev/tty; atuin search -i")
      expect("resize", [l.split(" |")[0] for l in out], [WIDE, NARROW, WIDE])
      # The first word decides: `search` as an argument of another command is no search.
      out = run(60, "atuin history list -i")
      expect("history list -i", out[0].split(" |")[0], WIDE)
      # A directory the user set is kept, under 120 columns too.
      out = run(60, "atuin search -i", {"ATUIN_CONFIG_DIR": os.environ["CUSTOM"]})
      expect("user ATUIN_CONFIG_DIR kept", out[0].split(" |")[0], WIDE)
      out = run(60, "atuin search -i", {"ATUIN_CONFIG_DIR": ""})
      expect("empty ATUIN_CONFIG_DIR", out[0].split(" |")[0], NARROW)
      # No terminal: COLUMNS counts when it is digits, anything else is the wide list,
      # and nothing in it is ever evaluated; stderr stays empty.
      errs.clear()
      out = run(60, "atuin search -i", {"COLUMNS": "80"}, ctty=False)
      expect("no terminal, COLUMNS=80", out[0].split(" |")[0], NARROW)
      out = run(60, "atuin search -i", {"COLUMNS": "200"}, ctty=False)
      expect("no terminal, COLUMNS=200", out[0].split(" |")[0], WIDE)
      out = run(60, "atuin search -i", ctty=False)
      expect("no terminal, no COLUMNS", out[0].split(" |")[0], WIDE)
      marker = os.environ["MARKER"]
      for v in ["a[$(touch " + marker + ")]", "$(touch " + marker + ")", "1 + 1", "-5", "x", "", "99999999999999999999"]:
          out = run(60, "atuin search -i", {"COLUMNS": v}, ctty=False)
          expect("no terminal, COLUMNS=%r" % v, out[0].split(" |")[0], WIDE)
      expect("COLUMNS is never evaluated", os.path.exists(marker), False)
      expect("no stderr without a terminal", [e for e in errs if e], [])
      # A terminal that reports 0 columns is unknown: COLUMNS, then the wide list.
      out = run(0, "atuin search -i", {"COLUMNS": "200"})
      expect("0 columns, COLUMNS=200", out[0].split(" |")[0], WIDE)
      out = run(0, "atuin search -i", {"COLUMNS": "80"})
      expect("0 columns, COLUMNS=80", out[0].split(" |")[0], NARROW)
      out = run(0, "atuin search -i")
      expect("0 columns, no COLUMNS", out[0].split(" |")[0], WIDE)
      # A bare atuin is fine under set -u.
      out = run(60, "set -u; atuin")
      expect("bare atuin under set -u", out[0].split(" |")[0], WIDE)
      if bad:
          sys.exit("\n".join(bad))
      PY
      mkdir -p custom; cp "$HOME/.config/atuin/config.toml" custom/
      CUSTOM=$PWD/custom MARKER=$PWD/marker BIN=$PWD/bin python3 -I drive.py

      # Both directories are settings atuin itself loads, with the same
      # settings but the columns.
      cat > cmp.py <<'PY'
      import sys, tomllib
      w = tomllib.load(open(sys.argv[1], "rb")); n = tomllib.load(open(sys.argv[2], "rb"))
      assert w["ui"]["columns"] != n["ui"]["columns"], "the two configs have the same columns"
      del w["ui"]["columns"]; del n["ui"]["columns"]
      assert w == n, "the configs differ beyond ui.columns: %r %r" % (w, n)
      assert w["theme"]["name"], "no theme"
      PY
      python3 -I cmp.py "$HOME/.config/atuin/config.toml" "$HOME/.config/atuin-narrow/config.toml"
      # The theme the settings name is in both directories.
      for d in atuin atuin-narrow; do
        ls "$HOME/.config/$d/themes"/*.toml > /dev/null
      done
      for d in atuin atuin-narrow; do
        ATUIN_CONFIG_DIR="$HOME/.config/$d" ATUIN_SESSION=x $atuin/bin/atuin history list > /dev/null
      done
      touch $out
    ''
