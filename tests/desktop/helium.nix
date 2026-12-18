# Helium (packages/helium): the tarball's Chromium starts on this system's
# libraries, answers with the version of the package, and, built with the
# Widevine library, offers the Widevine key system to a page; built without
# it, it does not. Since 0.23.1 Helium asks the user before a site may use
# Widevine, so the library alone offers nothing until the profile holds both
# answers: the browser-wide consent and the site's permission. The browser runs
# headless, with its sandbox off (the build sandbox has no user namespaces) and
# a profile of its own in a scratch directory. The page is read over the debug
# port in real time: under --virtual-time-budget the answer about the key
# system came after the page was over in some runs. The page is a file: URL,
# which is a secure context, as requestMediaKeySystemAccess needs.
#
# widevine-cdm is the one unfree package this check builds, and is allowed by
# name and nothing else.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  upkgs = import inputs.nixpkgs {
    inherit system;
    config.allowUnfreePredicate = p: lib.getName p == "widevine-cdm";
    overlays = [ self.overlays.default ];
  };
  plain = upkgs.ravnix.helium;
  withDrm = plain.override { widevineCdm = upkgs.widevine-cdm; };

  page = pkgs.writeText "eme.html" ''
    <!doctype html><title>start</title><body><script>
    const cfg = [{
      initDataTypes: ['cenc'],
      audioCapabilities: [{ contentType: 'audio/mp4;codecs="mp4a.40.2"', robustness: 'SW_SECURE_CRYPTO' }],
      videoCapabilities: [{ contentType: 'video/mp4;codecs="avc1.42E01E"', robustness: 'SW_SECURE_CRYPTO' }],
    }];
    navigator.requestMediaKeySystemAccess('com.widevine.alpha', cfg)
      .then(a => { document.body.textContent = 'WIDEVINE-YES ' + a.keySystem; })
      .catch(e => { document.body.textContent = 'WIDEVINE-NO ' + e.name; });
    </script></body>
  '';
