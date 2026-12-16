# The options of ravnix.scripts refuse what the shell or systemd would read as
# syntax, and accept the unusual values that are right. Most of them become
# session variables, which home-manager writes as export NAME="value" without
# escaping (the check common-scripts-config reads that profile script), so a
# double quote, a dollar sign, a backtick or a backslash would reach the shell
# as code; a colon would split a list in two. Paths below the vault are
# relative and stay below it.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  eval = import ./helpers/eval.nix { inherit lib self; };
  template = ../../templates/default/me.nix;
  force = lib.mapAttrsRecursive (_: lib.mkForce);
  accepted =
    module:
    let
      e = eval [
        template
        (force module)
      ];
    in
    e.values.success && e.failed == [ ];

  scripts = attrs: { ravnix.scripts = attrs; };
  note = value: scripts { machineFacts.note = value; };
  roots = value: scripts { claudeTelemetry.conflictRoots = [ value ]; };
  dirs = value: scripts { claudeTelemetry.memoryDirs = [ value ]; };
  deck = attrs: scripts { ccnaDeck = attrs; };
  sap = attrs: scripts { sapDeck = attrs; };
  minimaxItem = value: scripts { cm.minimaxItem = value; };
  deepseekItem = value: scripts { cm.deepseekItem = value; };

  refused = {
    "a note path with a double quote" = note ''/srv/a"b.md'';
    "a note path with a dollar sign" = note "/srv/a$HOME.md";
    "a note path with a backtick" = note "/srv/a`id`.md";
    "a note path with a backslash" = note ''/srv/a\b.md'';
    "a relative note path" = note "notes/a.md";
    "a conflict root with a colon, which would be two roots" = roots "/srv/a:/srv/b";
    "a conflict root with a double quote" = roots ''/srv/"x"'';
    "a memory folder with a slash" = dirs "a/b";
    "a memory folder with a dollar sign" = dirs "$HOME";
    "a memory folder with a space" = dirs "a b";
    "a deck name with a double quote" = deck { deckName = ''My "deck"''; };
    "a deck name with a dollar sign" = deck { deckName = "$deck"; };
    "an empty deck name" = deck { deckName = ""; };
    # The deck name becomes a file name in the media folder.
    "a deck name with a slash" = deck { deckName = "a/b"; };
    "a deck name that climbs out of the media folder" = deck { deckName = "a/../../x"; };
    "a deck name of two dots" = deck { deckName = ".."; };
    "a deck name of one dot" = deck { deckName = "."; };
    "a deck name that starts with a dot, which would be a hidden file" = deck { deckName = ".deck"; };
    "a note prefix with a double quote" = deck { notePrefix = ''A"BC''; };
    "a note prefix with a dollar sign" = deck { notePrefix = "$ABC"; };
    "an empty note prefix" = deck { notePrefix = ""; };
    "a note prefix with a slash" = deck { notePrefix = "a/b"; };
    "a notes folder that is absolute" = deck { notesDir = "/srv/notes"; };
    "a notes folder that climbs out of the vault" = deck { notesDir = "../notes"; };
    "a media folder that climbs out in the middle" = deck { mediaDir = "a/../../b"; };
    "a notes folder with a dollar sign" = sap { notesDir = "Notes/$x"; };
    "an empty deck file" = sap { out = ""; };
    "a transactions base with a dollar sign" = sap { transactionsBase = "Notes/$x.base"; };
    "a transactions base that is absolute" = sap { transactionsBase = "/srv/Tx.base"; };
    "a transactions base that climbs out of the vault" = sap { transactionsBase = "../Tx.base"; };
    "an empty transactions base" = sap { transactionsBase = ""; };
    "a shortcuts note with a backtick" = sap { shortcutsNote = "Notes/`x`.md"; };
    "a minimax item with a double quote" = minimaxItem ''Model "plan" - API token'';
    "a minimax item with a dollar sign" = minimaxItem "Model plan - $HOME";
    "a minimax item with a backtick" = minimaxItem "Model plan - `id`";
    "a minimax item with a backslash" = minimaxItem ''Model plan \ token'';
    "a minimax item with a newline" = minimaxItem "Model plan -\ntoken";
    "an empty minimax item" = minimaxItem "";
    "a deepseek item with a double quote" = deepseekItem ''Model "plan" - API token'';
    "a deepseek item with a dollar sign" = deepseekItem "Model plan - $HOME";
    "a deepseek item with a backtick" = deepseekItem "Model plan - `id`";
    "a deepseek item with a backslash" = deepseekItem ''Model plan \ token'';
    "a deepseek item with a newline" = deepseekItem "Model plan -\ntoken";
    "an empty deepseek item" = deepseekItem "";
  };

  allowed = {
    "the template as it is" = { };
    "a note path with a percent sign, an apostrophe, a space and an umlaut" = note "/srv/100%/it's Küche.md";
    "a conflict root with a space" = roots "/srv/my notes";
    "a memory folder with a dot and an umlaut" = dirs "old.memory-Ü";
    "a deck name with a space, a percent sign and an umlaut" = deck { deckName = "Deck 100% für mich"; };
    "a notes folder two levels down, with a space" = deck { notesDir = "Notes/Card Deck"; };
    "a folder name that merely contains two dots" = deck { mediaDir = "a..b/c"; };
    "a deck name with a dot inside and a hyphen" = deck { deckName = "My CCNA v1.2 - 2026"; };
    "a note prefix of letters and digits" = deck { notePrefix = "XYZ2"; };
    "a deck name with two colons, as Anki nests decks" = deck { deckName = "Course::A"; };
    "a deck name that ends in two dots" = deck { deckName = "Deck.."; };
    "a transactions base at the root of the vault" = sap { transactionsBase = "Transactions.base"; };
    "a transactions base with an en dash and a space" = sap { transactionsBase = "Notes/Tx – list.base"; };
    "a shortcuts note with an en dash, as vault notes are named" = sap { shortcutsNote = "Notes/Shortcuts – table.md"; };
    "every deck setting null" = deck {
      notesDir = null;
      mediaDir = null;
      deckName = null;
      notePrefix = null;
    };
    "every SAP setting null" = sap {
      notesDir = null;
      shortcutsNote = null;
      transactionsBase = null;
      out = null;
    };
    "a minimax item with spaces, an apostrophe and a percent sign" =
      minimaxItem "Model plan's 100% token";
    "a minimax item as a UUID" = minimaxItem "00000000-0000-0000-0000-000000000000";
    "a minimax item null" = minimaxItem null;
    "a deepseek item with spaces, an apostrophe and a percent sign" =
      deepseekItem "Fallback model's 100% token";
    "a deepseek item as a UUID" = deepseekItem "00000000-0000-0000-0000-000000000000";
    "a deepseek item null" = deepseekItem null;
  };

  defaultPrefix = (eval [ template ]).config.ravnix.scripts.ccnaDeck.notePrefix;

  failures =
    lib.optional (defaultPrefix != "CCNA") "the note prefix defaults to ${toString defaultPrefix}, not CCNA"
    ++ lib.mapAttrsToList (what: _: "accepted ${what}") (lib.filterAttrs (_: accepted) refused)
    ++ lib.mapAttrsToList (what: _: "refused ${what}") (lib.filterAttrs (_: m: !(accepted m)) allowed);
in
pkgs.runCommand "options-scripts" { } (
  if failures == [ ] then
    ''
      echo ${toString (lib.length (lib.attrNames refused))} refused values are refused, ${toString (lib.length (lib.attrNames allowed))} allowed values are allowed
      touch "$out"
    ''
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
