# sway-session-layout against a real Sway, headless, with real windows (foot):
# a layout app whose window maps after the layout's 30 s DEADLINE still goes
# to its own workspace, and the focus stays on the window that had it. Before
# this, the late window landed on the current workspace and took the keyboard,
# which sent the keys of glue-reconnect to Obsidian. A window of the same app
# opened after the late one was placed is the user's own and stays where it
# opens, so the layout is not a permanent rule.
{
  pkgs,
  ...
}:
let
  fontsConf = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
in
pkgs.runCommand "desktop-session-layout-late"
  {
    nativeBuildInputs = [
      pkgs.sway
      pkgs.foot
      pkgs.jq
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.util-linux
      pkgs.procps
      pkgs.python3
    ];
    LAYOUT = ../../modules/desktop/sway/bin/sway-session-layout;
  }
  ''
    export HOME=$PWD/home XDG_RUNTIME_DIR=$PWD/run FONTCONFIG_FILE=${fontsConf}
    mkdir -p $HOME $XDG_RUNTIME_DIR /build/fontconfig-cache
    chmod 700 $XDG_RUNTIME_DIR
    export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
    export WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=/dev/null
    echo 'output HEADLESS-1 resolution 800x600' > sway.conf
    sway -c sway.conf > sway.log 2>&1 &
    sway=$!
    for _ in $(seq 100); do
      export SWAYSOCK=$(echo $XDG_RUNTIME_DIR/sway-ipc.*.sock)
      [ -S "$SWAYSOCK" ] && break
      sleep 0.1
    done
    [ -S "$SWAYSOCK" ] || { cat sway.log >&2; echo "Sway did not start" >&2; exit 1; }

    fail=0
    pass() { echo "PASS $1" | tee -a $out; }
    bad() { echo "FAIL $1" | tee -a $out; fail=1; }
    # the workspace of the first window of an app_id, empty when there is none
    workspace_of() {
      swaymsg -t get_tree | jq -r --arg a "$1" '
        [.. | select(.type? == "workspace") | .name as $w
         | .. | select(.app_id? == $a) | $w] | first // empty'
    }
    # windows of an app_id on a workspace, or anywhere without one
    count_of() {
      swaymsg -t get_tree | jq --arg a "$1" --arg w "''${2:-}" '
        [.. | select(.type? == "workspace" and ($w == "" or .name == $w))
         | .. | select(.app_id? == $a)] | length'
    }
    focused() { swaymsg -t get_tree | jq -r '.. | select(.focused? == true) | .app_id // .name'; }
    wait_until() { # seconds command...
      local n=$(($1 * 10))
      shift
      for _ in $(seq $n); do
        "$@" && return 0
        sleep 0.1
      done
      return 1
    }
    has_window() { [ -n "$(workspace_of "$1")" ]; }
    on_workspace() { [ "$(workspace_of "$1")" = "$2" ]; }
    two_late() { [ "$(count_of late.app)" = 2 ]; }
    # the layout is a child of this shell, so an exited one is a zombie
    layout_gone() { case "$(ps -o stat= -p $layout)" in "" | Z*) return 0 ;; esac; return 1; }
    log_has() { grep -q "$1" $XDG_RUNTIME_DIR/sway-session-layout.log 2>/dev/null; }

    # The window that has the focus: the keys of the user, or of a test.
    swaymsg workspace number 1 > /dev/null
    foot --app-id holder sleep 600 &
    wait_until 10 has_window holder || bad "the holder window never appeared"

    # A layout app that maps its window only after DEADLINE (30 s).
    python3 $LAYOUT 5 late.app "sleep 36; exec foot --app-id late.app sleep 600" \
      > layout.out 2>&1 &
    layout=$!
    wait_until 40 log_has "gave up after" || bad "the layout did not give up at its deadline"
    log_has "gave up after 30s, no window appeared for: late.app" \
      && pass "the deadline still reports what is missing" \
      || bad "the deadline report changed: $(cat $XDG_RUNTIME_DIR/sway-session-layout.log)"

    wait_until 30 has_window late.app || bad "the late window never appeared"
    if wait_until 5 on_workspace late.app 5; then
      pass "the late window went to its own workspace"
    else
      bad "the late window is on workspace '$(workspace_of late.app)', not 5"
    fi
    sleep 1
    [ "$(focused)" = holder ] && pass "the focus stayed on the holder" \
      || bad "the focus is on '$(focused)', not on the holder"
    [ "$(swaymsg -t get_workspaces | jq -r '.[] | select(.focused) | .name')" = 1 ] \
      && pass "workspace 1 stayed the current one" || bad "the current workspace changed"

    # Once the late window is placed and settled, the layout is done: it exits,
    # and a window of the same app that the user opens stays where it opens.
    if wait_until 20 layout_gone; then
      pass "the layout exits once the late app is placed"
    else
      bad "the layout still runs after the late app was placed"
    fi
    foot --app-id late.app sleep 600 &
    wait_until 10 two_late || bad "the second late.app window never appeared"
    sleep 1
    n1=$(count_of late.app 1) n5=$(count_of late.app 5)
    [ "$n1/$n5" = 1/1 ] && pass "a later window of the app stays where it opens" \
      || bad "late.app windows on workspace 1 and 5: $n1/$n5, wanted 1/1"

    echo "--- layout log" >&2
    cat $XDG_RUNTIME_DIR/sway-session-layout.log >&2
    kill $layout $sway 2>/dev/null || true
    [ "$(grep -c '^PASS' $out)" -ge 6 ] || { echo "too few cases passed" >&2; fail=1; }
    exit $fail
  ''
