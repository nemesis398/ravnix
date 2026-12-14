# The vault menu on $mod+Shift+p (sway-passwords: rofi-rbw with fuzzel on the
# vault that rbw holds), and what it does to the clipboard.
#
#   - The real script, built by modules/desktop/sway.nix, and the real
#     rofi-rbw run against a real compositor (Sway, headless, in the sandbox)
#     with the history watchers of the Sway config. Only the two ends are
#     stand-ins: an `rbw` that serves one item (and says whether the vault is
#     unlocked), and a `fuzzel` that records its arguments and answers with
#     the exit code of a menu key.
#   - A password that was copied is on the clipboard but never in the
#     clipboard history, and 30 seconds later it is gone from the clipboard.
#     A plain `wl-copy` in the same session IS in the history, so the check
#     could see a leak. Typing leaves the clipboard alone.
#   - A locked vault ends in a notification's worth of words and no menu.
#   - The arguments rofi-rbw gives fuzzel are valid for the real fuzzel (it
#     refuses a key binding that clashes with its own).
#   - The Sway config binds the new menu to $mod+Shift+p and keeps bwm on
#     $mod+Shift+Ctrl+p.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  hostPkgs = inputs.nixpkgs.legacyPackages.${system};
  standIn =
    name: text:
    (hostPkgs.writeShellScriptBin name text).overrideAttrs (_: {
      version = "1.15.0";
      meta.mainProgram = name;
    });

  # One item, as `rbw list --raw` and `rbw get --raw` print it. The state
  # directory (RBW_STATE) holds `locked` when the vault is locked.
  fakeRbw = standIn "rbw" ''
    case "$1" in
      unlocked) [ ! -e "$RBW_STATE/locked" ] ;;
      list)
        echo '[{"id":"1","name":"Example","user":"alice","folder":null,"uris":["https://example.org"],"type":"Login"}]'
        ;;
      get)
        echo '{"id":"1","folder":null,"name":"Example","data":{"username":"alice","password":"hunter2-secret","totp":null,"uris":[{"uri":"https://example.org","match_type":null}]},"fields":[],"notes":null,"history":[]}'
        ;;
      *) echo "fake rbw: $*" >&2; exit 1 ;;
    esac
  '';

  # Exits with the code of the menu key in FUZZEL_RC, and prints the index of
  # the one item. Its arguments go to FUZZEL_LOG.
  fakeFuzzel = standIn "fuzzel" ''
    printf '%s\n' "$@" >> "$FUZZEL_LOG"
    cat > /dev/null
    echo 0
    exit "$FUZZEL_RC"
  '';

  host = inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = (import ../flake/helpers/host-modules.nix { inherit lib; }) ++ [
      self.nixosModules.desktop
      {
        nixpkgs.overlays = lib.mkAfter [
          (final: prev: {
            fuzzel = fakeFuzzel;
            ravnix = prev.ravnix // {
              rbw-ng = fakeRbw;
            };
          })
        ];
      }
    ];
  };
  script = lib.findFirst (p: (p.name or "") == "sway-passwords") (throw "no sway-passwords in the desktop's packages") host.config.environment.systemPackages;
