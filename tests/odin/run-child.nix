# The tools that start programs hold a runner each, a copy with its own
# additions, because a tool is one directory (tools/README.md). This asks all
# of them the same questions (fixtures/run-child/main.odin): that a program
# they start does not inherit an ignored SIGPIPE, and that one whose end
# nobody knows is no success. A new tools/NAME/child.odin has to be asked too.
{ pkgs, lib, ... }:
let
  inherit (import ../../lib/odin.nix { inherit pkgs lib; }) odin;
  tools = ../../tools;
  asked = [
    "ask"
    "claude-roll"
    "ravnix-notify"
    "ravnix-restic-job"
    "ravnix-tap-ask" # popup.odin
    "ravnix-update"
    "ravnix-wiki"
  ];
  # Its run_child needs the tool's whole configuration, raises no SIGPIPE (the
  # input is a file in memory) and gives 127 for an end that nobody knows.
  other = [ "energy" ];
  holders = lib.filter (name: builtins.pathExists (tools + "/${name}/child.odin")) (
    lib.attrNames (builtins.readDir tools)
  );
  missed = lib.subtractLists (asked ++ other) holders;
  src = lib.fileset.toSource {
    root = tools;
    # The whole directory, because a tool may #load a file that is no Odin.
    fileset = lib.fileset.unions (map (name: tools + "/${name}") asked);
  };
in
if missed != [ ] then
  throw "tests/odin/run-child.nix does not ask ${lib.concatStringsSep ", " missed}, which holds a child.odin"
else
  pkgs.runCommand "odin-run-child" { nativeBuildInputs = [ odin ]; } ''
    export HOME="$TMPDIR"
    ln -s ${src} tools
    cp -r ${./fixtures/run-child} check
    odin build check -out:run -microarch:x86-64-v2 -vet
    ./run ${lib.getExe pkgs.bash} | tee "$out"
  ''
