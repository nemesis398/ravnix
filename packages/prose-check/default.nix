# prose-check, the checker of galdr's prose skill, built from the prose
# repository with ravnix's Odin (lib/odin.nix). The skill runs
# ${CLAUDE_SKILL_DIR}/bin/prose-check, which /prose:setup downloads into the
# plugin folder; the store marketplace (lib/galdr-marketplace.nix) is
# read-only, so it builds the checker here and places it there instead.
#
# The build is the prose Makefile's `make build`: `odin build src` with
# -vet -o:speed -microarch:x86-64-v2 (lib/odin.nix's flags, which are the
# same) and -define:PROSE_VERSION=<the version in its plugin.json>. It links
# libcurl (vendor:curl, for LanguageTool) and zlib.
#
# `proseSrc` is the prose repository (not `src`, which callPackage would fill
# with the nixpkgs package of that name). lib/galdr-marketplace.nix passes the flake's
# galdr-prose input; as pkgs.ravnix.prose-check, called with no arguments, it
# is the galdr-prose node that this flake's flake.lock locks, which is the
# same store path, so nothing is fetched.
{
  pkgs,
  lib,
  stdenv,
  curl,
  zlib,
  removeReferencesTo,
  proseSrc ?
    let
      lock = builtins.fromJSON (builtins.readFile ../../flake.lock);
    in
    builtins.fetchTree lock.nodes.${lock.nodes.root.inputs.galdr-prose}.locked,
}:
let
  odin = import ../../lib/odin.nix { inherit pkgs lib; };
  version = (lib.importJSON "${proseSrc}/.claude-plugin/plugin.json").version;
in
stdenv.mkDerivation {
  pname = "prose-check";
  inherit version;
  src = proseSrc;
  nativeBuildInputs = [
    odin.odin
    removeReferencesTo
  ];
  buildInputs = [
    curl
    zlib
  ];
  buildPhase = ''
    runHook preBuild
    export HOME="$TMPDIR"
    odin build src -out:prose-check -vet -o:speed -microarch:x86-64-v2 \
      -define:PROSE_VERSION=${lib.escapeShellArg version}
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    install -Dm755 prose-check "$out/bin/prose-check"
    runHook postInstall
  '';
  # As in lib/odin.nix: the paths of odin's core library that a panic names
  # are a store reference that would keep the whole toolchain alive.
  postFixup = ''
    remove-references-to -t ${odin.odin} "$out/bin/prose-check"
  '';
  disallowedRequisites = odin.toolchain;
  meta = {
    description = "The checker of galdr's prose skill";
    mainProgram = "prose-check";
    platforms = [ "x86_64-linux" ];
    license = lib.licenses.mit;
  };
}
