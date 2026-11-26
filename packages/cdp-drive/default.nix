# cdp-drive, a small client for the Chrome DevTools Protocol, carried over from
# the Fedora setup (stow/bin-cdp-drive). The script is cdp-drive; README.md
# says what was changed in it and what was left.
#
# The script needs Node 22 or later (fetch and WebSocket are built in) and
# wl-paste for the clipboard commands. The wrapper starts it with the store's
# node and puts nodejs and wl-clipboard at the end of the PATH, so a wl-paste
# earlier on the caller's PATH wins (the test relies on that).
{
  lib,
  stdenvNoCC,
  makeWrapper,
  nodejs_22,
  wl-clipboard,
}:
stdenvNoCC.mkDerivation {
  pname = "cdp-drive";
  version = "1";
  src = ./cdp-drive;
  dontUnpack = true;
  nativeBuildInputs = [ makeWrapper ];
  installPhase = ''
    runHook preInstall
    install -Dm444 $src $out/libexec/cdp-drive/cdp-drive
    makeWrapper ${lib.getExe nodejs_22} $out/bin/cdp-drive \
      --add-flags $out/libexec/cdp-drive/cdp-drive \
      --suffix PATH : ${lib.makeBinPath [ nodejs_22 wl-clipboard ]}
    runHook postInstall
  '';
  meta = {
    description = "Drive a browser's debug port from the command line, with secrets from the clipboard";
    license = lib.licenses.agpl3Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "cdp-drive";
  };
}
