# galdr as a Claude Code marketplace in the store: galdr's own
# marketplace.json with every source a directory of this output, so Claude
# Code installs each plugin from the store and fetches nothing.
#
# galdr's marketplace.json points its leaf plugins at their own
# repositories (a github source with a ref, obsidian a git-subdir with a
# commit). This flake pins each leaf as an input at that same ref, and the
# check claude-galdr-pins fails when the two disagree. Here each leaf input
# (for obsidian, the plugins/obsidian subdirectory of its repository) is
# copied to plugins/<name>, beside galdr's own plugins/galdr and plugins/lead,
# and its entry gets source ./plugins/<name>.
#
# Every entry carries `version`, the ref of its pin (a leaf's ref,
# obsidian's commit, galdr's own version for galdr and lead), because Claude
# Code refreshes a cached plugin only when its version changes: a bump of a
# pin has to reach a plugin that is already installed.
#
# A plugin galdr adds that has no input here, or a source of a kind this
# file does not know, fails the evaluation by name.
#
# passthru.leaves names the input of each leaf, for the pins check.
{
  pkgs,
  lib,
  inputs,
}:
let
  upstream = builtins.fromJSON (builtins.readFile "${inputs.galdr}/.claude-plugin/marketplace.json");
  galdrVersion =
    (builtins.fromJSON (builtins.readFile "${inputs.galdr}/plugins/galdr/.claude-plugin/plugin.json"))
    .version;

  # Each leaf, by plugin name: its input and the directory of the plugin in it.
  leaves = {
    prose.input = "galdr-prose";
    conventional-commits.input = "galdr-conventional-commits";
    handoff.input = "galdr-handoff";
    journal.input = "galdr-journal";
    ai-memory.input = "galdr-ai-memory";
    simplify-changes.input = "galdr-simplify-changes";
    conscience.input = "galdr-conscience";
    obsidian = {
      input = "obsidian-skills";
      subdir = "plugins/obsidian";
    };
  };

  # One plugin: where its files come from, and its entry as it is written.
  plugin =
    p:
    let
      src = p.source;
      leaf =
        leaves.${p.name}
          or (throw "lib/galdr-marketplace.nix: galdr lists the plugin ${p.name}, which has no input in this flake; pin it in flake.nix and add it to `leaves` here");
      input =
        inputs.${leaf.input}
          or (throw "lib/galdr-marketplace.nix: the input ${leaf.input} of the plugin ${p.name} is missing from this flake");
      fromLeaf = {
        dir = if leaf ? subdir then "${input}/${leaf.subdir}" else "${input}";
        version =
          if src.source == "github" then
            src.ref
          else if src.source == "git-subdir" then
            src.sha
          else
            throw "lib/galdr-marketplace.nix: the plugin ${p.name} has a source of kind ${src.source}, which this file does not know";
      };
      from =
        if builtins.isString src then
          {
            dir = "${inputs.galdr}/${lib.removePrefix "./" src}";
            version = galdrVersion;
          }
        else
          fromLeaf;
    in
    {
      inherit (p) name;
      inherit (from) dir;
      entry = p // {
        source = "./plugins/${p.name}";
        inherit (from) version;
      };
    };

  plugins = map plugin upstream.plugins;
  marketplace = pkgs.writeText "marketplace.json" (
    builtins.toJSON (upstream // { plugins = map (p: p.entry) plugins; })
  );
in
pkgs.runCommand "galdr-marketplace"
  {
    nativeBuildInputs = [ pkgs.jq ];
    passthru = { inherit leaves; };
  }
  ''
    mkdir -p "$out/.claude-plugin" "$out/plugins"
    jq . ${marketplace} >"$out/.claude-plugin/marketplace.json"
    ${lib.concatMapStrings (p: ''
      # cp keeps the modes, so a hook stays executable.
      cp -r ${lib.escapeShellArg p.dir} "$out/plugins/${p.name}"
      chmod -R u+w "$out/plugins/${p.name}"
      if [ ! -f "$out/plugins/${p.name}/.claude-plugin/plugin.json" ]; then
        echo "galdr-marketplace: ${p.name} holds no .claude-plugin/plugin.json" >&2
        exit 1
      fi
    '') plugins}
  ''
