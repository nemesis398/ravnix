# ravnix-wiki: writes the generated parts of a notes vault (README.md).
{
  buildOdinTool,
  lib,
  pkgs,
  ...
}:
buildOdinTool {
  name = "ravnix-wiki";
  src = ./.;
  tests = ./tests;
  bench = ./bench;
  # Odin's core has no TLS, so curl asks the model for the digest.
  # The step leftovers asks git what is not committed.
  odinFlags = [
    "-define:CURL=${lib.getExe pkgs.curl}"
    "-define:GIT=${lib.getExe pkgs.gitMinimal}"
  ];
  # A dry run in the small vault in bench/ writes one log note and commits it
  # through true, which needs no PATH.
  benchArgs = [
    "--vault"
    "vault"
    "--state"
    "state"
    "--commit"
    "${pkgs.coreutils}/bin/true"
    "run"
    "--dry-run"
  ];
}