in
pkgs.runCommand "desktop-passwords-menu"
  {
    nativeBuildInputs = [
      hostPkgs.sway-unwrapped
      hostPkgs.wl-clipboard
      hostPkgs.cliphist
      hostPkgs.coreutils
      hostPkgs.gnugrep
      hostPkgs.gnused
    ];
    inherit script;
    realFuzzel = hostPkgs.fuzzel;
    swayConfig = ../../modules/desktop/sway/config;
  }
  ''
    failed=0
    fail() { printf 'FAIL: %s\n' "$*"; failed=1; }

    export HOME=$TMPDIR/home XDG_RUNTIME_DIR=$TMPDIR/run XDG_CACHE_HOME=$TMPDIR/cache XDG_CONFIG_HOME=$TMPDIR/config
    export RBW_STATE=$TMPDIR/rbw FUZZEL_LOG=$TMPDIR/fuzzel.log
    mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$RBW_STATE"
    chmod 700 "$XDG_RUNTIME_DIR"

    # --- the keys
    grep -qx 'set $passwords-app sway-passwords' "$swayConfig" || fail "\$passwords-app is not sway-passwords"
    grep -qx 'set $passwords-old bwm' "$swayConfig" || fail "\$passwords-old is not bwm"
    grep -Eqx 'bindsym \$mod\+Shift\+p +exec \$passwords-app' "$swayConfig" || fail "\$mod+Shift+p does not open the new menu"
    grep -Eqx 'bindsym \$mod\+Shift\+Ctrl\+p +exec \$passwords-old' "$swayConfig" || fail "\$mod+Shift+Ctrl+p does not keep bwm"

    # --- a compositor with the history watchers of the Sway config
    export WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman LIBSEAT_BACKEND=noop
    printf 'exec_always true\n' > "$TMPDIR/sway.conf"
    sway --config "$TMPDIR/sway.conf" > "$TMPDIR/sway.log" 2>&1 &
    sway_pid=$!
    trap 'kill $sway_pid $(jobs -p) 2>/dev/null || true' EXIT
    for _ in $(seq 1 100); do [ -S "$XDG_RUNTIME_DIR/wayland-1" ] && break; sleep 0.1; done
    [ -S "$XDG_RUNTIME_DIR/wayland-1" ] || { cat "$TMPDIR/sway.log"; fail "sway did not start"; exit 1; }
    export WAYLAND_DISPLAY=wayland-1

    [ "$(grep -c '^exec wl-paste --type .* --watch cliphist store$' "$swayConfig")" = 2 ] || fail "the Sway config no longer starts the two cliphist watchers this check copies"
    sed -n 's/^exec \(wl-paste --type .* --watch cliphist store\)$/\1/p' "$swayConfig" | while IFS= read -r cmd; do
      eval "$cmd" &
    done
    sleep 1
    history() { cliphist list 2>/dev/null | cut -f2- ; }
    clip() { wl-paste --no-newline 2>/dev/null || true; }

    # The control: a plain copy is recorded, so a leak would show.
    printf 'control-entry' | wl-copy
    for _ in $(seq 1 50); do history | grep -qF control-entry && break; sleep 0.1; done
    history | grep -qF control-entry || fail "control: a plain copy never reached the history (the check cannot see a leak)"
    wl-copy --clear
    sleep 1
    before=$(history)

    # --- a locked vault: no menu, no clipboard
    touch "$RBW_STATE/locked"
    FUZZEL_RC=14 "$script/bin/sway-passwords" > "$TMPDIR/locked.out" 2>&1 && fail "sway-passwords opened the menu with the vault locked"
    [ ! -e "$FUZZEL_LOG" ] || fail "fuzzel ran with the vault locked"
    rm "$RBW_STATE/locked"

    # --- type the password (Alt+3): the clipboard is left alone
    FUZZEL_RC=12 "$script/bin/sway-passwords" > "$TMPDIR/type.out" 2>&1 || true
    [ -e "$FUZZEL_LOG" ] || fail "the menu did not open: $(cat "$TMPDIR/type.out")"
    sleep 1
    [ -z "$(clip)" ] || fail "typing left something on the clipboard: '$(clip)'"
    history | grep -qF hunter2-secret && fail "typing put the password into the history"

    # --- copy the password (Alt+c): on the clipboard, not in the history
    FUZZEL_RC=14 "$script/bin/sway-passwords" > "$TMPDIR/copy.out" 2>&1 &
    copy_pid=$!
    for _ in $(seq 1 100); do [ "$(clip)" = hunter2-secret ] && break; sleep 0.1; done
    [ "$(clip)" = hunter2-secret ] || fail "the password is not on the clipboard after the copy: '$(clip)' ($(cat "$TMPDIR/copy.out"))"
    sleep 2
    history | grep -qF hunter2-secret && fail "the copied password is in the clipboard history"
    [ "$(history)" = "$before" ] || fail "the copy changed the history: $(history)"

    # --- 30 seconds later it is gone, and the history never saw it
    wait $copy_pid || fail "rofi-rbw failed: $(cat "$TMPDIR/copy.out")"
    sleep 1
    [ -z "$(clip)" ] || fail "the password is still on the clipboard after the clear-after time: '$(clip)'"
    history | grep -qF hunter2-secret && fail "the password is in the history after the clear"
    [ "$(history)" = "$before" ] || fail "the clear changed the history: $(history)"

    # --- a clipboard that holds something else by then is left alone
    FUZZEL_RC=14 "$script/bin/sway-passwords" > "$TMPDIR/copy2.out" 2>&1 &
    copy_pid=$!
    for _ in $(seq 1 100); do [ "$(clip)" = hunter2-secret ] && break; sleep 0.1; done
    printf 'something-else' | wl-copy
    wait $copy_pid || true
    [ "$(clip)" = something-else ] || fail "the clear emptied a clipboard that no longer held the password: '$(clip)'"

    # --- what rofi-rbw asks of fuzzel is valid for the real fuzzel
    grep -qx -- '--dmenu' "$FUZZEL_LOG" || fail "fuzzel was not run as a dmenu: $(cat "$FUZZEL_LOG")"
    overrides=$(grep -- '^--override=' "$FUZZEL_LOG" | sort -u | tr '\n' '\0' | xargs -0 printf '%s\n')
    [ -n "$overrides" ] || fail "rofi-rbw gave fuzzel no key bindings"
    mapfile -t ov < <(printf '%s\n' "$overrides")
    "$realFuzzel/bin/fuzzel" --check-config --dmenu "''${ov[@]}" || fail "the real fuzzel refuses rofi-rbw's key bindings"

    [ "$failed" = 0 ] && touch $out || exit 1
  ''
