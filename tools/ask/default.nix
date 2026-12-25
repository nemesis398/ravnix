# ask: answers a question about a notes vault with a local model (README.md).
{
  buildOdinTool,
  lib,
  pkgs,
  ...
}:
let
  # The stand-in for ravnix-wiki in the bench: it prints what a search found.
  # The pauses give the program's end and its two closed pipes one order, so
  # both runs of the bench take the same steps.
  search = pkgs.writeShellScript "ask-bench-search" ''
    printf 'Garden/Apples.md\nGarden/Compost.md\nKitchen/Bread.md\n'
    ${pkgs.coreutils}/bin/sleep 0.3
    exec 1>&-
    ${pkgs.coreutils}/bin/sleep 0.3
    exec 2>&-
    ${pkgs.coreutils}/bin/sleep 0.3
  '';
  config = pkgs.writeText "ask-bench.json" (
    builtins.toJSON {
      wiki = "${search}";
      search = "search.json";
      vault = "vault";
      modelUrl = "http://127.0.0.1:9";
      searx = null;
      open = "xdg-open";
      refreshMs = 0;
    }
  );
in
buildOdinTool {
  name = "ask";
  src = ./.;
  odinFlags = [
    "-define:CURL=${lib.getExe pkgs.curl}"
    "-define:GETENT=${lib.getExe pkgs.getent}"
    "-define:TIMEOUT=${pkgs.coreutils}/bin/timeout"
  ];
  # It reads, cuts and ranks the notes in bench/vault, without the model.
  benchArgs = [
    "--sources"
    "--config"
    "${config}"
    "When do the apples need compost, and how much of it?"
  ];
}
