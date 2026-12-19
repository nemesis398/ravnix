# The conversations with the agents, which ravnix-raw keeps
# (modules/glue/raw.nix, tools/ravnix-raw).
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options.ravnix.raw = {
    enable = mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = ''
        Whether the conversations with Claude Code and Antigravity's `agy`
        are kept on the server: one Markdown file per session with what you
        typed, what the agent answered, and one line per tool call. The
        server keeps its own every night; a laptop with this on masks its own
        and hands them to the server every hour, over `ravnix.serverAccess`.
        Claude Code deletes its own transcripts after 30 days. Secrets that
        gitleaks finds are masked before a file is written
        (`tools/ravnix-raw/README.md`). Off, the default, because the files
        say what you said.
      '';
    };

    dir = mkOption {
      type = types.nullOr (types.strMatching ''/[^[:cntrl:]"\]*[^/[:cntrl:]"\]'');
      default = null;
      example = "/home/alice/raw";
      description = ''
        Where they go on the server: an absolute path, in no folder that is synced or
        shared, because a secret that nothing marks as one stays in the text.
        With `ravnix.wiki.search.enable` they are searched by
        `ravnix-wiki search -c raw`, and the embedding server gets their
        text.
      '';
    };

    time = mkOption {
      type = types.nonEmptyStr;
      default = "03:00";
      example = "22:30";
      description = ''
        When the server's timer runs (a systemd calendar event, in its time
        zone). It is Persistent: a run missed while the server was off
        happens when it is back.
      '';
    };
  };
}
