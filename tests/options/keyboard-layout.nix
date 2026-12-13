# ravnix.laptop.keyboardLayout: the built-in keyboard stays as printed unless
# the private flake says otherwise, the one other layout is accepted, and any
# other value is refused. What a layout does on a machine is the hardware
# module's: tests/hardware/laptop-layout.nix and laptop-layout-vm.nix.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  eval = import ./helpers/eval.nix { inherit lib self; };
  layout = modules: (eval modules).config.ravnix.laptop.keyboardLayout;
  chosen = value: layout [ { ravnix.laptop.keyboardLayout = value; } ];
  refused = value: !(builtins.tryEval (chosen value)).success;
  check = cond: msg: lib.optional (!cond) msg;

  failures =
    check (layout [ ] == "german") "the default is ${layout [ ]}, not german"
    ++ check (chosen "colemak-dh" == "colemak-dh") "colemak-dh is not accepted"
    ++ lib.concatMap (value: check (refused value) "${builtins.toJSON value} is accepted") [
      ""
      "colemak"
      "Colemak-DH"
      "de"
      null
      true
    ];
in
pkgs.runCommand "options-keyboard-layout" { } (
  if failures == [ ] then
    ''
      echo "the built-in keyboard is german by default" > $out
    ''
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
