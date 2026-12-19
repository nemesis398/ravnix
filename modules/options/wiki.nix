# The generated parts of the notes vault, which ravnix-wiki writes on the
# server (modules/glue/wiki.nix, tools/ravnix-wiki).
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options.ravnix.wiki = {
    enable = mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = ''
        Whether a timer on the server writes the generated parts of the
        vault, `ravnix.link.vault`, which must be set: `Index.md`, one
        marked block at the end of each hub note, the notes in `Topics/`,
        and a line for each run in `Log/Log YYYY-MM-DD – night.md`. It
        writes nothing else, and every run commits what it wrote through
        `vault-commit`. Which folders it reads is in `.ravnix-wiki.json` at
        the vault's root (`tools/ravnix-wiki/README.md`); without that file
        a run fails and writes nothing but its log line. Off, the default,
        because it writes into your notes. The laptop ignores it: its copy
        of the vault gets the files through the file sync.
      '';
    };

    times = mkOption {
      type = types.nonEmptyListOf types.nonEmptyStr;
      default = [ "03:30" ];
      example = [
        "03:30"
        "13:00"
      ];
      description = ''
        When the timer runs (systemd calendar events, in the server's time
        zone). It is Persistent: a run missed while the server was off
        happens when it is back.
      '';
    };
  };
}
