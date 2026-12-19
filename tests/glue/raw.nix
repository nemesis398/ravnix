# The way of the laptop's conversations to the server (modules/glue/raw/
# send.bash), with the real ravnix-raw, gitleaks and rsync, and an ssh that
# runs on this machine what it is asked to run on the server: a conversation
# arrives masked and for its owner alone, beside what the server has, under a
# path with a space; with the server away the run is fine for a week and the
# next one sends it; a conversation that cannot be kept fails the run and stops no
# other.
{
  self,
  pkgs,
  system,
  ...
}:
pkgs.runCommand "glue-raw"
  {
    nativeBuildInputs = [
      self.packages.${system}.ravnix-raw
      pkgs.rsync
      (pkgs.writeShellScriptBin "ssh" ''
        [ ! -e "$TMPDIR/away" ] || exit 255
        while [ "$1" != ravnix-server ]; do shift; done
        shift
        eval "$*"
      '')
    ];
  }
  ''
    export HOME=$TMPDIR/home
    there="$TMPDIR/the server/raw"
    send() { bash -euo pipefail ${../../modules/glue/raw/send.bash} "$HOME/kept" "$there"; }
    talk() {
      mkdir -p "$HOME/.claude/projects/p"
      printf '{"type":"user","origin":{"kind":"human"},"timestamp":"2026-12-19T12:01:00Z","message":{"content":"%s"}}\n' "$2" \
        >"$HOME/.claude/projects/p/$1.jsonl"
    }
    note() { echo "$there/claude-code/2026/12/2026-12-19 $1.md"; }

    send # with nothing to keep
    [ ! -e "$there" ]

    touch "$TMPDIR/away"
    talk one "My password is Tulip-""bed77."
    send | grep -F "the server is away"
    [ ! -e "$there" ]
    touch -d "8 days ago" "$HOME/kept.reached"
    ! send

    rm "$TMPDIR/away"
    touch "$HOME/kept/half.part"
    send
    grep -F "My password is [MASKED]." "$(note one)"
    ! grep -rF "Tulip-""bed77" "$there" "$HOME/kept"
    [ "$(stat -c %a "$(note one)")" = 600 ]
    [ "$(stat -c %a "$there/claude-code")" = 700 ]
    [ "$(stat -c %a "$there")" = 700 ]
    [ ! -e "$there/half.part" ]
    [ -z "$(find "$HOME/kept.reached" -mtime +1)" ]
    echo "the server's own" >"$(note zero)"

    talk "bad name" "Hello"
    talk two "Hello"
    ! send
    [ -e "$(note two)" ]
    grep -F "the server's own" "$(note zero)"
    touch $out
  ''
