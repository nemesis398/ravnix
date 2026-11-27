# The shell functions ported from the Fedora .bashrc (modules/common/bash/),
# run against stand-ins for the tools they call: git is real, and rbw, odin,
# sudo, xdg-open, bat and chafa log what they are given. The scenarios are in
# helpers/functions.test.bash.
#
# And the list of secrets those tests stand in for, as scripts.nix writes it:
# ~/.config/ravnix/secret-env, two comment lines and one "NAME=item" a line
# with no value, which the bashrc names by that path before the functions,
# and no table of secrets in the bashrc itself.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  hm = import ./helpers/hm.nix {
    inherit
      self
      inputs
      pkgs
      lib
      ;
  };
  listOf = c: c.xdg.configFile."ravnix/secret-env";
  base = (hm [ ]).config;
  withSecrets =
    (hm [
      {
        ravnix.shell.secretEnv = {
          PLANE_TOKEN = "Plane - token (it's here) = A";
          OTHER_TOKEN = "Other";
        };
      }
    ]).config;
  # An item with a line break would start a line of its own in the list.
  breaks =
    item:
    let
      list = listOf (hm [ { ravnix.shell.secretEnv.A_TOKEN = item; } ]).config;
    in
    !(builtins.tryEval list.text).success;
  # What ravnix.shell.secretEnv refuses, as its own message lists it: the
  # names, and each family as PREFIX*. Read from the option, so that the list
  # parser of secrets.bash is held to the option's list and not to a copy.
  eval = import ../options/helpers/eval.nix { inherit lib self; };
  refusal = lib.findFirst (lib.hasInfix "read themselves") null (
    eval [ { ravnix.shell.secretEnv.PATH = "item"; } ]
  ).failed;
  reserved = lib.splitString ", " (lib.head (builtins.match ".*read themselves [(]([^)]*)[)].*" refusal));
  # The same lists as secrets.bash holds them, in _ravnix_reserved_names and
  # _ravnix_reserved_prefixes.
  bashText = builtins.readFile ../../modules/common/bash/secrets.bash;
  bashList =
    var:
    let
      found = lib.filter builtins.isList (builtins.split "${var}=[(]([^)]*)[)]" bashText);
    in
    if found == [ ] then [ ] else lib.filter (w: builtins.isString w && w != "") (builtins.split "[[:space:]]+" (lib.head (lib.head found)));
  bashReserved =
    bashList "_ravnix_reserved_names" ++ map (p: "${p}*") (bashList "_ravnix_reserved_prefixes");
  failures =
    lib.optional (lib.sort lib.lessThan reserved != lib.sort lib.lessThan bashReserved)
      "secrets.bash refuses ${toString bashReserved}, the option ${toString reserved}"
    ++ lib.optional (!breaks "Item\nB_TOKEN=Other") "an item with a newline is taken"
    ++ lib.optional (!breaks "Item\rB") "an item with a carriage return is taken"
    ++ lib.optional (breaks "Item = with an equals sign") "an item with \"=\" is refused";
in
assert lib.assertMsg (failures == [ ]) (lib.concatStringsSep "; " failures);
pkgs.runCommand "common-functions"
  {
    nativeBuildInputs = [
      pkgs.git
      pkgs.jq
      pkgs.file
      pkgs.util-linux
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
    ];
    listBase = "${(listOf base).source}";
    listSecrets = "${(listOf withSecrets).source}";
    bashrc = base.home.file.".bashrc".source;
    bashrcSecrets = withSecrets.home.file.".bashrc".source;
    expectedPath = "${base.xdg.configHome}/ravnix/secret-env";
    reserved = toString reserved;
  }
  ''
    export HOME="$TMPDIR"
    status=0
    [ -f "$listBase" ] && ! grep -v '^#' "$listBase" >&2 || { echo "the list of no secrets is not only comments" >&2; status=1; }
    printf '%s\n' 'OTHER_TOKEN=Other' "PLANE_TOKEN=Plane - token (it's here) = A" > list.expected
    grep -v '^#' "$listSecrets" | cmp list.expected - || { echo "the list is not NAME=item a line, in name order" >&2; status=1; }
    for f in "$bashrc" "$bashrcSecrets"; do
      var=$(grep -nxF "_ravnix_secrets_file=$expectedPath" "$f" | head -1 | cut -d: -f1)
      fn=$(grep -n '^claude() {' "$f" | head -1 | cut -d: -f1)
      [ -n "$var" ] && [ -n "$fn" ] && [ "$var" -lt "$fn" ] || { echo "$f names no list in ~/.config before the function" >&2; status=1; }
      ! grep -q '_ravnix_secrets=' "$f" || { echo "$f still holds a table of secrets" >&2; status=1; }
      ! grep -qF 'Plane - token' "$f" || { echo "$f holds an item name" >&2; status=1; }
    done
    [ "$status" = 0 ]

    bash ${self}/tests/common/helpers/functions.test.bash ${self}/modules/common/bash "$reserved"
    touch $out
  ''
