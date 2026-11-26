# The store marketplace that lib/galdr-marketplace.nix builds from galdr and
# its pinned leaves, as Claude Code reads it: a marketplace.json named galdr
# whose every source is a relative path to a directory of the output that
# holds a plugin (.claude-plugin/plugin.json), with no github, git or
# git-subdir source left that Claude Code would fetch. Every entry carries
# its pin as `version` (Review Focus 3: Claude Code refreshes a cached plugin
# when its version changes, so a bump must change it): a leaf the ref of its
# input in flake.lock, obsidian its locked commit, galdr and lead galdr's own
# version. `claude plugin validate` runs on the output too: it reads only the
# local files and needs no network, so it runs in the sandbox.
{
  self,
  pkgs,
  lib,
  system,
  ...
}:
let
  out = self.packages.${system}.galdr-marketplace;
  lock = builtins.fromJSON (builtins.readFile ../../flake.lock);
  node = input: lock.nodes.${lock.nodes.root.inputs.${input}};
  galdrVersion = lib.removePrefix "v" (node "galdr").original.ref;
  # The version each plugin must carry, from flake.lock.
  expected = {
    galdr = galdrVersion;
    lead = galdrVersion;
    prose = (node "galdr-prose").original.ref;
    conventional-commits = (node "galdr-conventional-commits").original.ref;
    handoff = (node "galdr-handoff").original.ref;
    journal = (node "galdr-journal").original.ref;
    ai-memory = (node "galdr-ai-memory").original.ref;
    simplify-changes = (node "galdr-simplify-changes").original.ref;
    conscience = (node "galdr-conscience").original.ref;
    obsidian = (node "obsidian-skills").locked.rev;
  };
in
pkgs.runCommand "claude-galdr-marketplace"
  {
    nativeBuildInputs = [ pkgs.jq ];
    expected = builtins.toJSON expected;
  }
  ''
    set +e
    fail=0
    check() {
      if [ "$2" = 0 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fail=1; fi
    }
    m=${out}/.claude-plugin/marketplace.json

    [ "$(jq -r .name "$m")" = galdr ]
    check "the marketplace is named galdr" $?

    names=$(jq -c '[.plugins[].name] | sort' "$m")
    [ "$names" = "$(jq -c 'keys | sort' <<<"$expected")" ]
    check "it lists the ten plugins ($names)" $?

    bad=$(jq -r '.plugins[] | select((.source | type) != "string") | .name' "$m")
    [ -z "$bad" ]
    check "no github, git or git-subdir source is left ($bad)" $?

    for name in $(jq -r '.plugins[].name' "$m"); do
      src=$(jq -r --arg n "$name" '.plugins[] | select(.name == $n) | .source' "$m")
      [ "$src" = "./plugins/$name" ] && [ -f "${out}/$src/.claude-plugin/plugin.json" ]
      check "$name: its source $src is a plugin in the output" $?
      got=$(jq -r --arg n "$name" '.plugins[] | select(.name == $n) | .version' "$m")
      want=$(jq -r --arg n "$name" '.[$n]' <<<"$expected")
      [ "$got" = "$want" ]
      check "$name: its version is its pin ($got, want $want)" $?
    done

    mkdir home
    HOME=$PWD/home ${lib.getExe self.packages.${system}.claude-code} plugin validate ${out} >validate.log 2>&1
    rc=$?
    cat validate.log
    check "claude plugin validate passes" $rc

    [ "$fail" = 0 ] && touch "$out"
  ''
