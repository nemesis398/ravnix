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
# Every plugin carries its pin as `version`, because Claude Code refreshes a
# cached plugin only when its version changes, and takes that version from
# the plugin's .claude-plugin/plugin.json, not from the marketplace entry: a
# bump of a pin has to reach a plugin that is already installed. So the
# copied plugin.json gets it, and the entry the same string:
#   - a leaf at the tag vX.Y.Z: X.Y.Z, which its own plugin.json must say
#     already (else the evaluation fails naming it: a tag whose plugin.json
#     was not bumped is a release Claude Code would not see);
#   - galdr and lead, which galdr releases together: their own version and
#     `+galdr.<the short commit of the galdr input>`. The commit and not the
#     tag: an input does not carry its ref, and this flake's flake.lock is
#     not the one in force where a consumer overrides or follows the input.
#   - obsidian, pinned at a commit: its own version and `+<the first seven
#     characters of the commit>`.
#
# A plugin may need programs that its own installer downloads into the plugin
# folder, which the read-only store copy cannot take: those are built here
# and placed where the plugin looks (`programs`). prose's skill runs
# ${CLAUDE_SKILL_DIR}/bin/prose-check, which /prose:setup would fetch; it is
# built from the galdr-prose input (packages/prose-check), at the version of
# its plugin.json.
#
# A plugin galdr adds that has no input here, or a source of a kind this
# file does not know, fails the evaluation by name.
#
# passthru.leaves names the input of each leaf, for the pins check, and
# passthru.plugins the names of all plugins, for the settings' enabledPlugins.
{
  pkgs,
  lib,
  inputs,
}:
let
  upstream = builtins.fromJSON (builtins.readFile "${inputs.galdr}/.claude-plugin/marketplace.json");
  own = dir: (builtins.fromJSON (builtins.readFile "${dir}/.claude-plugin/plugin.json")).version;
  galdrRev =
    inputs.galdr.shortRev or inputs.galdr.dirtyShortRev
      or (throw "lib/galdr-marketplace.nix: the galdr input carries no commit (shortRev)");

  # Each leaf, by plugin name: its input and the directory of the plugin in it.
  leaves = {
    prose.input = "galdr-prose";
    conventional-commits.input = "galdr-conventional-commits";
    handoff.input = "galdr-handoff";
    journal.input = "galdr-journal";
    ai-memory.input = "galdr-ai-memory";
    mimir.input = "galdr-mimir";
    simplify-changes.input = "galdr-simplify-changes";
    conscience.input = "galdr-conscience";
    ariadne.input = "galdr-ariadne";
    brokkr.input = "galdr-brokkr";
    diagram.input = "galdr-diagram";
    saga.input = "galdr-saga";
    obsidian = {
      input = "obsidian-skills";
      subdir = "plugins/obsidian";
    };
  };

  # The programs each plugin gets, by plugin name: their path in the plugin
  # and the file that goes there.
  programs = {
    prose."skills/prose/bin/prose-check" = lib.getExe (
      pkgs.callPackage ../packages/prose-check { proseSrc = inputs.galdr-prose; }
    );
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
      leafDir = if leaf ? subdir then "${input}/${leaf.subdir}" else "${input}";
      fromLeaf = {
        dir = leafDir;
        version =
          if src.source == "github" then
            let
              tagged = lib.removePrefix "v" src.ref;
            in
            if !(lib.hasPrefix "v" src.ref) then
              throw "lib/galdr-marketplace.nix: the plugin ${p.name} is pinned at ${src.ref}, which is no tag vX.Y.Z"
            else if own leafDir != tagged then
              throw "lib/galdr-marketplace.nix: the plugin ${p.name} is pinned at ${src.ref}, but its .claude-plugin/plugin.json says version ${own leafDir}; Claude Code would not see the release"
            else
              tagged
          else if src.source == "git-subdir" then
            "${own leafDir}+${builtins.substring 0 7 src.sha}"
          else
            throw "lib/galdr-marketplace.nix: the plugin ${p.name} has a source of kind ${src.source}, which this file does not know";
      };
      from =
        if builtins.isString src then
          let
            dir = "${inputs.galdr}/${lib.removePrefix "./" src}";
          in
          {
            inherit dir;
            version = "${own dir}+galdr.${galdrRev}";
          }
        else
          fromLeaf;
    in
    {
      inherit (p) name;
      inherit (from) dir version;
      programs = programs.${p.name} or { };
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
    passthru = {
      inherit leaves;
      plugins = map (p: p.name) plugins;
    };
  }
  ''
    mkdir -p "$out/.claude-plugin" "$out/plugins"
    jq . ${marketplace} >"$out/.claude-plugin/marketplace.json"
    ${lib.concatMapStrings (p: ''
      # cp keeps the modes, so a hook stays executable.
      cp -r ${lib.escapeShellArg p.dir} "$out/plugins/${p.name}"
      chmod -R u+w "$out/plugins/${p.name}"
      pj="$out/plugins/${p.name}/.claude-plugin/plugin.json"
      if [ ! -f "$pj" ]; then
        echo "galdr-marketplace: ${p.name} holds no .claude-plugin/plugin.json" >&2
        exit 1
      fi
      jq --arg v ${lib.escapeShellArg p.version} '.version = $v' "$pj" >plugin.json
      mv plugin.json "$pj"
      ${lib.concatStrings (
        lib.mapAttrsToList (path: file: ''
          install -Dm755 ${lib.escapeShellArg file} "$out/plugins/${p.name}/"${lib.escapeShellArg path}
        '') p.programs
      )}
    '') plugins}
  ''