in
pkgs.runCommand "desktop-helium"
  {
    nativeBuildInputs = [
      pkgs.gnugrep
      pkgs.gnused
      self.packages.${system}.cdp-drive
    ];
    # Chromium aborts at the first text it draws when there is no font.
    FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
  }
  ''
    failed=0
    fail() { printf 'FAIL: %s\n' "$*"; failed=1; }

    ${plain}/bin/helium --version | grep -qx 'Helium ${plain.version} (Chromium 159[.].*)' \
      || fail "helium --version is not ${plain.version}: $(${plain}/bin/helium --version 2>&1 | head -1)"

    # What the wrapper passes: the ozone hint is conditional, and there is
    # exactly one --enable-features list.
    wrapper=${plain}/bin/helium
    [ "$(grep -o -- '--enable-features=' "$wrapper" | wc -l)" = 1 ] || fail "the wrapper does not carry exactly one --enable-features"
    grep -q 'AcceleratedVideoDecodeLinuxGL' "$wrapper" || fail "no hardware video decoding in the wrapper"
    grep -q 'NIXOS_OZONE_WL' "$wrapper" || fail "the wayland hint does not depend on NIXOS_OZONE_WL"

    # The menu entry.
    d=${plain}/share/applications/helium.desktop
    grep -qx 'Exec=helium %U' "$d" || fail "the menu entry does not run helium %U"
    grep -q '^MimeType=.*x-scheme-handler/https;*$' "$d" || fail "the menu entry does not take https links"
    grep -q '^MimeType=.*application/pdf;' "$d" || fail "the menu entry does not take PDFs"
    [ -e ${plain}/share/icons/hicolor/256x256/apps/helium.png ] || fail "no icon"

    port=9450
    run() { # run NAME PACKAGE [allowed] -> the page's text
      export HOME=$TMPDIR/home-$1 XDG_CONFIG_HOME=$TMPDIR/config-$1
      # Headless uses a temporary profile unless it is told one; the browser's
      # own default, which the wrapper writes the hint to, is this directory
      # (the Fedora profile of the same browser is ~/.config/net.imput.helium).
      local profile=$XDG_CONFIG_HOME/net.imput.helium
      mkdir -p "$HOME" "$profile/Default"
      if [ "''${3:-}" = allowed ]; then
        # What the user's two answers leave behind.
        echo '{"helium":{"widevine_consent":true}}' > "$profile/Local State"
        echo '{"profile":{"default_content_setting_values":{"helium_drm":1}}}' > "$profile/Default/Preferences"
      fi
      "$2/bin/helium" --headless=new --no-sandbox --disable-gpu --remote-debugging-port=$port \
        --user-data-dir="$profile" file://${page} > "$TMPDIR/$1.log" 2>&1 &
      local browser=$!
      for _ in $(seq 60); do
        CDP_PORT=$port cdp-drive wait 'document.body.textContent.startsWith("WIDEVINE-")' 1000 \
          > /dev/null 2>&1 && break
        sleep 0.5
      done
      CDP_PORT=$port cdp-drive text 2>> "$TMPDIR/$1.log" | grep -o 'WIDEVINE-[A-Z]* *[A-Za-z.]*' || true
      kill $browser 2>/dev/null || true
      wait $browser 2>/dev/null || true
    }
    got=$(run plain ${plain} allowed)
    case $got in "WIDEVINE-NO "*) ;; *) fail "Helium without the library offers Widevine, or does not answer: '$got'";; esac
    port=9451
    got=$(run unasked ${withDrm})
    case $got in "WIDEVINE-NO "*) ;; *) fail "Helium offers Widevine before the user allowed it, or does not answer: '$got'";; esac
    port=9452
    got=$(run drm ${withDrm} allowed)
    case $got in "WIDEVINE-YES com.widevine.alpha"*) ;; *) fail "Helium with the library does not offer Widevine once allowed: '$got'";; esac

    # The hint is written to the profile the browser really uses, and a second
    # start rewrites it without complaint.
    h=$TMPDIR/config-drm/net.imput.helium/WidevineCdm/latest-component-updated-widevine-cdm
    [ -e "$h" ] || fail "the wrapper wrote no hint file at $h"
    grep -q '"Path":"/nix/store/.*-widevine-cdm-.*/share/google/chrome/WidevineCdm"' "$h" || fail "the hint file names no library: $(cat "$h" 2>/dev/null)"

    # The hint is an optimization, not a precondition: a configuration
    # directory that cannot be written (read-only, or full) must not stop the
    # browser from starting. The wrapper runs under `set -e`.
    mkdir -p "$TMPDIR/ro"; chmod a-w "$TMPDIR/ro"
    got=$(XDG_CONFIG_HOME=$TMPDIR/ro HOME=$TMPDIR/ro ${withDrm}/bin/helium --version 2>&1 | head -1)
    [ "$got" = "Helium ${plain.version} (Chromium $(${plain}/bin/helium --version | sed -n 's/.*Chromium \([0-9.]*\))/\1/p'))" ] \
      || fail "Helium with the library does not start when its configuration directory cannot be written: '$got'"
    chmod u+w "$TMPDIR/ro"

    # A hint that is a symlink, as a profile copied from another machine can
    # hold (one into ~/.config/chromium, which is not there), is replaced by
    # a file of its own: written through, the dangling link made no file and
    # the browser found no library, and a live link would have rewritten the
    # other browser's hint.
    for kind in dangling live; do
      cfg=$TMPDIR/stale-$kind
      mkdir -p "$cfg/net.imput.helium/WidevineCdm" "$TMPDIR/other-$kind"
      other=$TMPDIR/other-$kind/latest-component-updated-widevine-cdm
      [ "$kind" = dangling ] || printf 'theirs' > "$other"
      ln -s "$other" "$cfg/net.imput.helium/WidevineCdm/latest-component-updated-widevine-cdm"
      XDG_CONFIG_HOME=$cfg HOME=$cfg ${withDrm}/bin/helium --version > /dev/null 2>&1 \
        || fail "Helium does not start over a $kind hint link"
      h=$cfg/net.imput.helium/WidevineCdm/latest-component-updated-widevine-cdm
      [ -f "$h" ] && [ ! -L "$h" ] || fail "a $kind hint link is still a link, or gone: $(ls -l "$h" 2>&1)"
      grep -q '"Path":"/nix/store/.*-widevine-cdm-.*/share/google/chrome/WidevineCdm"' "$h" \
        || fail "over a $kind hint link, the hint names no library: $(cat "$h" 2>&1)"
      if [ "$kind" = dangling ]; then
        [ ! -e "$other" ] || fail "the wrapper wrote through the dangling link to $other"
      else
        [ "$(cat "$other")" = theirs ] || fail "the wrapper rewrote the hint the live link pointed at"
      fi
      [ -z "$(ls -A "$cfg/net.imput.helium/WidevineCdm" | grep -vx latest-component-updated-widevine-cdm)" ] \
        || fail "the wrapper left a stray file beside the hint: $(ls -A "$cfg/net.imput.helium/WidevineCdm")"
    done

    [ "$failed" = 0 ] || tail -n 20 "$TMPDIR"/{plain,unasked,drm}.log
    [ "$failed" = 0 ] && touch $out || exit 1
  ''
