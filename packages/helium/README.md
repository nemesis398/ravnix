# helium

Helium 0.23.4.1 (Chromium 159.0.8154.112), the browser from
[imputnet](https://github.com/imputnet/helium-linux), from the release tarball.
nixpkgs has no Helium (checked at the revision `flake.lock` pins, Task 3.3). It
is the default browser of the laptop shape, its PDF and image viewer, and the
window of every web app (`modules/desktop/webapps.nix`).

## What the package does

- Unpacks the tarball, patches the three ELF files (`helium`,
  `helium_crashpad_handler`, `chromedriver`) the way nixpkgs' `google-chrome`
  does (that package is the same Chromium version, so its list of libraries is
  the one used here) and wraps `helium` with the libraries on `LD_LIBRARY_PATH`.
- Replaces the bundled `libvulkan.so.1` by the system's loader.
- Starts Helium with `--ozone-platform=wayland` when `NIXOS_OZONE_WL` and
  `WAYLAND_DISPLAY` are set, and with **one** `--enable-features` list that
  turns on hardware video decoding. Chromium honors only the last
  `--enable-features` it is given, so no launcher adds one of its own; a flag
  you add on the command line replaces ours as a whole.
- `devtoolsFrontend`: with a directory passed in, the wrapper starts Helium
  with `--custom-devtools-frontend=file://DIR/`. The desktop module passes
  `packages/helium-devtools-frontend`, DevTools in the theme, for the Helium on
  the PATH; the Chrome DevTools MCP server runs this package without it. Left
  unset, the wrapper is the same derivation as before the option existed.
- `themeExtension`: with a directory passed in (an unpacked Chromium theme),
  the wrapper starts Helium with `--load-extension=DIR`, so the browser's
  frame is in the theme without the click at `helium://extensions`. The
  desktop module passes `packages/helium-theme` for the Helium on the PATH.
  Google Chrome 137 and later ignore `--load-extension`; Helium honors it, and
  `tests/desktop/helium-theme.nix` runs the browser headless to show that the
  theme becomes the profile's theme (`extensions.theme` in `Preferences`).
  Chromium keeps only the last `--load-extension`, so one you add on the
  command line replaces ours. Left unset, the wrapper is the same derivation.
- `isoDatesExtension`: with `packages/helium-iso-dates` passed in, web pages
  write 2026-12-13 where they leave the locale to the browser; a locale that a
  page names keeps its format. It stands in the
  same `--load-extension` list as the theme, separated by a comma. The desktop
  module passes it when `ravnix.apps.heliumIsoDates` is set.
- `language`: the interface language, such as `en_GB`, which the wrapper sets
  as `LANGUAGE`. On Linux, Chromium takes its language from the environment
  and ignores `--lang`, and its date format follows that language, never
  `LC_TIME`. The desktop module passes `ravnix.apps.heliumLanguage`. Left
  unset, as `isoDatesExtension`, the wrapper is the same derivation.
- Writes `helium.desktop` (English only), with the MIME types for web pages,
  PDFs and images, and the icon.
- `widevineCdm`: with the unfree `widevine-cdm` of nixpkgs passed in, Helium
  offers the Widevine key system. Chromium looks for a library it did not bundle
  through a hint file, `WidevineCdm/latest-component-updated-widevine-cdm` in
  the profile, naming the directory; the wrapper writes it at every start, into
  `${XDG_CONFIG_HOME:-~/.config}/net.imput.helium`, which is where Helium keeps
  its profile. It writes a file beside the hint and renames it over the hint,
  so a hint that is a symlink is replaced rather than written through: a
  profile copied from another machine held one into `~/.config/chromium`,
  which was not there, and Helium offered no Widevine until the link was
  gone. Since 0.23.1 Helium asks before a site may use Widevine, so the library
  alone offers nothing: it takes the browser-wide consent
  (`helium.widevine_consent` in `Local State`) and the site's permission.
  `tests/desktop/helium.nix` proves each part: a
  page asks for `com.widevine.alpha`, the build without the library is refused,
  the build with it is refused until both answers are in the profile, and then
  served. The module (`modules/desktop/apps.nix`) passes
  the library in and allows it by name.

## Updating

1. Find the release: <https://github.com/imputnet/helium-linux/releases>.
2. Set `version` in `default.nix`.
3. `nix store prefetch-file --json URL-OF-helium-VERSION-x86_64_linux.tar.xz`,
   and put the `hash` it prints into `default.nix`.
4. Verify the signature: import the key from the README of the release's
   repository (fingerprint `BE67 7C19 89D3 5EAB 2C5F 26C9 3516 01AD 01D6 378E`),
   and `gpg --verify helium-VERSION-x86_64_linux.tar.xz.asc helium-VERSION-x86_64_linux.tar.xz`.
   0.23.4.1 verified as a good signature from that key.
5. `nix build .#checks.x86_64-linux.desktop-helium`, which starts the browser.
   Then `desktop-helium-devtools`: it pins the number of DevTools files the
   frontend holds (859 on 0.21.1.1 and 0.21.3.1, 860 on 0.23.4.1). A bump must re-check it;
   when the count moves, read what changed before you change the number.
6. When Chromium's major version moves, compare `google-chrome`'s version in
   nixpkgs: the list of libraries follows it.

## Findings that are not fixed

- Two starts of Helium in the same moment can open one profile twice: each
  misses the other's `SingletonLock`, the second shows "Profile error occurred"
  dialogs and an empty page, and when it ends it removes the first one's lock,
  so every later start breaks the same way until the browser is restarted.
  Measured 2026-12-18 in a nested Sway: 2 of 40 double starts with 0.21.3.1,
  1 of 40 with 0.23.4.1. The login layout therefore starts the web app only once
  the browser has a window (`sway-session-layout --after`). Two launchers
  pressed within the same second with no Helium running can still meet it.
- `ravnix-update` does not update Helium: it moves the flake's inputs, and this
  version is written by hand. Nothing says when a release is missed.
- There is no `chrome-sandbox` in the tarball, so Helium uses the user-namespace
  sandbox. NixOS allows unprivileged user namespaces by default; a host that
  turns them off (`security.unprivilegedUsernsClone = false`) gets a browser
  that does not start without `--no-sandbox`.
- `libqt5_shim.so` and `libqt6_shim.so` (the "use Qt" appearance and file
  dialogs) are patched but their Qt libraries are not provided, so Helium never
  draws with Qt here; it uses GTK. Nothing in ravnix needs the other.
- The tarball is not byte-for-byte the binary of Fedora's `helium-bin` RPM
  (the repack differs), so the version, not the hash, is what both share.
- The profile directory is the browser's default. A launcher that passes
  `--user-data-dir` hides the Widevine hint the wrapper writes; web apps and the
  menu entry pass none.
- A program that Helium starts (through `xdg-open`, or a native-messaging
  host) inherits the `LANGUAGE` of `language`. Chromium hands its environment
  on, so each way out would need a wrapper that restores the session's value.
- The tarball is not rebuilt from source: it is imputnet's binary build,
  trusted as the signing key says. `sourceProvenance` says so.
