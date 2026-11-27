# ravnix.nextcloud.exclude (R25): the patterns the Nextcloud clients leave
# out of the sync. The default keeps today's behavior (.git only); a pattern
# the client would silently never match, or silently skip as a comment, or
# read as something else than written, fails the build instead of leaving a
# file synced that was meant to stay local; and the unusual patterns that are
# right (a path with spaces and an umlaut, a directory-only pattern, a name
# that starts with two dots) are accepted.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  eval = import ../options/helpers/eval.nix { inherit lib self; };
  account = {
    url = "https://cloud.example.org";
    user = "alice";
    passwordItem = "item";
    folders = [ "/" ];
  };
  # The template's values, but for this account, replaced as a whole so that
  # what the template says about the exclude list does not get in.
  template = ../../templates/default/me.nix;
  with' = exclude: {
    ravnix.nextcloud = lib.mkForce (account // { inherit exclude; });
  };
  accepted =
    exclude:
    let
      e = eval [
        template
        (with' exclude)
      ];
    in
    e.values.success && e.failed == [ ];

  refused = {
    "an empty pattern" = [ "" ];
    "a pattern of spaces" = [ "   " ];
    "a leading slash, which the client never matches" = [ "/Documents/x" ];
    "a lone slash" = [ "/" ];
    "a .. component at the start" = [ "../x" ];
    "a .. component in the middle" = [ "Documents/../x" ];
    "a .. component at the end" = [ "Documents/.." ];
    "a bare .." = [ ".." ];
    "a . component, which never matches" = [ "Documents/./x" ];
    "a line break in the middle" = [ "a\nb" ];
    "a trailing line break" = [ "a\n" ];
    "a carriage return" = [ "a\rb" ];
    "a comment, which the client skips" = [ "# not a pattern" ];
    "the remove marker, which deletes local files" = [ "]Thumbs.db" ];
    "leading space, which the client trims" = [ " x" ];
    "trailing space, which the client trims" = [ "x " ];
    "one bad pattern among good ones" = [
      ".git"
      "/x"
    ];
  };

  allowed = {
    "the default's .git" = [ ".git" ];
    "no pattern at all" = [ ];
    "a path from the account root" = [ "Documents/Vault/.obsidian/plugins/remotely-save" ];
    "a wildcard" = [ "*.tmp" ];
    "a directory-only pattern" = [ "node_modules/" ];
    "a path with a space and an umlaut" = [ "Dokumente/Größe Übersicht/x" ];
    "a name that starts with two dots" = [ "..foo" ];
    "dots inside a component" = [ "x..y/z" ];
    "a space inside a pattern" = [ "a b" ];
    "several patterns" = [
      ".git"
      "Documents/x"
      "*.part"
    ];
  };

  default =
    (eval [
      template
      { ravnix.nextcloud = lib.mkForce account; }
    ]).config.ravnix.nextcloud.exclude;

  failures =
    lib.optional (default != [ ".git" ]) "the default is ${builtins.toJSON default}, not [ \".git\" ]"
    ++ lib.mapAttrsToList (what: _: "accepted ${what}") (lib.filterAttrs (_: accepted) refused)
    ++ lib.mapAttrsToList (what: _: "refused ${what}") (lib.filterAttrs (_: e: !(accepted e)) allowed);
in
pkgs.runCommand "workbench-nextcloud-exclude-options" { } (
  if failures == [ ] then
    "touch $out"
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
