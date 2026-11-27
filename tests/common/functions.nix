# The shell functions ported from the Fedora .bashrc (modules/common/bash/),
# run against stand-ins for the tools they call: git is real, and rbw, odin,
# sudo, xdg-open, bat and chafa log what they are given. The scenarios are in
# helpers/functions.test.bash.
#
# And the list of secrets those tests stand in for, as bash.nix writes it: a
# file in the profile with one "NAME=item" a line and no value, which the
# bashrc names by its profile path before the functions, and no table of
# secrets in the bashrc itself.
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
  listOf = c: lib.findFirst (p: (p.name or "") == "secret-env") null c.home.packages;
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
    list != null && !(builtins.tryEval list.drvPath).success;
  failures =
    lib.optional (listOf base == null) "no list of secrets in home.packages by default"
    ++ lib.optional (listOf withSecrets == null) "no list of secrets in home.packages"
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
    listBase = "${listOf base}/share/ravnix/secret-env";
    listSecrets = "${listOf withSecrets}/share/ravnix/secret-env";
    bashrc = base.home.file.".bashrc".source;
    bashrcSecrets = withSecrets.home.file.".bashrc".source;
    expectedPath = "${base.home.profileDirectory}/share/ravnix/secret-env";
  }
  ''
    export HOME="$TMPDIR"
    status=0
    [ -f "$listBase" ] && [ ! -s "$listBase" ] || { echo "the list of no secrets is not an empty file" >&2; status=1; }
    printf '%s\n' 'OTHER_TOKEN=Other' "PLANE_TOKEN=Plane - token (it's here) = A" > list.expected
    cmp list.expected "$listSecrets" || { echo "the list is not NAME=item a line, in name order" >&2; status=1; }
    for f in "$bashrc" "$bashrcSecrets"; do
      var=$(grep -nxF "_ravnix_secrets_file=$expectedPath" "$f" | head -1 | cut -d: -f1)
      fn=$(grep -n '^claude() {' "$f" | head -1 | cut -d: -f1)
      [ -n "$var" ] && [ -n "$fn" ] && [ "$var" -lt "$fn" ] || { echo "$f names no list in the profile before the function" >&2; status=1; }
      ! grep -q '_ravnix_secrets=' "$f" || { echo "$f still holds a table of secrets" >&2; status=1; }
      ! grep -qF 'Plane - token' "$f" || { echo "$f holds an item name" >&2; status=1; }
    done
    [ "$status" = 0 ]

    bash ${self}/tests/common/helpers/functions.test.bash ${self}/modules/common/bash
    touch $out
  ''
