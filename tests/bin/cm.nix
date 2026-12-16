# cm (packages/cm): rbw and claude are stand-ins, so no vault is read and no
# session starts. What matters is what cm keeps out of reach (the key on no
# command line, trace or rbw argument), that a locked vault is an exit 75 and
# never a prompt, and that --deepseek is a mode only as the first word.
{
  self,
  pkgs,
  system,
  ...
}:
pkgs.runCommand "bin-cm"
  {
    nativeBuildInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gnused
    ];
    CM_UNDER_TEST = "${self.packages.${system}.cm}/bin/cm";
  }
  ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    bash ${../../packages/cm/tests/cm.test.sh}
    touch "$out"
  ''
