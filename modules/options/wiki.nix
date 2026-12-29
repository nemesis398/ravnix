# The generated parts of the notes vault, which ravnix-wiki writes on the
# server (modules/glue/wiki.nix, tools/ravnix-wiki).
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  # What the tool takes for a text: one line, and not only blanks.
  line = types.strMatching "[^[:cntrl:]]*[^[:cntrl:][:space:]][^[:cntrl:]]*";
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

    leftovers = {
      enable = mkOption {
        type = types.bool;
        default = false;
        example = true;
        description = ''
          Whether the night's run ends with one more step, for notes that a
          program without access to git left in the vault: it commits every
          note, canvas, base, picture and PDF that is changed or new and that
          nobody touched for `hours`, and lists in the night's log note which
          notes changed since the last night without a line in the log. It
          never commits a deletion, a conflicted copy of the file sync or a
          file above 20 MiB, but lists them, and leaves alone what is in a
          folder whose name starts with a dot. The version in the work tree is
          committed, whatever is staged of the file. A file whose commit is
          refused is left out with a warning and stays staged if git had staged
          it, and the rest is committed (`tools/ravnix-wiki/README.md`). It
          needs `ravnix.wiki.enable`. Off, the default, because it commits
          files that others wrote.
        '';
      };

      hours = mkOption {
        type = types.ints.between 1 720;
        default = 6;
        example = 12;
        description = ''
          How many hours a file must have been left alone, by its
          modification time, before it is committed.
        '';
      };

      unlisted = mkOption {
        type = types.listOf line;
        default = [ ];
        example = [ "Reports/weekly" ];
        description = ''
          Folders of the vault, as paths from its root, whose notes a program
          writes: they are committed and never listed, neither as changed nor
          as deleted. The same goes for `Topics/` and for notes with a
          `generated:` property anyway. In `Log/` and for `Index.md` only a
          deletion is listed.
        '';
      };
    };

    digest = {
      enable = mkOption {
        type = types.bool;
        default = false;
        example = true;
        description = ''
          Whether the server also posts one message a day to a Matrix room:
          at most 600 words, written by a language model, about what the
          vault's log notes (`Log/`) say was done since the last one. It
          needs `ravnix.wiki.enable` and a room for `topic`. The lines of
          the log go to the server at `model.url`. With the Bitwarden vault
          locked on the server the digest waits, and is tried again every
          hour (`tools/ravnix-wiki/README.md`). Off, the default, because it
          sends what the notes say to another machine.
        '';
      };

      time = mkOption {
        type = types.nonEmptyStr;
        default = "21:00";
        example = "Mon..Fri 18:30";
        description = ''
          When the digest is made (a systemd calendar event, in the server's
          time zone). The timer is Persistent.
        '';
      };

      topic = mkOption {
        type = types.enum (lib.attrNames config.ravnix.matrix.rooms);
        default = "services";
        example = "updates";
        description = "The topic of `ravnix.matrix.rooms` whose room gets the digest.";
      };

      poster = mkOption {
        type = types.nullOr types.path;
        default = null;
        example = lib.literalExpression ''pkgs.writeShellScript "keep-digest" "cat >~/digest.md"'';
        description = ''
          A program that takes the digest instead of `ravnix-notify`, for one
          that goes into a file or another chat. It runs as
          `PROGRAM --topic TOPIC -` with the message on standard input. Exit
          status 0 says that the message is out, 75 that it may go out later;
          any other leaves its lines to the next digest. With a program here
          the digest needs no room. Null, the default, posts to the room.
        '';
      };

      model = {
        url = mkOption {
          type = types.strMatching ''https?://[^/[:cntrl:][:space:]"\][^[:cntrl:][:space:]"\]*'';
          default = "https://api.anthropic.com/v1/messages";
          example = "http://llm.example.org:8080/v1/messages";
          description = ''
            The whole address of the Messages API that writes the text. A
            llama.cpp server of yours answers the same requests. It must
            start with `https://` unless `keyItem` is null.
          '';
        };

        name = mkOption {
          type = line;
          default = "claude-sonnet-5-5";
          example = "my-local-model";
          description = "The model's name at that address.";
        };

        keyItem = mkOption {
          type = types.nullOr line;
          default = "Anthropic - API key (ravnix-wiki)";
          example = null;
          description = ''
            The name of the Bitwarden item whose password is the API's key.
            Only the name is here: the tool asks rbw for the key each time.
            With a name here, `url` must start with `https://`, or the key
            would go out in clear text. Set it to null for a server that
            wants no key.
          '';
        };

        thinking = mkOption {
          type = types.nullOr line;
          default = "between_tools";
          example = "disabled";
          description = ''
            The `type` of the request's `thinking`, or null to leave it out.
            The default makes Claude Sonnet 5.5 answer without thinking first;
            other models refuse it.
          '';
        };

        effort = mkOption {
          type = types.nullOr line;
          default = "low";
          example = null;
          description = "The `effort` of the request's `output_config`, or null to leave it out.";
        };
      };
    };

    search = {
      enable = mkOption {
        type = types.bool;
        default = false;
        example = true;
        description = ''
          Whether the server keeps a search index of the vault with qmd, and
          refreshes it every minute (`ravnix-wiki refresh`): the notes that
          changed get their embedding from the server at `embed`, which is
          sent their text, and after a change `Index.md` is written and
          `vault-check` runs. `ravnix-wiki search QUESTION` asks the index.
          It needs `ravnix.wiki.enable` and `embed`.
        '';
      };

      embed = mkOption {
        type = types.nullOr (
          types.strMatching ''https?://[^/[:cntrl:][:space:]"\][^[:cntrl:][:space:]"\]*#[^[:cntrl:][:space:]"\]+''
        );
        default = null;
        example = "http://llm.example.org:8081/v1#qwen3-embedding-0.6b";
        description = ''
          The OpenAI-compatible server that makes the embeddings, as the base
          of its API, a `#`, and the model's name there. Give it a window of
          4096 tokens: a passage it refuses keeps others from their
          embedding. A new server or model means new embeddings for every
          note: `qmd embed --force`.
        '';
      };

      also = mkOption {
        type = types.listOf line;
        default = [ ];
        example = [ "Ideas" ];
        description = ''
          Folders at the vault's root that are searched beside the areas of
          `.ravnix-wiki.json`. Folders named `archive`, the log notes and
          drawings are never searched unless asked for.
        '';
      };

      records = mkOption {
        type = types.listOf line;
        default = [ ];
        example = [ "Sessions" ];
        description = ''
          Folders at the vault's root whose notes are found only by
          `ravnix-wiki search -c records`.
        '';
      };

      model = {
        url = mkOption {
          type = types.nullOr (
            types.strMatching ''https?://[^/[:cntrl:][:space:]"\][^[:cntrl:][:space:]"\]*''
          );
          default = null;
          example = "http://llm.example.org:8082";
          description = ''
            A llama.cpp server in router mode, without `/v1`. `ravnix-wiki
            search` sends it the question first and looks for notes like the
            one its model describes, which finds notes that share no word with
            the question. It waits five seconds at most, uses the model only
            when it is loaded, and has it loaded only while no other model is,
            so a job on the same server keeps its own. Otherwise the search
            goes without it, and `~/.local/state/ravnix-wiki/search-log` says
            why. Null searches without a model.
          '';
        };

        name = mkOption {
          type = types.nullOr line;
          default = null;
          example = "granite-4.1-8b";
          description = "The model's name at `model.url`. Both are set, or neither.";
        };
      };

      rerankModel = mkOption {
        type = types.nullOr line;
        default = null;
        example = "/home/me/models/qwen3-reranker-0.6b-q8_0.gguf";
        description = ''
          The file of qmd's reranker. `ravnix-wiki search` never uses it. It is
          for `qmd query` by hand, which downloads its own when this is null.
        '';
      };

      expansionModel = mkOption {
        type = types.nullOr line;
        default = null;
        example = "/home/me/models/qmd-query-expansion-1.7B-q4_k_m.gguf";
        description = "The file of qmd's query expansion, as `rerankModel`.";
      };
    };
  };
}
