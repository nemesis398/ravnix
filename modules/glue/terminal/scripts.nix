# The terminal glue's three commands (../terminal.nix): ravnix-terminal, which
# the main key runs, ravnix-mail, which the mail key runs, and ravnix-connection,
# the main connection. A data file
# of the glue module, which lib/import-dir.nix does not import (there is no
# default.nix here): terminal.nix builds the commands with the real programs,
# and tests/glue/terminal-scripts.nix with stand-ins for them. Each command
# is the Bash beside this file, with every @name@ filled in as a shell word,
# packaged by writeShellApplication, so shellcheck runs over it at build
# time.
#
#   import ./terminal/scripts.nix {
#     inherit lib pkgs;
#     sockets = [ "ravnix-link.sock" ... ];  # forwarded, by name
#     openssh = ...;                         # the ssh herdr runs
#     label = "muninn";                      # the server's name in herdr
#     session = "default";                   # its herdr session
#     # for the tests' stand-ins, absolute paths:
#     herdr = ...; jq = ...; ssh = ...; sleep = ...;
#   }
#   => { terminal = <derivation>; mail = <derivation>; connection = <derivation>; }
{
  lib,
  pkgs,
  sockets,
  openssh ? pkgs.openssh,
  alias ? "ravnix-server",
  label ? "muninn",
  session ? "default",
  herdr ? lib.getExe pkgs.herdr,
  jq ? lib.getExe pkgs.jq,
  ssh ? lib.getExe' openssh "ssh",
  sleep ? lib.getExe' pkgs.coreutils "sleep",
}:
let
  word = value: lib.escapeShellArg (toString value);
  fill =
    values: file:
    lib.replaceStrings (map (n: "@${n}@") (lib.attrNames values)) (lib.attrValues values) (
      builtins.readFile file
    );
in
{
  terminal = pkgs.writeShellApplication {
    name = "ravnix-terminal";
    # herdr runs ssh itself, from PATH, for the saved server.
    runtimeInputs = [ openssh ];
    text = fill {
      herdr = word herdr;
      jq = word jq;
      sleep = word sleep;
      alias = word alias;
      label = word label;
      session = word session;
    } ./ravnix-terminal.bash;
    meta.mainProgram = "ravnix-terminal";
  };

  mail = pkgs.writeShellApplication {
    name = "ravnix-mail";
    text = fill {
      ssh = word ssh;
      alias = word alias;
    } ./ravnix-mail.bash;
    meta.mainProgram = "ravnix-mail";
  };

  connection = pkgs.writeShellApplication {
    name = "ravnix-connection";
    runtimeInputs = [ pkgs.coreutils ];
    text = fill {
      ssh = word ssh;
      sleep = word sleep;
      alias = word alias;
      sockets = lib.escapeShellArgs sockets;
    } ./ravnix-connection.bash;
    meta.mainProgram = "ravnix-connection";
  };
}
