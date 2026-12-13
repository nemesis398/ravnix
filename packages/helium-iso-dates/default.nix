# ISO dates in Helium: an unpacked Chromium extension with one content script,
# iso-dates.js, which packages/helium loads at every start beside the theme
# (`isoDatesExtension`). README.md has what it changes and what it cannot.
{ lib, runCommand }:
runCommand "helium-iso-dates"
  {
    meta = {
      description = "Date formatting as 2026-12-13 in Helium, an unpacked Chromium extension";
      platforms = lib.platforms.all;
    };
  }
  ''
    install -Dm444 ${./manifest.json} $out/manifest.json
    install -Dm444 ${./iso-dates.js} $out/iso-dates.js
  ''
