# antigravity-cli: Google's unfree terminal agent CLI, installed as bin/agy.
# The pin is packages/antigravity-cli/pin.json (README.md); a host overrides it
# through `pkgs.ravnix.antigravity-cli.override { pin = …; }`. The source is
# only accepted from the official download prefix.
{
  lib,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  versionCheckHook,
  pin ? lib.importJSON ./pin.json,
}:
let
  acceptedUrlPrefix = "https://storage.googleapis.com/antigravity-public/";
in
assert
  lib.assertMsg (lib.hasPrefix acceptedUrlPrefix pin.url)
    "antigravity-cli: pin.url must start with ${acceptedUrlPrefix}, got ${pin.url}";
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "antigravity-cli";
  inherit (pin) version;

  strictDeps = true;

  src = fetchurl {
    url = pin.url;
    sha512 = pin.sha512;
  };

  sourceRoot = ".";

  nativeBuildInputs = lib.optionals stdenvNoCC.hostPlatform.isElf [ autoPatchelfHook ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 antigravity $out/bin/agy

    runHook postInstall
  '';

  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = true;

  passthru.pin = pin;

  meta = {
    description = "Google's Go-based terminal user interface (TUI) agent client";
    homepage = "https://antigravity.google";
    changelog = "https://antigravity.google/changelog";
    license = lib.licenses.unfree;
    mainProgram = "agy";
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
  };
})
