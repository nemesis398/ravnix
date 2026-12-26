# ask, the offline helper on the laptop, which answers questions about the
# vault with a model on the machine itself (modules/desktop/ask.nix).
{
  config,
  lib,
  options,
  ...
}:
let
  inherit (lib) mkOption types;
  ravnix = import ./types.nix { inherit lib; };
  cfg = config.ravnix.ask;

  # The two models and their servers, which have the same settings each.
  server = what: example: {
    file = mkOption {
      type = types.nullOr ravnix.absolutePath;
      default = null;
      inherit example;
      description = ''
        The GGUF file of ${what}, which `ravnix.ask.enable` needs. An absolute
        path in a string: the file is read when the server starts and never
        copied into the Nix store. A file of this size belongs outside the
        backup, for example in `~/.local/share/ask/`.
      '';
    };

    args = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [
        "-ngl"
        "99"
      ];
      description = ''
        Further arguments of the `llama-server` that runs ${what}, one string
        each: which device, how many layers on it, the size of the context.
        The file, the address, the port and who may ask are set by ravnix, after
        these. The server can read your home, and in it writes only `~/.cache/ask`.
      '';
    };

    readAhead = mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = ''
        Whether the whole `file` is read into memory while the server starts.
        Without it, a large model whose layers stay in RAM is fetched from the
        disk piece by piece during the first answer: with 13 GB the first word
        came after 54 seconds, and with it after 25. It needs that much free
        memory, and of a model in several files it reads only `file`.
      '';
    };
  };
in
{
  options.ravnix.ask = {
    enable = mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = ''
        Whether the laptop has `ask`, which answers questions about the vault,
        `ravnix.link.vault`, with a model on the machine itself, without a
        network. The laptop then indexes the vault for itself, every 15 minutes
        on mains power, and keeps two sockets on 127.0.0.1: 8081 for the
        embedding model and 8099 for the model that answers. A model is loaded
        at the first request and leaves memory after `idle`. It needs
        `embed.file`, `model.file` and the vault, whose
        `.ravnix-wiki.json` says which folders are searched;
        `ravnix.wiki.search.also` and `records` add to them, as on the server.
      '';
    };

    embed = server "the embedding model" "/home/alice/.local/share/ask/embed.gguf";
    model = server "the model that answers" "/home/alice/.local/share/ask/model.gguf" // {
      command = mkOption {
        type = types.nullOr (types.uniq (types.functionTo (types.listOf types.str)));
        default = null;
        example = lib.literalExpression ''
          port: [ "/path/to/server" "--host" "127.0.0.1" "--port" port ]
        '';
        description = ''
          Another server in place of `llama-server`, for the model that answers:
          a function from the port, a string, to the whole command, one string
          each. The server must answer `/health` with 200 as soon as the model is
          loaded and not before, within two minutes, and `/v1/chat/completions`
          as `llama-server` does, thoughts in `reasoning_content`. It runs in the
          same sandbox and stops after `idle` like the other.

          Then `args` and the address that ravnix sets are not used: the command
          itself has to listen on 127.0.0.1 alone, refuse web pages, and show
          nobody what the server works on. `file` is still needed, and
          `readAhead` reads it.
        '';
      };
    };

    idle = mkOption {
      type = types.strMatching "infinity|[1-9][0-9]*(ms|s|min|h)?( [1-9][0-9]*(ms|s|min|h))*";
      default = "10min";
      example = "30min";
      description = ''
        How long a model stays in memory after its last request (a systemd time
        span).
      '';
    };

    think = mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = ''
        Whether the model thinks before it answers. In a comparison on 36
        questions, 32 answers were good without thinking and 32 with it; the
        median of the whole answer was 12.4 s without and 17.9 s with thinking,
        on one laptop with an RTX 4050. `ask --think` and `ask --quick` switch
        it for one question or the start of a chat, and Ctrl+R in the chat for
        the questions that follow.
      '';
    };

    key = mkOption {
      type = types.nullOr (types.strMatching "[A-Za-z0-9_$+]+");
      default = null;
      example = "$mod+i";
      description = ''
        The Sway key that opens `ask` in a floating terminal, or null for none.
      '';
    };
  };

  # Here and not in the desktop module, which the server does not import: a
  # me.nix that both hosts read would switch nothing on there, without a word.
  # NixOS alone says it (environment is its own), or home-manager, which gets
  # the same values, would say it a second time.
  config.assertions =
    lib.optional (options ? environment && cfg.enable && config.ravnix.shape == "server")
      {
        assertion = false;
        message = "ravnix.ask.enable is for the laptop: the server has no ask. Set it in the laptop's own module, not in one that both hosts read.";
      };
}
