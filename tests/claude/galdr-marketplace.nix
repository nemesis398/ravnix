# The store marketplace that lib/galdr-marketplace.nix builds from galdr and
# its pinned leaves, as Claude Code reads it: a marketplace.json named galdr
# whose every source is a relative path to a directory of the output that
# holds a plugin (.claude-plugin/plugin.json), with no github, git or
# git-subdir source left that Claude Code would fetch. Every plugin carries
# its pin as `version`, in its plugin.json and the same in its entry (Review
# Focus 3: Claude Code refreshes a cached plugin when its version changes,
# and takes the version from plugin.json, so a bump must change that): a
# leaf the ref of its input in flake.lock without the v, galdr and lead
# their own version and `+galdr.<the galdr input's short commit>` (not its
# tag, which a consumer's override or follows would leave stale), obsidian its own version and
# `+<the first 7 of its locked commit>`. A leaf whose plugin.json disagrees
# with its tag fails the build. `claude plugin validate` runs on the output
# too, and must not warn that an entry's version is ignored: it reads only
# the local files and needs no network, so it runs in the sandbox. The prose
# plugin holds the checker its skill runs, skills/prose/bin/prose-check,
# built from its input: it runs, and --rules and --version need no network.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  out = self.packages.${system}.galdr-marketplace;
  lock = builtins.fromJSON (builtins.readFile ../../flake.lock);
  node = input: lock.nodes.${lock.nodes.root.inputs.${input}};
  tag = input: lib.removePrefix "v" (node input).original.ref;
  own = dir: (lib.importJSON "${dir}/.claude-plugin/plugin.json").version;
  # The version each plugin must carry, from flake.lock and the plugin's own.
  expected = {
    galdr = "${own "${inputs.galdr}/plugins/galdr"}+galdr.${inputs.galdr.shortRev}";
    lead = "${own "${inputs.galdr}/plugins/lead"}+galdr.${inputs.galdr.shortRev}";
    prose = tag "galdr-prose";
    conventional-commits = tag "galdr-conventional-commits";
    handoff = tag "galdr-handoff";
    journal = tag "galdr-journal";
    ai-memory = tag "galdr-ai-memory";
    mimir = tag "galdr-mimir";
    simplify-changes = tag "galdr-simplify-changes";
    conscience = tag "galdr-conscience";
    ariadne = tag "galdr-ariadne";
    brokkr = tag "galdr-brokkr";
    diagram = tag "galdr-diagram";
    saga = tag "galdr-saga";
    obsidian = "${own "${inputs.obsidian-skills}/plugins/obsidian"}+${
      builtins.substring 0 7 (node "obsidian-skills").locked.rev
    }";
  };
  # A leaf whose own plugin.json disagrees with its tag: prose at its pinned
  # tag, holding a plugin.json of another version.
  mismatched = import ../../lib/galdr-marketplace.nix {
    inherit pkgs lib;
    inputs = inputs // {
      galdr-prose = ./fixtures/galdr/leaf-mismatch;
    };
  };
  refused = !(builtins.tryEval mismatched.drvPath).success;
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

    check "a leaf whose plugin.json disagrees with its tag fails the build" ${if refused then "0" else "1"}

    [ "$(jq -r .name "$m")" = galdr ]
    check "the marketplace is named galdr" $?

    names=$(jq -c '[.plugins[].name] | sort' "$m")
    [ "$names" = "$(jq -c 'keys | sort' <<<"$expected")" ]
    check "it lists the fifteen plugins ($names)" $?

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
      check "$name: its entry's version is its pin ($got, want $want)" $?
      own=$(jq -r .version "${out}/plugins/$name/.claude-plugin/plugin.json")
      [ "$own" = "$want" ]
      check "$name: its plugin.json's version is its pin ($own, want $want)" $?
    done

    # The prose skill runs ''${CLAUDE_SKILL_DIR}/bin/prose-check, which the
    # store copy must hold, since /prose:setup cannot download into it.
    # --rules reads only the config file and --version nothing, so neither
    # needs the network.
    pc=${out}/plugins/prose/skills/prose/bin/prose-check
    [ -f "$pc" ] && [ -x "$pc" ]
    check "prose: skills/prose/bin/prose-check is in the marketplace and executable" $?
    mkdir -p home cfg/prose
    HOME=$PWD/home XDG_CONFIG_HOME=$PWD/cfg "$pc" --rules >rules.out 2>rules.err
    rc=$?
    cat rules.out rules.err
    [ "$rc" = 0 ] && grep -q '^No language rule is set' rules.out
    check "prose: prose-check --rules without a config prints that no rule is set (exit $rc)" $?
    echo '{"languageRule": "Write in English, for engineers."}' >cfg/prose/config.json
    HOME=$PWD/home XDG_CONFIG_HOME=$PWD/cfg "$pc" --rules >rules.out 2>rules.err
    rc=$?
    [ "$rc" = 0 ] && grep -qx 'Write in English, for engineers.' rules.out
    check "prose: prose-check --rules prints the configured language rule (exit $rc)" $?
    want=$(jq -r .prose <<<"$expected")
    got=$(HOME=$PWD/home "$pc" --version 2>&1)
    [ "$got" = "prose-check $want" ]
    check "prose: prose-check --version is its pin ($got, want $want)" $?

    HOME=$PWD/home ${
      lib.getExe self.packages.${system}.claude-code
    } plugin validate ${out} >validate.log 2>&1
    rc=$?
    cat validate.log
    check "claude plugin validate passes" $rc
    ! grep -q "declares version" validate.log
    check "claude plugin validate warns about no entry's version" $?

    [ "$fail" = 0 ] && touch "$out"
  ''
