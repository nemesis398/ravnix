# galdr's marketplace.json names a ref (or, for obsidian, a commit) for
# every leaf plugin, and this flake pins each leaf as an input of its own,
# which lib/galdr-marketplace.nix copies into the store marketplace. The two
# must agree, or Claude Code would get a leaf that galdr's release was not
# made with: for each leaf, the ref its input has in flake.lock (the
# original ref, or the locked rev for a source pinned by commit) equals the
# ref or sha galdr names. A fixture marketplace with one ref moved must fail,
# with a message that names the plugin and both refs.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  lock = builtins.fromJSON (builtins.readFile ../../flake.lock);
  inherit (self.packages.${system}.galdr-marketplace.passthru) leaves;

  # The lock node of a root input, by the name flake.nix gives it.
  node = input: lock.nodes.${lock.nodes.root.inputs.${input}};

  # mismatches <marketplace.json, parsed>: one message per leaf whose pin in
  # galdr and in flake.lock disagree, or that has no input here.
  mismatches =
    marketplace:
    lib.concatMap (
      p:
      let
        src = p.source;
        pin = src.ref or src.sha or null;
        input = leaves.${p.name}.input or null;
        locked =
          if src.source == "git-subdir" then (node input).locked.rev or null else (node input).original.ref or null;
      in
      if builtins.isString src then
        [ ]
      else if input == null || !(lock.nodes.root.inputs ? ${input}) then
        [ "galdr pins ${p.name} at ${toString pin}, but this flake has no input for it" ]
      else if pin != locked then
        [ "galdr pins ${p.name} at ${toString pin}, but flake.lock has ${input} at ${toString locked}" ]
      else
        [ ]
    ) marketplace.plugins;

  real = mismatches (
    builtins.fromJSON (builtins.readFile "${inputs.galdr}/.claude-plugin/marketplace.json")
  );
  moved = mismatches (builtins.fromJSON (builtins.readFile ./fixtures/galdr/marketplace-moved.json));

  checks = [
    {
      name = "every leaf's ref in flake.lock is the one galdr's marketplace.json names (${toString real})";
      ok = real == [ ];
    }
    {
      name = "the fixture with prose moved fails, naming the plugin and both refs (${toString moved})";
      ok =
        lib.length moved == 1
        && lib.all (s: lib.hasInfix s (lib.head moved)) [
          "prose"
          "v0.1.1"
          "v0.1.2"
        ];
    }
    {
      name = "every leaf of galdr's marketplace.json has an input here";
      ok = lib.all (p: builtins.isString p.source || leaves ? ${p.name}) (
        builtins.fromJSON (builtins.readFile "${inputs.galdr}/.claude-plugin/marketplace.json")
      ).plugins;
    }
  ];
in
pkgs.runCommand "claude-galdr-pins" { } ''
  set +e
  fail=0
  ${lib.concatMapStrings (c: ''
    if ${if c.ok then "true" else "false"}; then echo ${lib.escapeShellArg "  ok   ${c.name}"}; else echo ${lib.escapeShellArg "  FAIL ${c.name}"}; fail=1; fi
  '') checks}
  [ "$fail" = 0 ] && touch "$out"
''
