# sway-session-layout against a real Sway, headless, with real windows (foot):
# a layout app whose window maps after the layout's 30 s DEADLINE still goes
# to its own workspace, and the focus stays on the window that had it. Before
# this, the late window landed on the current workspace and took the keyboard,
# which sent the keys of glue-reconnect to Obsidian. A later window of the
# app, opened after the watch has ended, is the user's own and stays where it
# opens, so the layout is not a permanent rule. When Sway is too busy to
# answer, the watch's subscription fails or ends; the watch subscribes again
# and finds a window that mapped in the gap in the tree. A window that maps
# after the subscription started but before Sway registered it is found by a
# second look at the tree once the subscription is surely live. When Sway is
# gone, the watch ends. An app named with --after is launched once the other
# app has a window, or at the deadline.
{
  pkgs,
  ...
}:
let
  fontsConf = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
  # swaymsg whose first subscription hears nothing and ends with the error of
  # a Sway too busy to answer, once gap.app has mapped: the window maps while
  # nobody listens. Every other call is the real swaymsg.
  gapSwaymsg = pkgs.writeShellScript "swaymsg" ''
    real=${pkgs.sway}/bin/swaymsg
    case "$*" in
      *subscribe*)
        if mkdir "$GAP_MARK" 2>/dev/null; then
          for _ in $(seq 600); do
            $real -t get_tree | ${pkgs.jq}/bin/jq -e 'any(.. ; .app_id? == "gap.app")' \
              > /dev/null && break
            sleep 0.1
          done
          echo "[common/ipc-client.c:86] Unable to receive IPC response" >&2
          exit 1
        fi
        ;;
    esac
    exec $real "$@"
  '';
  # swaymsg whose first subscription reaches Sway late: once the deadline's
  # last pass is logged, it opens a race.app window and waits for it to map
  # (at most 2.5 s, inside swaymsg's own 3 s), and only then subscribes. The
  # window is in neither the pass nor the events. Every other call is the
  # real swaymsg.
  raceSwaymsg = pkgs.writeShellScript "swaymsg" ''
    real=${pkgs.sway}/bin/swaymsg
    case "$*" in
      *subscribe*)
        if mkdir "$RACE_MARK" 2>/dev/null; then
          for _ in $(seq 50); do
            grep -q "gave up after" "$XDG_RUNTIME_DIR/sway-session-layout.log" && break
            sleep 0.02
          done
          ${pkgs.foot}/bin/foot --app-id race.app sleep 600 < /dev/null > /dev/null 2>&1 &
          for _ in $(seq 25); do
            if $real -t get_tree | ${pkgs.jq}/bin/jq -e 'any(.. ; .app_id? == "race.app")' \
              > /dev/null; then
              touch "$RACE_MARK/mapped-first"
              break
            fi
            sleep 0.1
          done
        fi
        ;;
    esac
    exec $real "$@"
  '';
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
    mkdir -p $HOME $XDG_RUNTIME_DIR $PWD/run2 /build/fontconfig-cache
    chmod 700 $XDG_RUNTIME_DIR $PWD/run2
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
    # a layout is a child of this shell, so an exited one is a zombie
    gone() { case "$(ps -o stat= -p $1)" in "" | Z*) return 0 ;; esac; return 1; }
    layout_gone() { gone $layout; }
    never_gone() { gone $never; }
    log_has() { grep -q "$1" $XDG_RUNTIME_DIR/sway-session-layout.log 2>/dev/null; }

    # The window that has the focus: the keys of the user, or of a test.
    swaymsg workspace number 1 > /dev/null
    foot --app-id holder sleep 600 &
    wait_until 10 has_window holder || bad "the holder window never appeared"

    # --after: an app that shares its program with another one (Helium and a
    # Helium web app) is launched only once that one has a window. Two starts
    # of Helium in the same moment can both miss the other's lock and open one
    # profile twice (packages/helium/README.md).
    python3 $LAYOUT --after second.app first.app \
      3 first.app "sleep 2; touch $PWD/first-started; exec foot --app-id first.app sleep 600" \
      4 second.app "ls $PWD/first-started > $PWD/second-saw 2>&1; exec foot --app-id second.app sleep 600" \
      > after.out 2>&1 &
    layout=$!
    wait_until 15 has_window second.app || bad "the app held back by --after was never launched: $(cat after.out)"
    [ "$(cat second-saw 2>/dev/null)" = "$PWD/first-started" ] \
      && pass "--after launches the second app once the first has a window" \
      || bad "--after did not hold the second app back: $(cat second-saw 2>&1)"
    wait_until 5 on_workspace first.app 3 && wait_until 5 on_workspace second.app 4 \
      && pass "both apps of --after are placed" \
      || bad "--after: first.app is on '$(workspace_of first.app)', second.app on '$(workspace_of second.app)', not 3 and 4"
    wait_until 20 layout_gone || bad "the --after layout did not exit"
    swaymsg '[app_id=holder] focus' > /dev/null
    rm -f $XDG_RUNTIME_DIR/sway-session-layout.log

    # The first app never maps: the second is launched at the deadline, so a
    # browser that does not start does not take the other app with it.
    WAYLAND_DISPLAY=$PWD/run/wayland-1 XDG_RUNTIME_DIR=$PWD/run2 python3 $LAYOUT --after held.app silent.app \
      7 silent.app "sleep 600" 9 held.app "exec foot --app-id held.app sleep 600" \
      > held.out 2>&1 &
    held=$!

    # A layout app that maps its window only after DEADLINE (30 s).
    python3 $LAYOUT 5 late.app "sleep 36; exec foot --app-id late.app sleep 600" \
      > layout.out 2>&1 &
    layout=$!
    wait_until 40 log_has "gave up after" || bad "the layout did not give up at its deadline"
    log_has "gave up after 30s, no window appeared for: late.app" \
      && pass "the deadline still reports what is missing" \
      || bad "the deadline report changed: $(cat $XDG_RUNTIME_DIR/sway-session-layout.log)"

    wait_until 5 has_window held.app \
      && pass "--after launches the second app at the deadline without the first" \
      || bad "the held app was not launched at the deadline: $(cat held.out)"
    wait_until 5 on_workspace held.app 9 \
      && pass "the app launched at the deadline goes home" \
      || bad "the held window is on workspace '$(workspace_of held.app)', not 9"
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

    # Sway too busy to answer: the first subscription of the late watch ends
    # with nothing heard, and the window maps in that gap.
    swaymsg '[app_id=holder] focus' > /dev/null
    rm -f $XDG_RUNTIME_DIR/sway-session-layout.log
    mkdir gapbin run3
    chmod 700 run3
    ln -s ${gapSwaymsg} gapbin/swaymsg
    export GAP_MARK=$PWD/gap-subscribed
    # Meanwhile a layout whose app never maps, to end with Sway below.
    XDG_RUNTIME_DIR=$PWD/run3 python3 $LAYOUT 7 never.app "sleep 600" > never.out 2>&1 &
    never=$!
    PATH=$PWD/gapbin:$PATH python3 $LAYOUT 6 gap.app \
      "sleep 36; exec foot --app-id gap.app sleep 600" > gap.out 2>&1 &
    layout=$!
    wait_until 60 has_window gap.app || bad "the gap window never appeared"
    [ -d "$GAP_MARK" ] || bad "the first subscription was never cut"
    if wait_until 15 on_workspace gap.app 6; then
      pass "a window that maps while the watch is not subscribed goes home"
    else
      bad "the gap window is on workspace '$(workspace_of gap.app)', not 6"
    fi
    sleep 1
    [ "$(focused)" = holder ] && pass "the focus stayed on the holder after the gap" \
      || bad "after the gap the focus is on '$(focused)', not on the holder"
    [ "$(swaymsg -t get_workspaces | jq -r '.[] | select(.focused) | .name')" = 1 ] \
      && pass "workspace 1 stayed the current one after the gap" \
      || bad "the current workspace changed after the gap"
    log_has "subscribing again" && pass "the watch subscribed again" \
      || bad "the log names no new subscription"
    wait_until 20 layout_gone && pass "the layout exits once the gap app is placed" \
      || bad "the layout still runs after the gap app was placed"

    # Sway slow to register the subscription: the window maps after the
    # deadline's last pass and before Sway sends events to the watch.
    swaymsg '[app_id=holder] focus' > /dev/null
    rm -f $XDG_RUNTIME_DIR/sway-session-layout.log
    mkdir racebin
    ln -s ${raceSwaymsg} racebin/swaymsg
    export RACE_MARK=$PWD/race-subscribed
    PATH=$PWD/racebin:$PATH python3 $LAYOUT 8 race.app "sleep 600" > race.out 2>&1 &
    layout=$!
    wait_until 45 has_window race.app || bad "the race window never appeared"
    if wait_until 10 on_workspace race.app 8; then
      pass "a window that maps before Sway registered the subscription goes home"
    else
      bad "the race window is on workspace '$(workspace_of race.app)', not 8"
    fi
    sleep 1
    [ "$(focused)" = holder ] && pass "the focus stayed on the holder after the race" \
      || bad "after the race the focus is on '$(focused)', not on the holder"
    # checked last: the wrapper sees the window a poll after this shell may
    [ -e "$RACE_MARK/mapped-first" ] \
      || bad "the race window did not map before the subscription reached Sway"

    # Sway gone: the watch of the app that never mapped ends, and does not spin.
    grep -q "for late windows of" run3/sway-session-layout.log \
      || bad "the never.app layout is not in its late watch"
    kill $sway
    if wait_until 15 never_gone; then
      pass "the late watch ends when Sway is gone"
    else
      bad "the late watch still runs after Sway is gone"
    fi
    n=$(grep -c "subscribing again" run3/sway-session-layout.log || true)
    [ "$n" -le 3 ] || bad "the late watch subscribed $n times to a gone Sway"

    for f in $XDG_RUNTIME_DIR/sway-session-layout.log run3/sway-session-layout.log; do
      echo "--- $f" >&2
      cat $f >&2
    done
    kill $layout $never $held $sway 2>/dev/null || true
    [ "$(grep -c '^PASS' $out)" -ge 18 ] || { echo "too few cases passed" >&2; fail=1; }
    exit $fail
  ''
