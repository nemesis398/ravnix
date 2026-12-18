# shellcheck shell=bash
# The helper scripts of the bar and the kanshi hook, run in the build sandbox on
# fixtures and on the inputs a machine without the hardware gives them. This is
# the build command of a derivation (tests/desktop/sway.nix), which sets
# scriptList (lines of "name /nix/store/.../bin/name") and kanshiConfig.
# Every check records its failure and goes on; stdenv's errexit would stop at the
# first command that exits non-zero on purpose.
set +e
set -u
result=$out
scriptList=${scriptList:?the derivation sets scriptList}
kanshiConfig=${kanshiConfig:?the derivation sets kanshiConfig}
fail=0
bad() { echo "FAIL: $*" >&2; fail=1; }
ok() { echo "ok: $*"; }

script() { awk -v n="$1" '$1 == n { print $2 }' "$scriptList"; }
work=$PWD/work
mkdir -p "$work"
export XDG_RUNTIME_DIR=$work/run
mkdir -p "$XDG_RUNTIME_DIR"
export HOME=$work/home

# The scripts find Waybar and swaylock by command line and signal or kill them.
# In the build sandbox nothing else runs, but a check run as the developer with
# the sandbox off would reach the developer's own bar and lock screen. So the
# scripts are told to match only the stand-ins this test starts, whose names
# are unique, and decoys named like the real programs prove that nothing else
# is touched.
export WAYBAR_MATCH='^ravnix-test-waybar( |$)'
export SWAYLOCK_MATCH='^ravnix-test-swaylock( |$)'
# Stand-ins and decoys wait for a signal and have no timer, so a slow run cannot
# let one expire and read as "was killed". They end when the test kills them,
# and the exit trap kills any that a failed run left behind.
# shellcheck disable=SC2046 # the job ids are meant to split
trap 'kill $(jobs -p) 2>/dev/null; [ -z "${lockers_parent:-}" ] || pkill -P "$lockers_parent" 2>/dev/null' EXIT
decoy() { # decoy NAME: a process whose command line starts with NAME, sets decoy_pid
  ( exec -a "$1" python3 -c 'import signal
while True:
    signal.pause()' ) &
  decoy_pid=$!
}
decoy waybar
decoy_waybar=$decoy_pid
decoy swaylock
decoy_swaylock=$decoy_pid
# No test may read the machine it runs on: every script that has a /sys seam
# is given an empty one unless the test builds a fixture.
sysfs_empty=$work/sysfs-empty
mkdir -p "$sysfs_empty"
export SYSFS=$sysfs_empty

# A power supply fixture: ps NAME key=value...
ps() {
  local dir=$1 name=$2
  shift 2
  mkdir -p "$dir/$name"
  local kv
  for kv in "$@"; do printf '%s\n' "${kv#*=}" >"$dir/$name/${kv%%=*}"; done
}

json_ok() { # json_ok LABEL OUTPUT
  if printf '%s' "$2" | jq -e 'type == "object" and (.text | type == "string")' >/dev/null 2>&1; then
    ok "$1 prints a JSON object with text"
  else
    bad "$1 did not print a JSON object with a text: $2"
  fi
}

# ── every bar script, on a machine without what it reads ─────────────────────
empty=$work/empty
mkdir -p "$empty"
for name in waybar-battery waybar-peripherals waybar-powerdraw waybar-gpu waybar-gputemp waybar-clock; do
  out=$(PSDIR=$empty RAPL=$empty/none "$(script $name)" 2>&1)
  rc=$?
  [ $rc = 0 ] || bad "$name exited $rc on an empty machine: $out"
  json_ok "$name (empty machine)" "$out"
done
out=$(PSDIR=$empty "$(script waybar-battery)")
[ "$out" = '{"text":""}' ] || bad "waybar-battery shows something without a battery: $out"
out=$(PSDIR=$empty "$(script waybar-peripherals)")
[ "$out" = '{"text":""}' ] || bad "waybar-peripherals shows something without a peripheral: $out"

# ── waybar-battery ───────────────────────────────────────────────────────────
b=$work/bat
battery() { PSDIR=$b "$(script waybar-battery)"; }
accent_span="color='#"
rm -rf "$b"
ps "$b" BAT0 type=Battery capacity=80 status=Discharging
out=$(battery)
if [ "$(jq -r .class <<<"$out")" != battery ] || ! jq -r .text <<<"$out" | grep -q '80%'; then
  bad "battery at 80%: $out"
fi
jq -r .text <<<"$out" | grep -qF "$accent_span" || bad "the battery icon is not tinted with the accent: $out"
ps "$b" BAT0 type=Battery capacity=28 status=Discharging
[ "$(jq -r .class <<<"$(battery)")" = warning ] || bad "28% is no warning"
ps "$b" BAT0 type=Battery capacity=15 status=Discharging
[ "$(jq -r .class <<<"$(battery)")" = critical ] || bad "15% is no critical"
ps "$b" BAT0 type=Battery capacity=250 status=Discharging
jq -r .text <<<"$(battery)" | grep -q ' 100%' || bad "a capacity of 250 is not clamped to 100%"
ps "$b" BAT0 type=Battery capacity=abc status=Discharging
out=$(battery)
json_ok "waybar-battery (capacity abc)" "$out"
[ "$(jq -r .class <<<"$out")" = critical ] || bad "an unreadable capacity should read as empty, not as full: $out"
ps "$b" BAT0 type=Battery capacity=50 status=Charging power_now=15000000
out=$(battery)
[ "$(jq -r .class <<<"$out")" = charging ] || bad "charging has no class charging"
jq -r .tooltip <<<"$out" | grep -qF 'Charging at 15.0 W' || bad "the charge power is not in the tooltip: $out"
ps "$b" BAT0 type=Battery capacity=97 status="Not charging" charge_types="Standard [Long_Life]"
jq -r .tooltip <<<"$(battery)" | grep -qF 'Charge mode: Long_Life' || bad "the charge ceiling is not in the tooltip"
rm -rf "$b"
ps "$b" hid-1-battery type=Battery scope=Device capacity=5 status=Discharging
[ "$(battery)" = '{"text":""}' ] || bad "a peripheral's battery was taken for the system battery"
ps "$b" BAT0 type=Battery capacity=60 status=Discharging
jq -r .text <<<"$(battery)" | grep -q '60%' || bad "the system battery is not found next to a peripheral"
ok "waybar-battery states"

# ── waybar-peripherals ───────────────────────────────────────────────────────
p=$work/periph
peripherals() { PSDIR=$p MAGIC_CMD=${MAGIC_CMD:-none} "$(script waybar-peripherals)"; }
rm -rf "$p"
ps "$p" hid-a-1 type=Battery scope=Device capacity=45 status=Discharging model_name="Mouse"
[ "$(peripherals)" = '{"text":""}' ] || bad "a peripheral at 45% shows"
ps "$p" hid-b-1 type=Battery scope=Device capacity=28 status=Discharging model_name="Trackpad"
out=$(peripherals)
[ "$(jq -r .class <<<"$out")" = warning ] && [ "$(jq -r .text <<<"$out")" = "󰂃 28%" ] || bad "one peripheral at 28%: $out"
ps "$p" hid-b-2 type=Battery scope=Device capacity=22 status=Discharging model_name="Trackpad"
out=$(peripherals)
[ "$(jq -r .text <<<"$out")" = "󰂃 22%" ] || bad "the same device twice is not reduced to the lower reading: $out"
ps "$p" hid-c-1 type=Battery scope=Device capacity=12 status=Discharging model_name="Keyboard"
out=$(peripherals)
[ "$(jq -r .text <<<"$out")" = "󰂃 12% (2)" ] && [ "$(jq -r .class <<<"$out")" = critical ] || bad "two low devices: $out"
jq -r .tooltip <<<"$out" | grep -q 'Trackpad: 22%' || bad "the tooltip lacks the trackpad: $out"
ps "$p" hid-c-1 type=Battery scope=Device capacity=12 status=Charging model_name="Keyboard"
[ "$(jq -r .text <<<"$(peripherals)")" = "󰂃 22%" ] || bad "a charging peripheral still warns"
ps "$p" hid-d-1 type=Battery scope=Device capacity=zz status=Discharging model_name="Broken"
json_ok "waybar-peripherals (capacity zz)" "$(peripherals)"
ps "$p" hid-e-1 type=Battery scope=Device capacity=7 status=Discharging model_name='Quote"Back\Slash'
out=$(peripherals)
json_ok "waybar-peripherals (quote and backslash in a name)" "$out"
magic=$work/magic
printf '#!/bin/sh\nprintf "9\\tDischarging\\tMagic Mouse\\n"\n' >"$magic"
chmod +x "$magic"
out=$(MAGIC_CMD=$magic peripherals)
jq -r .tooltip <<<"$out" | grep -q 'Magic Mouse: 9%' || bad "the hardware-read device is not merged in: $out"
ok "waybar-peripherals states"

# ── waybar-powerdraw ─────────────────────────────────────────────────────────
d=$work/draw
rm -rf "$d"
ps "$d" BAT0 type=Battery capacity=60 status=Discharging power_now=12345000
out=$(PSDIR=$d RAPL=$empty/none "$(script waybar-powerdraw)")
jq -r .text <<<"$out" | grep -q ' 12W$' || bad "the battery draw is not in the bar: $out"
jq -r .text <<<"$out" | grep -qF "$accent_span" || bad "the power icon is not tinted with the accent"
rm -rf "$d"
ps "$d" BAT0 type=Battery capacity=100 status=Full
out=$(PSDIR=$d RAPL=$empty/none "$(script waybar-powerdraw)")
json_ok "waybar-powerdraw (AC)" "$out"

# ── waybar-gpu and waybar-gputemp: the classes, on a fixture of /sys ─────────
gpu_class() { jq -r .class <<<"$("$(script waybar-gpu)")"; }
gpu_text() { jq -r .text <<<"$("$(script waybar-gpu)")"; }
gpu_is() { [ "$(gpu_class)" = "$1" ] && gpu_text | grep -q "$2"; } # CLASS TEXT-PATTERN
rm -rf "$work/sys-gpu"
export SYSFS=$work/sys-gpu
# a card of another driver comes first and must be skipped
mkdir -p "$SYSFS/class/drm/card0/device" "$SYSFS/class/drm/card1/device"
printf 'DRIVER=i915\n' >"$SYSFS/class/drm/card0/device/uevent"
printf '99\n' >"$SYSFS/class/drm/card0/device/gpu_busy_percent"
printf 'DRIVER=amdgpu\n' >"$SYSFS/class/drm/card1/device/uevent"
busy() { printf '%s\n' "$1" >"$SYSFS/class/drm/card1/device/gpu_busy_percent"; }
busy 12
gpu_is gpu ' 12%$' || bad "gpu at 12%: $(gpu_class) $(gpu_text)"
busy 79
[ "$(gpu_class)" = gpu ] || bad "gpu at 79% is $(gpu_class), not plain"
busy 80
[ "$(gpu_class)" = warning ] || bad "gpu at 80% is $(gpu_class), not warning"
busy 94
[ "$(gpu_class)" = warning ] || bad "gpu at 94% is $(gpu_class), not warning"
busy 95
[ "$(gpu_class)" = critical ] || bad "gpu at 95% is $(gpu_class), not critical"
busy 100
[ "$(gpu_class)" = critical ] || bad "gpu at 100% is $(gpu_class), not critical"
busy abc
gpu_is gpu ' 0%$' || bad "an unreadable gpu load is not shown as 0%: $(gpu_text)"
busy ""
[ "$(gpu_class)" = gpu ] || bad "an empty gpu load is not plain"
rm -f "$SYSFS/class/drm/card1/device/uevent"
busy 99
gpu_text | grep -q ' 0%$' || bad "a card without a driver line was taken for the amdgpu: $(gpu_text)"
ok "waybar-gpu classes"

temp_class() { jq -r .class <<<"$("$(script waybar-gputemp)")"; }
temp_text() { jq -r .text <<<"$("$(script waybar-gputemp)")"; }
temp_is() { [ "$(temp_class)" = "$1" ] && temp_text | grep -q "$2"; } # CLASS TEXT-PATTERN
rm -rf "$work/sys-temp"
export SYSFS=$work/sys-temp
mkdir -p "$SYSFS/class/hwmon/hwmon0" "$SYSFS/class/hwmon/hwmon1" "$SYSFS/class/hwmon/hwmon2"
printf 'nvme\n' >"$SYSFS/class/hwmon/hwmon0/name"
printf '99000\n' >"$SYSFS/class/hwmon/hwmon0/temp1_input"
printf 'amdgpu\n' >"$SYSFS/class/hwmon/hwmon1/name" # an amdgpu with no edge temperature: skipped
printf 'amdgpu\n' >"$SYSFS/class/hwmon/hwmon2/name"
tempc() { printf '%s\n' "$1" >"$SYSFS/class/hwmon/hwmon2/temp1_input"; }
tempc 45000
temp_is gpu ' 45°C$' || bad "gpu temperature 45: $(temp_class) $(temp_text)"
tempc 79999
temp_is gpu ' 79°C$' || bad "gpu temperature 79.999 is not 79 and plain: $(temp_text)"
tempc 80000
[ "$(temp_class)" = warning ] || bad "gpu temperature 80 is $(temp_class), not warning"
tempc 89999
[ "$(temp_class)" = warning ] || bad "gpu temperature 89.999 is $(temp_class), not warning"
tempc 90000
[ "$(temp_class)" = critical ] || bad "gpu temperature 90 is $(temp_class), not critical"
tempc 120000
[ "$(temp_class)" = critical ] || bad "gpu temperature 120 is $(temp_class), not critical"
tempc junk
temp_is gpu ' 0°C$' || bad "an unreadable gpu temperature is not shown as 0: $(temp_text)"
ok "waybar-gputemp classes"

# ── waybar-powerdraw on the GPU side: watts of the amdgpu, and the dGPU's state
rm -rf "$work/sys-draw" "$d"
export SYSFS=$work/sys-draw
ps "$d" AC type=Mains
mkdir -p "$SYSFS/class/hwmon/hwmon0" "$SYSFS/bus/pci/drivers/nvidia" "$work/pci-nvidia/power"
printf 'amdgpu\n' >"$SYSFS/class/hwmon/hwmon0/name"
printf '15000000\n' >"$SYSFS/class/hwmon/hwmon0/power1_average"
draw() { PSDIR=$d RAPL=$empty/none "$(script waybar-powerdraw)"; }
out=$(draw)
jq -r .text <<<"$out" | grep -q ' 15W$' || bad "the amdgpu's 15 W is not the draw on AC: $out"
jq -r .tooltip <<<"$out" | grep -qF 'GPU: 15 W' || bad "the tooltip does not name the GPU: $out"
ln -s "$work/pci-nvidia" "$SYSFS/bus/pci/drivers/nvidia/0000:01:00.0"
printf 'suspended\n' >"$work/pci-nvidia/power/runtime_status"
out=$(draw)
{ jq -r .tooltip <<<"$out" | grep -qF 'iGPU: 15 W' && jq -r .tooltip <<<"$out" | grep -qF 'dGPU: suspended'; } || bad "a suspended dGPU is not reported, or the amdgpu is not the iGPU: $out"
jq -r .text <<<"$out" | grep -q 'dGPU' && bad "a suspended dGPU is marked in the bar: $out"
printf 'active\n' >"$work/pci-nvidia/power/runtime_status"
out=$(draw)
jq -r .text <<<"$out" | grep -q ' 15W+dGPU$' || bad "an active dGPU is not marked +dGPU: $out"
rm -f "$SYSFS/class/hwmon/hwmon0/power1_average"
printf '9000000\n' >"$SYSFS/class/hwmon/hwmon0/power1_input"
jq -r .text <<<"$(draw)" | grep -q ' 9W+dGPU$' || bad "power1_input is not the fallback of power1_average: $(draw)"
rm -rf "$SYSFS/class/hwmon/hwmon0"
out=$(draw)
{ jq -r .text <<<"$out" | grep -q -- '--' && jq -r .tooltip <<<"$out" | grep -qF 'No readable power sensor'; } || bad "no sensor at all is not said so: $out"
export SYSFS=$sysfs_empty
ok "waybar-powerdraw GPU side"

# ── waybar-clock ─────────────────────────────────────────────────────────────
clock=$(script waybar-clock)
rm -rf "$XDG_RUNTIME_DIR"
mkdir -p "$XDG_RUNTIME_DIR"
out=$("$clock")
jq -r .text <<<"$out" | grep -Eq '^[A-Z][a-z]{2} [0-9]{2}:[0-9]{2}$' || bad "the time view is not 'Mon 14:32': $out"
"$clock" toggle
[ "$(cat "$XDG_RUNTIME_DIR/waybar-clock-mode")" = date ] || bad "toggle did not switch to the date"
jq -r .text <<<"$("$clock")" | grep -Eq '^W[0-9]{2} [0-9]{4}-[0-9]{2}-[0-9]{2}$' || bad "the date view is not 'W36 2026-09-03'"
"$clock" toggle
[ "$(cat "$XDG_RUNTIME_DIR/waybar-clock-mode")" = time ] || bad "a second toggle did not switch back"
stubs=$work/stubs
mkdir -p "$stubs"
printf '#!/bin/sh\nprintf "09:00-10:00 Lunch & Learn <b>R&D</b>\\n"\n' >"$stubs/khal"
chmod +x "$stubs/khal"
rm -f "$XDG_RUNTIME_DIR/waybar-clock-agenda"
out=$(PATH=$stubs:$PATH "$clock")
tip=$(jq -r .tooltip <<<"$out")
case "$tip" in
*'Lunch &amp; Learn &lt;b&gt;R&amp;D&lt;/b&gt;'*) ok "a khal agenda is escaped for Pango" ;;
*) bad "the agenda is not escaped for Pango: $tip" ;;
esac
rm -f "$XDG_RUNTIME_DIR/waybar-clock-agenda"
tip=$(jq -r .tooltip <<<"$("$clock")")
[ -n "$tip" ] || bad "without khal the tooltip is empty"

# ── Waybar is found by its command line, as NixOS's wrapper names the process
# .waybar-wrapped: a stand-in called waybar by argv[0] only, like the wrapper's.
fake_waybar() { # fake_waybar SIGNAL-LOG: starts it, sets fake_pid
  ( exec -a ravnix-test-waybar python3 -c 'import signal, sys
def note(*_):
    open(sys.argv[1], "a").write("x")
signal.signal(signal.SIGRTMIN + 8, note)
while True:
    signal.pause()' "$1" ) &
  fake_pid=$!
  sleep 1
}
sigfile=$work/signalled
: >"$sigfile"
fake_waybar "$sigfile"
"$clock" toggle
sleep 1
[ -s "$sigfile" ] || bad "waybar-clock toggle did not signal a Waybar whose process is not called waybar"
kill "$fake_pid" 2>/dev/null
wait "$fake_pid" 2>/dev/null
rm -rf "$XDG_RUNTIME_DIR"
mkdir -p "$XDG_RUNTIME_DIR"
printf 'none\n' >"$XDG_RUNTIME_DIR/waybar-mode"
fake_waybar "$sigfile"
launch=$(script waybar-launch)
if ! "$launch"; then bad "waybar-launch fails in mode none"; fi
if kill -0 "$fake_pid" 2>/dev/null; then
  bad "waybar-launch did not stop the running Waybar"
  kill "$fake_pid" 2>/dev/null
fi
wait "$fake_pid" 2>/dev/null
ok "Waybar is found and signalled by its command line"

# ── keep-awake's unlock handler ends a swaylock whose process is called
# .swaylock-wrapped, as on NixOS: the line is cut out of the script itself.
keep=$(script keep-awake)
handler=$(grep -m1 -o "unlock  *'[^']*'" "$keep" | sed "s/^unlock  *'//; s/'\$//")
[ -n "$handler" ] || bad "keep-awake has no unlock handler for swayidle"
( exec -a ravnix-test-swaylock python3 -c 'import signal, sys
signal.signal(signal.SIGUSR1, lambda *_: sys.exit(0))
while True:
    signal.pause()' ) &
fake_pid=$!
sleep 1
USER=$(id -un) sh -c "$handler" >/dev/null 2>&1
sleep 1
if kill -0 "$fake_pid" 2>/dev/null; then
  bad "the unlock handler of keep-awake did not end a swaylock called .swaylock-wrapped: $handler"
  kill "$fake_pid" 2>/dev/null
fi
wait "$fake_pid" 2>/dev/null
ok "keep-awake unlock handler"

# The handler as it runs on the laptop: its own pattern, with no SWAYLOCK_MATCH.
# The pkill it calls is a stand-in that adds -P, so that only the children of one
# subshell of this test can be reached, never a lock screen of the developer and
# not the decoys above. A swaylock is signalled; things that only contain the
# word are not.
children_only=$work/children-only
lockers=$work/lockers
mkdir -p "$children_only" "$lockers"
(
  for name in swaylock swaylockd xswaylock; do
    ( exec -a "$name" python3 -c 'import os, signal, sys
open(sys.argv[1], "w").write(str(os.getpid()))
while True:
    signal.pause()' "$lockers/$name.pid" ) &
  done
  wait
) &
lockers_parent=$!
printf '#!/bin/sh\nexec %s -P %s "$@"\n' "$(command -v pkill)" "$lockers_parent" >"$children_only/pkill"
chmod +x "$children_only/pkill"
sleep 1
env -u SWAYLOCK_MATCH USER="$(id -un)" PATH="$children_only:$PATH" sh -c "$handler" >/dev/null 2>&1
sleep 1
if kill -0 "$(cat "$lockers/swaylock.pid")" 2>/dev/null; then
  bad "the default pattern of keep-awake's unlock handler does not match a swaylock: $handler"
fi
kill -0 "$(cat "$lockers/swaylockd.pid")" 2>/dev/null || bad "the default pattern of keep-awake's unlock handler matches swaylockd"
kill -0 "$(cat "$lockers/xswaylock.pid")" 2>/dev/null || bad "the default pattern of keep-awake's unlock handler matches xswaylock"
pkill -P "$lockers_parent" 2>/dev/null
kill "$lockers_parent" 2>/dev/null
wait "$lockers_parent" 2>/dev/null
ok "keep-awake unlock handler, default pattern"

# ── keep-awake hands swayidle to Sway ────────────────────────────────────────
# swayidle has to be Sway's child: a child of whoever ran keep-awake shares
# that one's environment and cgroup. energy-watch runs `keep-awake set off` on
# every unplug, so its swayidle died with each restart of the watcher, and
# kept the watcher's SWAYSOCK after a logout (2026-11-30: lock-screen's
# swaymsg could not connect, and the lock came up without its image). So
# keep-awake asks Sway to run it again, and only Sway's run starts swayidle;
# without a Sway to ask, it starts swayidle itself. The script's own PATH
# puts the real swaymsg and swayidle first, so the stand-ins come in through
# SWAYMSG_BIN and SWAYIDLE_BIN; the pkill then looks for the stand-in's name
# only, and a decoy called swayidle must survive it all.
ka=$work/keep-awake
mkdir -p "$ka/bin" "$ka/decoy"
sh_path=$(command -v sh)
# The single quotes are meant: the stand-ins expand $* and KA_SWAYMSG_RC
# when they run.
# shellcheck disable=SC2016
printf '#!%s\nprintf "%%s\\n" "$*" >>"%s/swaymsg.log"\nexit "${KA_SWAYMSG_RC:-0}"\n' "$sh_path" "$ka" >"$ka/bin/swaymsg"
printf '#!%s\nprintf "%%s\\n" "$*" >>"%s/swayidle.log"\n' "$sh_path" "$ka" >"$ka/bin/rt-swayidle"
printf '#!%s\nwhile :; do sleep 1; done\n' "$sh_path" >"$ka/decoy/swayidle"
chmod +x "$ka/bin/swaymsg" "$ka/bin/rt-swayidle" "$ka/decoy/swayidle"
ka_env() { SWAYMSG_BIN=$ka/bin/swaymsg SWAYIDLE_BIN=$ka/bin/rt-swayidle "$@"; }
"$ka/decoy/swayidle" &
decoy_swayidle=$!
ka_wait() { for _ in $(seq 50); do [ -s "$1" ] && return 0; sleep 0.1; done; return 1; }
ka_run() { ka_env "$keep" "$@"; }
rm -f "$XDG_RUNTIME_DIR/keep-awake"

ka_run start || bad "keep-awake start fails with a Sway to hand swayidle to"
sleep 0.5
[ ! -e "$ka/swayidle.log" ] || bad "keep-awake started swayidle itself though Sway took the job: $(cat "$ka/swayidle.log")"
[ "$(wc -l <"$ka/swaymsg.log" 2>/dev/null)" = 1 ] || bad "keep-awake did not ask Sway once: $(cat "$ka/swaymsg.log" 2>/dev/null)"
handed=$(sed -n 's/^exec //p' "$ka/swaymsg.log" 2>/dev/null)
if [ -z "$handed" ]; then
  bad "keep-awake asked Sway for no exec: $(cat "$ka/swaymsg.log" 2>/dev/null)"
else
  # What Sway runs: through sh, as Sway does.
  ka_env sh -c "$handed"
  ka_wait "$ka/swayidle.log" || bad "Sway's run of keep-awake did not start swayidle: $handed"
  grep -q 'lock-screen' "$ka/swayidle.log" || bad "the swayidle of Sway's run has no lock handler: $(cat "$ka/swayidle.log")"
  [ "$(wc -l <"$ka/swaymsg.log")" = 1 ] || bad "Sway's run of keep-awake asked Sway again: $(cat "$ka/swaymsg.log")"
fi

rm -f "$ka/swaymsg.log" "$ka/swayidle.log"
KA_SWAYMSG_RC=1 ka_run set on || bad "keep-awake set on fails without a Sway"
ka_wait "$ka/swayidle.log" || bad "without a Sway to ask, keep-awake did not start swayidle itself"
! grep -q 'timeout' "$ka/swayidle.log" || bad "keep-awake on started a swayidle with idle timeouts: $(cat "$ka/swayidle.log")"

kill -0 "$decoy_swayidle" 2>/dev/null || bad "a process called swayidle was killed: keep-awake does not stay with SWAYIDLE_BIN"
kill "$decoy_swayidle" 2>/dev/null
wait "$decoy_swayidle" 2>/dev/null
ok "keep-awake hands swayidle to Sway"

# ── waybar-mode cycles full, focus, none ─────────────────────────────────────
mode=$(script waybar-mode)
printf '#!/bin/sh\necho launched >>"%s/launches"\n' "$XDG_RUNTIME_DIR" >"$stubs/waybar-launch"
chmod +x "$stubs/waybar-launch"
rm -rf "$XDG_RUNTIME_DIR"
mkdir -p "$XDG_RUNTIME_DIR"
seq=""
for _ in 1 2 3 4; do
  PATH=$stubs:$PATH "$mode"
  seq="$seq $(cat "$XDG_RUNTIME_DIR/waybar-mode")"
done
[ "$seq" = " focus none full focus" ] || bad "the bar modes cycle as$seq, not focus none full focus"
[ "$(wc -l <"$XDG_RUNTIME_DIR/launches")" = 4 ] || bad "waybar-mode did not relaunch the bar every time"
printf 'garbage\n' >"$XDG_RUNTIME_DIR/waybar-mode"
PATH=$stubs:$PATH "$mode"
[ "$(cat "$XDG_RUNTIME_DIR/waybar-mode")" = full ] || bad "an unknown mode does not fall back to full"
ok "waybar-mode cycle"

# ── sway-powermenu logout: the session's units stop before Sway exits ────────
# A logout that leaves sway-session.target active leaves the next login
# without its keyring unlock and its autostart: the start of an active target
# does nothing. The stop comes first, and a failed stop still logs out.
pm=$(script sway-powermenu)
pmfakes=$work/powermenu-fakes
pmlog=$work/powermenu.log
mkdir -p "$pmfakes"
# shellcheck disable=SC2016 # the fake expands it when it runs, not here
printf '#!/bin/sh\necho "systemctl $*" >>"%s"\nexit "${FAKE_SYSTEMCTL_RC:-0}"\n' "$pmlog" >"$pmfakes/systemctl"
printf '#!/bin/sh\necho "swaymsg $*" >>"%s"\n' "$pmlog" >"$pmfakes/swaymsg"
# The journal says what the logout did (checklist 3 found no stop there and
# could not tell whether the logout ran at all), and a logger that fails
# still logs out.
# shellcheck disable=SC2016 # the fake expands it when it runs, not here
printf '#!/bin/sh\necho "logger $*" >>"%s"\nexit "${FAKE_LOGGER_RC:-0}"\n' "$pmlog" >"$pmfakes/logger"
chmod +x "$pmfakes/systemctl" "$pmfakes/swaymsg" "$pmfakes/logger"
for rc in 0 1; do
  for lrc in 0 1; do
    want=$(printf 'logger -t sway-powermenu logout: stopping sway-session.target\nsystemctl --user stop sway-session.target\nlogger -t sway-powermenu logout: the stop exited %s, now swaymsg exit\nswaymsg exit' "$rc")
    : >"$pmlog"
    FAKE_LOGGER_RC=$lrc FAKE_SYSTEMCTL_RC=$rc PATH=$pmfakes:$PATH "$pm" logout </dev/null >/dev/null 2>&1
    [ "$(cat "$pmlog")" = "$want" ] || bad "sway-powermenu logout, with a stop that exits $rc and a logger that exits $lrc, ran: $(cat "$pmlog")"
  done
done
: >"$pmlog"
PATH=$pmfakes:$PATH "$pm" frobnicate </dev/null >/dev/null 2>&1
rc=$?
[ $rc = 2 ] || bad "sway-powermenu with an unknown argument exits $rc, not 2"
[ ! -s "$pmlog" ] || bad "sway-powermenu with an unknown argument ran: $(cat "$pmlog")"
ok "sway-powermenu logout"

# ── sway-session-layout: the journal gets each line the runtime file does ────
# R20's evidence: a login that left the apps unplaced held no trace in the
# journal. log() writes to it under the tag sway-session-layout and keeps the
# runtime-dir file, and a logger that fails or is missing never stops the layout.
sl=$(script sway-session-layout)
slfakes=$work/layout-fakes
sllog=$work/layout.log
slrun=$work/layout-run
mkdir -p "$slfakes" "$slrun"
: >"$slrun/sway.sock"
# shellcheck disable=SC2016 # the fake expands it when it runs, not here
printf '#!/bin/sh\necho "logger $*" >>"%s"\nexit "${FAKE_LOGGER_RC:-0}"\n' "$sllog" >"$slfakes/logger"
cat >"$slfakes/swaymsg" <<'FAKE'
#!/bin/sh
[ "$2" = get_tree ] && echo '{"type":"root","nodes":[{"type":"workspace","name":"2","nodes":[{"id":7,"app_id":"test.app","name":"t","nodes":[]}]}]}'
exit 0
FAKE
chmod +x "$slfakes/logger" "$slfakes/swaymsg"
for lrc in 0 1 missing; do
  : >"$sllog"
  rm -f "$slrun/sway-session-layout.log"
  if [ "$lrc" = missing ]; then
    # a PATH without logger: swaymsg alone, not the rest of $PATH, where a
    # real logger may be
    mkdir -p "$work/layout-nologger"
    cp "$slfakes/swaymsg" "$work/layout-nologger/swaymsg"
    slpath=$work/layout-nologger
  else
    slpath=$slfakes:$PATH
  fi
  FAKE_LOGGER_RC=$lrc SWAYSOCK=$slrun/sway.sock XDG_RUNTIME_DIR=$slrun PATH=$slpath "$sl" 2 test.app true </dev/null >/dev/null 2>&1
  rc=$?
  [ $rc = 0 ] || bad "sway-session-layout with logger '$lrc' exits $rc"
  grep -q 'test.app: already open, not launched' "$slrun/sway-session-layout.log" || bad "sway-session-layout with logger '$lrc' left no runtime file line"
  if [ "$lrc" != missing ]; then
    grep -q '^logger -t sway-session-layout .*placing 1 app(s)$' "$sllog" || bad "sway-session-layout with logger '$lrc' did not log the start to the journal: $(cat "$sllog")"
    grep -q '^logger -t sway-session-layout .*test.app: con_id 7 already on workspace 2$' "$sllog" || bad "sway-session-layout with logger '$lrc' did not log the placement to the journal: $(cat "$sllog")"
  fi
done
ok "sway-session-layout journal"

# ── the kanshi hook ──────────────────────────────────────────────────────────
hook=$(grep -o '/nix/store/[^ ]*-kanshi-exec' "$kanshiConfig" | head -n1)
[ -x "$hook" ] || bad "the kanshi hook $hook is not an executable"
fakes=$work/fakes
mkdir -p "$fakes"
log=$work/hook.log
for c in energy backdrop sway-tablet; do
  printf '#!/bin/sh\necho "%s $*" >>"%s"\n' "$c" "$log" >"$fakes/$c"
  chmod +x "$fakes/$c"
done
: >"$log"
PATH=$fakes:$PATH "$hook" || bad "the hook fails when panel-crtc is not installed"
[ "$(cat "$log")" = "$(printf 'energy refresh\nbackdrop wallpaper\nsway-tablet reapply')" ] || bad "the hook, without panel-crtc, ran: $(cat "$log")"
printf '#!/bin/sh\necho "panel-crtc $*" >>"%s"\n' "$log" >"$fakes/panel-crtc"
chmod +x "$fakes/panel-crtc"
: >"$log"
PATH=$fakes:$PATH "$hook"
[ "$(cat "$log")" = "$(printf 'panel-crtc --fix\nenergy refresh\nbackdrop wallpaper\nsway-tablet reapply')" ] || bad "the hook does not run the four in order: $(cat "$log")"
: >"$log"
if ! PATH=/nonexistent "$hook" 2>/dev/null || [ -s "$log" ]; then
  bad "the hook fails or runs something with nothing installed"
fi
ok "kanshi hook"

# ── sway-volume ──────────────────────────────────────────────────────────────
vol=$(script sway-volume)
pa=$work/pa
mkdir -p "$pa"
cat >"$stubs/pactl" <<STUB
#!/bin/sh
case "\$1" in
  get-sink-volume) [ -f "$pa/broken" ] && exit 1
                   [ -f "$pa/garbage" ] && { echo "Volume: n/a"; exit 0; }
                   echo "Volume: front-left: 32768 /  \$(cat "$pa/volume")% / -18.06 dB,   front-right: 32768 /  \$(cat "$pa/volume")% / -18.06 dB" ;;
  set-sink-volume) echo "\${3%\%}" >"$pa/volume" ;;
  get-sink-mute) echo "Mute: \$(cat "$pa/mute")" ;;
esac
STUB
cat >"$stubs/notify-send" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >>"$pa/notifications"
STUB
chmod +x "$stubs/pactl" "$stubs/notify-send"
volume() { # volume START ARGS...: the volume after the run
  printf '%s\n' "$1" >"$pa/volume"
  echo no >"$pa/mute"
  : >"$pa/notifications"
  shift
  PACTL=$stubs/pactl NOTIFY_SEND=$stubs/notify-send "$vol" "$@" 2>/dev/null
  cat "$pa/volume"
}
[ "$(volume 50 --increase 5)" = 55 ] || bad "sway-volume: 50 + 5 is not 55"
[ "$(volume 98 --limit 100 --increase 5)" = 100 ] || bad "sway-volume goes above the limit"
[ "$(volume 3 --decrease 5)" = 0 ] || bad "sway-volume goes below 0"
[ "$(volume 50 --limit 80 --set-volume 150)" = 80 ] || bad "sway-volume --set-volume ignores the limit"
[ "$(volume 50)" = 50 ] || bad "sway-volume changes the volume when asked only to show it"
volume 50 --increase 5 >/dev/null
grep -q 'int:value:55' "$pa/notifications" || bad "the notification does not carry the new volume: $(cat "$pa/notifications")"
grep -q 'synchronous' "$pa/notifications" || bad "the notification does not replace the one before"
echo yes >"$pa/mute"
PACTL=$stubs/pactl NOTIFY_SEND=$stubs/notify-send "$vol" >/dev/null 2>&1
grep -q 'muted' "$pa/notifications" || bad "a muted sink is not shown as muted"
for args in "--increase abc" "--increase" "--limit 5;ls" "--set-volume x[\$(touch $pa/pwned)]" "--frobnicate" "--sink"; do
  # shellcheck disable=SC2086
  PACTL=$stubs/pactl NOTIFY_SEND=$stubs/notify-send "$vol" $args >/dev/null 2>&1
  [ $? = 2 ] || bad "sway-volume $args is not refused with status 2"
done
[ ! -e "$pa/pwned" ] || bad "sway-volume ran a command from an argument"
: >"$pa/broken"
# pactl cannot be read: nothing is set (a volume key during a hiccup must not
# turn the sound off or set it to the step), nothing is shown, and the status
# says so.
for args in "--increase 5" "--decrease 5" "--set-volume 30" ""; do
  printf '40\n' >"$pa/volume"
  echo no >"$pa/mute"
  : >"$pa/notifications"
  : >"$pa/broken"
  # shellcheck disable=SC2086
  PACTL=$stubs/pactl NOTIFY_SEND=$stubs/notify-send "$vol" $args >/dev/null 2>&1
  rc=$?
  rm -f "$pa/broken"
  [ $rc = 1 ] || bad "sway-volume $args exits $rc when pactl cannot be read, not 1"
  [ ! -s "$pa/notifications" ] || bad "sway-volume $args shows a volume it could not read: $(cat "$pa/notifications")"
  case $args in
    "--increase 5"|"--decrease 5"|"") [ "$(cat "$pa/volume")" = 40 ] || bad "sway-volume $args changed an unreadable volume to $(cat "$pa/volume")" ;;
  esac
done
# pactl answers, with no number in it.
printf '40\n' >"$pa/volume"
: >"$pa/notifications"
: >"$pa/garbage"
PACTL=$stubs/pactl NOTIFY_SEND=$stubs/notify-send "$vol" --increase 5 >/dev/null 2>&1
[ $? = 1 ] || bad "sway-volume takes an answer without a number for a volume"
[ "$(cat "$pa/volume")" = 40 ] || bad "sway-volume changed the volume after an answer without a number"
rm -f "$pa/garbage"
ok "sway-volume"

# ── sway-volume: the microphone key ──────────────────────────────────────────
# The F4 key toggles the default source and shows the new state, as the volume
# keys do.
cat >"$stubs/pactl" <<STUB
#!/bin/sh
case "\$1" in
  get-sink-volume) echo "Volume: front-left: 32768 /  \$(cat "$pa/volume")% / -18.06 dB" ;;
  set-sink-volume) echo "\${3%\%}" >"$pa/volume" ;;
  get-sink-mute) echo "Mute: \$(cat "$pa/mute")" ;;
  set-source-mute) [ -f "$pa/mic-broken" ] && exit 1
                   [ "\$3" = toggle ] || exit 2
                   if [ "\$(cat "$pa/mic")" = yes ]; then echo no >"$pa/mic"; else echo yes >"$pa/mic"; fi ;;
  get-source-mute) [ -f "$pa/mic-broken" ] && exit 1
                   echo "Mute: \$(cat "$pa/mic")" ;;
esac
STUB
chmod +x "$stubs/pactl"
mic() { # mic START: the state after one press, and what was shown
  printf '%s\n' "$1" >"$pa/mic"
  : >"$pa/notifications"
  PACTL=$stubs/pactl NOTIFY_SEND=$stubs/notify-send "$vol" --toggle-mic >/dev/null 2>&1
  echo $? >"$pa/mic-rc"
  cat "$pa/mic"
}
[ "$(mic no)" = yes ] || bad "sway-volume --toggle-mic does not mute a live microphone"
grep -qF 'Microphone: muted' "$pa/notifications" || bad "muting the microphone shows: $(cat "$pa/notifications")"
grep -q 'synchronous:mic' "$pa/notifications" || bad "the microphone notification does not replace the one before"
[ "$(mic yes)" = no ] || bad "sway-volume --toggle-mic does not unmute a muted microphone"
grep -qF 'Microphone: on' "$pa/notifications" || bad "unmuting the microphone shows: $(cat "$pa/notifications")"
: >"$pa/mic-broken"
printf 'no\n' >"$pa/mic"
: >"$pa/notifications"
PACTL=$stubs/pactl NOTIFY_SEND=$stubs/notify-send "$vol" --toggle-mic >/dev/null 2>&1
[ $? = 1 ] || bad "sway-volume --toggle-mic does not fail when pactl does"
[ ! -s "$pa/notifications" ] || bad "sway-volume --toggle-mic shows a state it could not read: $(cat "$pa/notifications")"
rm -f "$pa/mic-broken"
for args in "--toggle-mic --increase 5" "--increase 5 --toggle-mic" "--toggle-mic --decrease 5" "--set-volume 30 --toggle-mic" "--toggle-mic --limit 50"; do
  printf 'no\n' >"$pa/mic"
  printf '40\n' >"$pa/volume"
  : >"$pa/notifications"
  # shellcheck disable=SC2086
  PACTL=$stubs/pactl NOTIFY_SEND=$stubs/notify-send "$vol" $args >/dev/null 2>&1
  [ $? = 2 ] || bad "sway-volume $args is not refused with status 2"
  [ "$(cat "$pa/mic")" = no ] && [ "$(cat "$pa/volume")" = 40 ] && [ ! -s "$pa/notifications" ] || bad "sway-volume $args changed something though it was refused"
done
ok "sway-volume --toggle-mic"

# ── sway-brightness ──────────────────────────────────────────────────────────
# nixpkgs' brightnessctl is 0.5.1: no --percentage. The script reads get and max
# and does its own arithmetic, so the stand-in answers only what 0.5.1 answers.
bright=$(script sway-brightness)
bl=$work/bl
mkdir -p "$bl"
cat >"$stubs/brightnessctl" <<STUB
#!/bin/sh
[ -f "$bl/broken" ] && exit 1
printf '%s\n' "\$*" >>"$bl/calls"
case "\$*" in
  get) [ -f "$bl/slow" ] && sleep 0.1; cat "$bl/raw" ;;
  max) cat "$bl/max" ;;
  "-q set "[0-9]*) echo "\$3" >"$bl/raw" ;;
  *) echo "brightnessctl: unsupported in 0.5.1: \$*" >&2; exit 2 ;;
esac
STUB
chmod +x "$stubs/brightnessctl"
pct_of() { echo $(( ($1 * 200 + $2) / (2 * $2) )); } # round(raw * 100 / max)
bpress() { # bpress MAX RAW up|down: runs the key, leaves the raw value in $bl/raw
  printf '%s\n' "$1" >"$bl/max"
  printf '%s\n' "$2" >"$bl/raw"
  : >"$bl/calls"
  : >"$bl/notifications"
  BRIGHTNESSCTL=$stubs/brightnessctl NOTIFY_SEND=$bl/notify "$bright" "$3" >/dev/null 2>&1
}
cat >"$bl/notify" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >>"$bl/notifications"
STUB
chmod +x "$bl/notify"
# walk MAX START DIRECTION: the percentages, one per press, until it stops moving.
walk() {
  local max=$1 raw=$2 dir=$3 seq="" prev
  printf '%s\n' "$max" >"$bl/max"
  printf '%s\n' "$raw" >"$bl/raw"
  for _ in $(seq 1 60); do
    prev=$(cat "$bl/raw")
    BRIGHTNESSCTL=$stubs/brightnessctl NOTIFY_SEND=$bl/notify "$bright" "$dir" >/dev/null 2>&1
    [ "$(cat "$bl/raw")" = "$prev" ] && break
    seq="$seq $(pct_of "$(cat "$bl/raw")" "$max")"
  done
  echo "${seq# }"
}
up_expect="1 2 3 4 5 10 15 20 25 30 35 40 45 50 55 60 65 70 75 80 85 90 95 100"
down_expect="95 90 85 80 75 70 65 60 55 50 45 40 35 30 25 20 15 10 5 4 3 2 1 0"
for max in 100 255 400 19200; do
  [ "$(walk "$max" 0 up)" = "$up_expect" ] || bad "sway-brightness up from 0 (max $max): $(walk "$max" 0 up)"
  [ "$(walk "$max" "$max" down)" = "$down_expect" ] || bad "sway-brightness down from 100% (max $max): $(walk "$max" "$max" down)"
done
# Between the steps: a value off the grid snaps to it and never skips below 5.
bpress 255 18 down   # 7 %
[ "$(pct_of "$(cat "$bl/raw")" 255)" = 5 ] || bad "sway-brightness down from 7% reads $(pct_of "$(cat "$bl/raw")" 255)%, not 5%"
bpress 255 18 up
[ "$(pct_of "$(cat "$bl/raw")" 255)" = 10 ] || bad "sway-brightness up from 7% reads $(pct_of "$(cat "$bl/raw")" 255)%, not 10%"
bpress 255 31 down   # 12 %
[ "$(pct_of "$(cat "$bl/raw")" 255)" = 10 ] || bad "sway-brightness down from 12% reads $(pct_of "$(cat "$bl/raw")" 255)%, not 10%"
bpress 255 255 up
[ "$(cat "$bl/raw")" = 255 ] || bad "sway-brightness goes above 100%: $(cat "$bl/raw")"
bpress 255 0 down
[ "$(cat "$bl/raw")" = 0 ] || bad "sway-brightness goes below 0: $(cat "$bl/raw")"
# The value shown is the value that was set (read back, not assumed).
bpress 255 0 up
grep -qF 'Brightness: 1%' "$bl/notifications" || bad "up from 0 shows: $(cat "$bl/notifications")"
grep -q 'int:value:1 ' "$bl/notifications" || bad "up from 0 does not carry the value: $(cat "$bl/notifications")"
grep -q 'synchronous:brightness' "$bl/notifications" || bad "the brightness notification does not replace the one before"
bpress 255 255 down
grep -qF 'Brightness: 95%' "$bl/notifications" || bad "down from 100 shows: $(cat "$bl/notifications")"
grep -q 'int:value:95 ' "$bl/notifications" || bad "down from 100 does not carry the value: $(cat "$bl/notifications")"
# Coarse hardware: every press still moves, never past the ends, and the key
# works on a backlight with a handful of levels.
for max in 7 20 50; do
  seq=$(walk "$max" 0 up)
  [ -n "$seq" ] && [ "$(cat "$bl/raw")" = "$max" ] || bad "sway-brightness up (max $max) does not reach the top: $seq, raw $(cat "$bl/raw")"
  seq=$(walk "$max" "$max" down)
  [ -n "$seq" ] && [ "$(cat "$bl/raw")" = 0 ] || bad "sway-brightness down (max $max) does not reach 0: $seq, raw $(cat "$bl/raw")"
done
bpress 1 0 up
[ "$(cat "$bl/raw")" = 1 ] || bad "sway-brightness cannot light a backlight with one level"
# It uses nothing but get, max and an absolute set.
bpress 255 100 up
if grep -Eq -- '--percentage|-P|-m|%' "$bl/calls"; then bad "sway-brightness calls brightnessctl with an option 0.5.1 lacks: $(cat "$bl/calls")"; fi
# A dead or odd backlight tool: nothing set, nothing shown, status 1.
for broken in dead zero garbage; do
  rm -f "$bl/broken"
  printf '255\n' >"$bl/max"; printf '100\n' >"$bl/raw"; : >"$bl/calls"; : >"$bl/notifications"
  case $broken in
    dead) : >"$bl/broken" ;;
    zero) printf '0\n' >"$bl/max" ;;
    garbage) printf 'n/a\n' >"$bl/raw" ;;
  esac
  BRIGHTNESSCTL=$stubs/brightnessctl NOTIFY_SEND=$bl/notify "$bright" up >/dev/null 2>&1
  [ $? = 1 ] || bad "sway-brightness ($broken) does not exit 1"
  [ ! -s "$bl/notifications" ] || bad "sway-brightness ($broken) shows something: $(cat "$bl/notifications")"
  ! grep -q 'set' "$bl/calls" 2>/dev/null || bad "sway-brightness ($broken) sets a value"
done
rm -f "$bl/broken"
BRIGHTNESSCTL=/nonexistent NOTIFY_SEND=$bl/notify "$bright" up >/dev/null 2>&1
[ $? = 1 ] || bad "sway-brightness without brightnessctl does not exit 1"
for args in "" "sideways" "up down" "5%+"; do
  # shellcheck disable=SC2086
  BRIGHTNESSCTL=$stubs/brightnessctl NOTIFY_SEND=$bl/notify "$bright" $args >/dev/null 2>&1
  [ $? = 2 ] || bad "sway-brightness '$args' is not refused with status 2"
done
# A held key starts runs on top of each other: each must see the result of the
# one before, so no step is lost. The stand-in reads slowly to make them overlap.
printf '255\n' >"$bl/max"; printf '0\n' >"$bl/raw"
: >"$bl/slow"
runs=()
for _ in 1 2 3 4 5 6; do
  BRIGHTNESSCTL=$stubs/brightnessctl NOTIFY_SEND=$bl/notify "$bright" up >/dev/null 2>&1 &
  runs+=($!)
done
wait "${runs[@]}"
rm -f "$bl/slow"
[ "$(pct_of "$(cat "$bl/raw")" 255)" = 10 ] || bad "six overlapping sway-brightness runs reach $(pct_of "$(cat "$bl/raw")" 255)%, not 10% (1 2 3 4 5 10): a step was lost"
# Without a notification daemon the brightness still changes.
printf '255\n' >"$bl/max"; printf '100\n' >"$bl/raw"
BRIGHTNESSCTL=$stubs/brightnessctl NOTIFY_SEND=/nonexistent "$bright" up >/dev/null 2>&1
[ "$(pct_of "$(cat "$bl/raw")" 255)" = 40 ] || bad "sway-brightness does not change the brightness when the notification fails"
ok "sway-brightness"

# ── sway-mirror ──────────────────────────────────────────────────────────────
mirror=$(script sway-mirror)
mi=$work/mi
mkdir -p "$mi"
cat >"$mi/swaymsg" <<STUB
#!/bin/sh
case "\$*" in
  "-t get_outputs") cat "$mi/outputs.json" ;;
  *) printf '%s\n' "\$*" >>"$mi/swaymsg.log" ;;
esac
STUB
cat >"$mi/pgrep" <<STUB
#!/bin/sh
[ -f "$mi/running" ]
STUB
cat >"$mi/pkill" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >>"$mi/pkill.log"
rm -f "$mi/running"
STUB
cat >"$mi/notify" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >>"$mi/notifications"
STUB
chmod +x "$mi"/swaymsg "$mi"/pgrep "$mi"/pkill "$mi"/notify
mirror_run() { # mirror_run OUTPUTS-JSON [running]: runs the key on that machine
  printf '%s\n' "$1" >"$mi/outputs.json"
  rm -f "$mi/running"
  [ "${2:-}" = running ] && : >"$mi/running"
  : >"$mi/swaymsg.log"; : >"$mi/pkill.log"; : >"$mi/notifications"
  SWAYMSG=$mi/swaymsg PGREP=$mi/pgrep PKILL=$mi/pkill NOTIFY_SEND=$mi/notify "$mirror" >/dev/null 2>&1
  mrc=$?
}
one='[{"name":"eDP-1","active":true},{"name":"DP-3","active":true}]'
mirror_run "$one"
grep -qxF -- '-q exec wl-mirror --fullscreen-output DP-3 eDP-1' "$mi/swaymsg.log" || bad "sway-mirror does not start wl-mirror from the panel on the external output: $(cat "$mi/swaymsg.log")"
grep -qF 'DP-3' "$mi/notifications" || bad "sway-mirror does not say where the screen is shown: $(cat "$mi/notifications")"
mirror_run "$one" running
[ -s "$mi/pkill.log" ] && [ ! -s "$mi/swaymsg.log" ] || bad "sway-mirror does not end a running mirror, or starts another"
grep -qF 'off' "$mi/notifications" || bad "sway-mirror does not say it is off: $(cat "$mi/notifications")"
mirror_run '[{"name":"eDP-1","active":true}]'
[ "$mrc" = 0 ] && [ ! -s "$mi/swaymsg.log" ] || bad "sway-mirror acts without an external display"
grep -qiF 'no external display' "$mi/notifications" || bad "sway-mirror says nothing without an external display: $(cat "$mi/notifications")"
mirror_run '[{"name":"eDP-1","active":true},{"name":"DP-3","active":false}]'
[ ! -s "$mi/swaymsg.log" ] || bad "sway-mirror mirrors onto an inactive output"
mirror_run '[{"name":"DP-3","active":true}]'
[ ! -s "$mi/swaymsg.log" ] || bad "sway-mirror mirrors with no laptop panel"
grep -qiF 'no laptop panel' "$mi/notifications" || bad "sway-mirror blames the wrong thing when the lid is closed (no panel, an external display): $(cat "$mi/notifications")"
! grep -qiF 'no external display' "$mi/notifications" || bad "sway-mirror says there is no external display though there is one: $(cat "$mi/notifications")"
mirror_run '[{"name":"eDP-1","active":true},{"name":"DP-3; exec touch '"$mi"'/pwned","active":true}]'
[ ! -s "$mi/swaymsg.log" ] && [ ! -e "$mi/pwned" ] || bad "sway-mirror puts an output name with a command in it into a Sway command: $(cat "$mi/swaymsg.log")"
mirror_run 'not json'
[ "$mrc" = 1 ] && [ ! -s "$mi/swaymsg.log" ] || bad "sway-mirror does not fail on an answer that is no JSON"
# A running mirror ends even when the display is gone.
mirror_run '[{"name":"eDP-1","active":true}]' running
[ -s "$mi/pkill.log" ] || bad "sway-mirror leaves a mirror running after the display was unplugged"
ok "sway-mirror"

# ── sway-keybindings ─────────────────────────────────────────────────────────
# Every flag in front of a key is left out of the list, or the flag stands there
# as the key, and all keys that have it overwrite each other. A key bound for
# its press and its release (dictation) shows the press.
keys=$(script sway-keybindings)
kb=$work/kb
mkdir -p "$kb/config/sway"
cat >"$kb/fuzzel" <<STUB
#!/bin/sh
cat >"$kb/shown"
STUB
chmod +x "$kb/fuzzel"
cat >"$kb/config/sway/config" <<'CONF'
bindsym $mod+l exec plain
bindsym --no-repeat $mod+p exec mirror
bindsym --no-repeat --locked $mod+d exec dictate
bindsym --release --no-repeat $mod+r exec released
bindsym --no-repeat $mod+t exec talk
bindsym --release $mod+t exec talk-end
bindsym --release $mod+u exec up-end
bindsym $mod+u exec up
CONF
FUZZEL=$kb/fuzzel XDG_CONFIG_HOME=$kb/config "$keys" >/dev/null 2>&1
for line in 'Super+l plain' 'Super+p mirror' 'Super+d dictate' 'Super+r released' 'Super+t talk' 'Super+u up'; do
  tr -s ' ' <"$kb/shown" | grep -qxF "${line%% *} → ${line#* }" || bad "sway-keybindings does not show $line: $(cat "$kb/shown" 2>/dev/null)"
done
! grep -q -- '--' "$kb/shown" || bad "sway-keybindings shows a flag as a key: $(cat "$kb/shown")"
ok "sway-keybindings"

# ── sway-airplane ────────────────────────────────────────────────────────────
# The kernel (RFKILL_INPUT=y on NixOS) already toggles on the F8 key, so `key`
# does not toggle: it waits for the kernel's change, makes every radio agree
# with the Wi-Fi one, and reports what it reads. `toggle` is the explicit one.
air=$(script sway-airplane)
ar=$work/ar
mkdir -p "$ar"
# A stand-in rfkill with two radios: ar/soft-wlan and ar/soft-bt hold their soft
# state (blocked or unblocked), ar/hard the hardware state of the Wi-Fi one.
# With ar/flip-at N the Nth read of the state finds both blocked, as when the
# kernel is slow. With ar/refuse a block or unblock changes nothing.
cat >"$ar/rfkill" <<STUB
#!/bin/sh
[ -f "$ar/dead" ] && { echo "rfkill: cannot open /dev/rfkill" >&2; exit 1; }
printf '%s\n' "\$*" >>"$ar/calls"
case "\$*" in
  "-J")
    n=\$(( \$(cat "$ar/jcount" 2>/dev/null || echo 0) + 1 ))
    echo "\$n" >"$ar/jcount"
    if [ -f "$ar/flip-at" ] && [ "\$n" = "\$(cat "$ar/flip-at")" ]; then
      echo blocked >"$ar/soft-wlan"; echo blocked >"$ar/soft-bt"
    fi
    cat <<JSON
{"rfkilldevices": [
  {"id": 0, "type": "wlan", "device": "phy0", "soft": "\$(cat "$ar/soft-wlan")", "hard": "\$(cat "$ar/hard")"},
  {"id": 1, "type": "bluetooth", "device": "hci0", "soft": "\$(cat "$ar/soft-bt")", "hard": "unblocked"}
]}
JSON
  ;;
  "block all") [ -f "$ar/refuse" ] || { echo blocked >"$ar/soft-wlan"; echo blocked >"$ar/soft-bt"; } ;;
  "unblock all") [ -f "$ar/refuse" ] || { echo unblocked >"$ar/soft-wlan"; echo unblocked >"$ar/soft-bt"; } ;;
  *) exit 2 ;;
esac
STUB
cat >"$ar/notify" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >>"$ar/notifications"
STUB
chmod +x "$ar/rfkill" "$ar/notify"
ar_radios() { # ar_radios WLAN BT [HARD]: the stand-in's state
  printf '%s\n' "$1" >"$ar/soft-wlan"
  printf '%s\n' "$2" >"$ar/soft-bt"
  printf '%s\n' "${3:-unblocked}" >"$ar/hard"
}
ar_run() { # ar_run WAIT_MS ARGS...: one run; leaves the status in $airc
  local wait=$1
  shift
  : >"$ar/calls"; : >"$ar/notifications"; rm -f "$ar/jcount"
  WAIT_MS=$wait RFKILL=$ar/rfkill NOTIFY_SEND=$ar/notify "$air" "$@" >/dev/null 2>&1
  airc=$?
}
ar_changed() { grep -Eq '^(un)?block' "$ar/calls"; }
ar_prime() { # ar_prime WLAN BT: a first press, which records the state as the baseline
  rm -f "$ar/dead" "$ar/refuse" "$ar/flip-at" "$XDG_RUNTIME_DIR/sway-airplane.state"
  ar_radios "$1" "$2"
  ar_run 0 key
}
ar_press() { # ar_press WLAN BT [HARD]: the kernel has changed the radios, then the key's script runs
  ar_radios "$1" "$2" "${3:-unblocked}"
  ar_run 300 key
}

# The kernel blocked everything before the script ran: report it, change nothing.
ar_prime unblocked unblocked
ar_press blocked blocked
[ "$airc" = 0 ] || bad "sway-airplane key exits $airc after the kernel blocked all radios"
! ar_changed || bad "sway-airplane key toggles again after the kernel did: $(cat "$ar/calls")"
grep -qF 'Airplane mode: on' "$ar/notifications" || bad "after the kernel blocked all radios the notification is: $(cat "$ar/notifications")"
grep -q 'synchronous:airplane' "$ar/notifications" || bad "the airplane notification does not replace the one before"
# ...and the other way.
ar_press unblocked unblocked
! ar_changed || bad "sway-airplane key toggles again after the kernel unblocked all: $(cat "$ar/calls")"
grep -qF 'Airplane mode: off' "$ar/notifications" || bad "after the kernel unblocked all radios the notification is: $(cat "$ar/notifications")"
# Only Wi-Fi moved (a KEY_WLAN): Bluetooth follows.
ar_prime unblocked unblocked
ar_press blocked unblocked
[ "$airc" = 0 ] || bad "sway-airplane key exits $airc after a Wi-Fi-only block"
[ "$(cat "$ar/soft-bt")" = blocked ] || bad "a Wi-Fi-only block leaves Bluetooth on"
grep -qF 'Airplane mode: on' "$ar/notifications" || bad "after a Wi-Fi-only block the notification is: $(cat "$ar/notifications")"
ar_prime blocked blocked
ar_press unblocked blocked
[ "$(cat "$ar/soft-bt")" = unblocked ] || bad "a Wi-Fi-only unblock leaves Bluetooth off"
grep -qF 'Airplane mode: off' "$ar/notifications" || bad "after a Wi-Fi-only unblock the notification is: $(cat "$ar/notifications")"
# The kernel is slow: the change shows up while the script waits.
ar_prime unblocked unblocked
ar_radios unblocked unblocked
echo 3 >"$ar/flip-at"
ar_run 3000 key
rm -f "$ar/flip-at"
[ "$airc" = 0 ] || bad "sway-airplane key (late kernel change) exits $airc"
! ar_changed || bad "sway-airplane key toggles after a late kernel change: $(cat "$ar/calls")"
grep -qF 'Airplane mode: on' "$ar/notifications" || bad "after a late kernel change the notification is: $(cat "$ar/notifications")"
# Nothing changed within the time: report the state, do not toggle, say so.
ar_prime unblocked unblocked
ar_press unblocked unblocked
[ "$airc" = 0 ] || bad "sway-airplane key exits $airc when nothing changed"
! ar_changed || bad "sway-airplane key toggles when the kernel did nothing: $(cat "$ar/calls")"
grep -qF 'Airplane mode: off' "$ar/notifications" || bad "with nothing changed the notification does not give the state: $(cat "$ar/notifications")"
grep -qiF 'unchanged' "$ar/notifications" || bad "with nothing changed the notification does not say so: $(cat "$ar/notifications")"
[ "$(cat "$ar/soft-wlan")" = unblocked ] || bad "sway-airplane key changed the radios when nothing changed"
# No baseline (the first press since login): the state read is the result.
rm -f "$XDG_RUNTIME_DIR/sway-airplane.state"
ar_press blocked blocked
! ar_changed || bad "sway-airplane key toggles on the first press: $(cat "$ar/calls")"
grep -qF 'Airplane mode: on' "$ar/notifications" || bad "the first press shows: $(cat "$ar/notifications")"
[ -s "$XDG_RUNTIME_DIR/sway-airplane.state" ] || bad "sway-airplane key leaves no baseline for the next press"
# rfkill refuses to bring Bluetooth along: say what is, exit 1.
ar_prime unblocked unblocked
: >"$ar/refuse"
ar_press blocked unblocked
[ "$airc" = 1 ] || bad "sway-airplane key exits $airc when rfkill refuses"
! grep -qF 'Airplane mode: on' "$ar/notifications" || bad "sway-airplane key claims airplane mode though Bluetooth is still on: $(cat "$ar/notifications")"
grep -qF 'Airplane mode' "$ar/notifications" || bad "sway-airplane key is silent when rfkill refuses"
rm -f "$ar/refuse"
# A Wi-Fi radio the hardware switch holds, with everything soft-blocked: on,
# and nothing to change.
ar_prime unblocked unblocked
ar_press blocked blocked blocked
! ar_changed || bad "sway-airplane key changes radios that already agree: $(cat "$ar/calls")"
grep -qF 'Airplane mode: on' "$ar/notifications" || bad "everything blocked, Wi-Fi by the hardware switch too: $(cat "$ar/notifications")"

# toggle: the explicit one. It flips, whatever the kernel did.
rm -f "$ar/dead" "$ar/refuse" "$ar/flip-at"
ar_radios unblocked unblocked
ar_run 0 toggle
[ "$(cat "$ar/soft-wlan")" = blocked ] && [ "$(cat "$ar/soft-bt")" = blocked ] || bad "sway-airplane toggle does not switch the radios off"
grep -qF 'Airplane mode: on' "$ar/notifications" || bad "toggling airplane mode on shows: $(cat "$ar/notifications")"
ar_radios blocked blocked
ar_run 0 toggle
[ "$(cat "$ar/soft-wlan")" = unblocked ] || bad "sway-airplane toggle does not switch the radios back on"
grep -qF 'Airplane mode: off' "$ar/notifications" || bad "toggling airplane mode off shows: $(cat "$ar/notifications")"
ar_radios blocked blocked blocked
ar_run 0 toggle
grep -qF 'Airplane mode: off' "$ar/notifications" || bad "toggle with the Wi-Fi hard-blocked reads the wrong state: $(cat "$ar/notifications")"
ar_radios unblocked unblocked
: >"$ar/refuse"
ar_run 0 toggle
[ "$airc" = 1 ] || bad "sway-airplane toggle exits $airc when rfkill did not change"
! grep -qF 'Airplane mode: on' "$ar/notifications" || bad "sway-airplane toggle claims airplane mode though rfkill did not change: $(cat "$ar/notifications")"
grep -qF 'Airplane mode' "$ar/notifications" || bad "sway-airplane toggle is silent when rfkill refuses"
rm -f "$ar/refuse"

# No access to /dev/rfkill: a notification, status 1, both ways.
for mode in key toggle; do
  : >"$ar/dead"
  ar_run 0 "$mode"
  [ "$airc" = 1 ] && [ -s "$ar/notifications" ] || bad "sway-airplane $mode is silent or exits $airc when rfkill cannot be used"
  rm -f "$ar/dead"
done
# A machine without radios.
cat >"$ar/rfkill-none" <<STUB
#!/bin/sh
case "\$*" in -J) echo '{"rfkilldevices": []}' ;; *) printf '%s\n' "\$*" >>"$ar/calls-none" ;; esac
STUB
chmod +x "$ar/rfkill-none"
for mode in key toggle; do
  : >"$ar/notifications"; rm -f "$ar/calls-none"
  RFKILL=$ar/rfkill-none NOTIFY_SEND=$ar/notify "$air" "$mode" >/dev/null 2>&1
  airc=$?
  [ "$airc" = 1 ] && [ ! -e "$ar/calls-none" ] || bad "sway-airplane $mode exits $airc or acts on a machine without radios"
  grep -qiF 'no radio' "$ar/notifications" || bad "sway-airplane $mode does not say a machine has no radios: $(cat "$ar/notifications")"
done
for args in "" frobnicate "key extra" "toggle now" "-J"; do
  # shellcheck disable=SC2086
  RFKILL=$ar/rfkill NOTIFY_SEND=$ar/notify "$air" $args >/dev/null 2>&1
  [ $? = 2 ] || bad "sway-airplane '$args' is not refused with status 2"
done
WAIT_MS='1;x' RFKILL=$ar/rfkill NOTIFY_SEND=$ar/notify "$air" key >/dev/null 2>&1
[ $? = 2 ] || bad "sway-airplane takes a WAIT_MS that is no number"
rm -f "$XDG_RUNTIME_DIR/sway-airplane.state"
ok "sway-airplane"

# ── sway-wait-sni ────────────────────────────────────────────────────────────
sni=$(script sway-wait-sni)
printf '#!/bin/sh\nexit 0\n' >"$stubs/busctl"
chmod +x "$stubs/busctl"
BUSCTL=$stubs/busctl "$sni" 2 || bad "sway-wait-sni does not return when the watcher is there"
printf '#!/bin/sh\nexit 1\n' >"$stubs/busctl"
start=$(date +%s)
if BUSCTL=$stubs/busctl "$sni" 1 2>/dev/null; then bad "sway-wait-sni returns 0 without a watcher"; fi
[ $(( $(date +%s) - start )) -le 4 ] || bad "sway-wait-sni waited far longer than its timeout"
for arg in abc -1 "1;2"; do
  BUSCTL=$stubs/busctl "$sni" "$arg" >/dev/null 2>&1
  [ $? = 2 ] || bad "sway-wait-sni $arg is not refused with status 2"
done
rm -f "$stubs/busctl"
ok "sway-wait-sni"

# ── output-wake: after a resume the kanshi profile is matched again ─────────
# 2026-11-29: a suspend that began as the external display came back left kanshi
# on its catch-all profile, and both screens sat on top of each other until
# `kanshictl switch` ran by hand. kanshi does not look again by itself, so the
# wake does: `kanshictl reload` after the outputs are on. A failing kanshictl
# never turns a good wake into a failed one.
ow=$(script output-wake)
owfakes=$work/output-wake-fakes
owlog=$work/output-wake.log
mkdir -p "$owfakes"
cat >"$owfakes/swaymsg" <<'FAKE'
#!/bin/sh
case "$*" in
  *get_outputs*) echo "$FAKE_OUTPUTS" ;;
  *) echo "swaymsg $*" >>"$FAKE_LOG" ;;
esac
FAKE
# shellcheck disable=SC2016 # the fakes expand these when they run, not here
printf '#!/bin/sh\necho "kanshictl $*" >>"$FAKE_LOG"\nexit "${FAKE_KANSHICTL_RC:-0}"\n' >"$owfakes/kanshictl"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho "logger $*" >>"$FAKE_LOG"\n' >"$owfakes/logger"
chmod +x "$owfakes/swaymsg" "$owfakes/kanshictl" "$owfakes/logger"
# The wrapper puts the real Sway first on PATH, where no fake could win, so the
# test runs the script without that one line; every command it calls is a fake
# or comes from the build's own tools.
mkdir -p "$work/output-wake-bare"
sed '/^export PATH=/d' "$ow" >"$work/output-wake-bare/output-wake"
chmod +x "$work/output-wake-bare/output-wake"
ow=$work/output-wake-bare/output-wake
grep -q '^export PATH=' "$ow" && bad "the output-wake copy of the test still sets PATH"
ow_on='[{"name":"DP-2","power":true},{"name":"eDP-1","power":true}]'
ow_off='[{"name":"DP-2","power":false},{"name":"eDP-1","power":true}]'
ow_run() { # ow_run OUTPUTS KANSHICTL_RC: sets ow_rc, fills $owlog
  : >"$owlog"
  FAKE_LOG=$owlog FAKE_OUTPUTS=$1 FAKE_KANSHICTL_RC=$2 PATH=$owfakes:$PATH "$ow" </dev/null >/dev/null 2>&1
  ow_rc=$?
}
ow_run "$ow_on" 0
[ $ow_rc = 0 ] || bad "output-wake with every output on exits $ow_rc"
[ "$(grep -c '^kanshictl reload$' "$owlog")" = 1 ] || bad "output-wake with every output on did not run kanshictl reload once: $(cat "$owlog")"
ow_run "$ow_off" 0
[ $ow_rc = 0 ] || bad "output-wake with an output off exits $ow_rc"
[ "$(grep -v '^logger' "$owlog" | tr '\n' '|')" = 'swaymsg output * power on|kanshictl reload|' ] || bad "output-wake with an output off did not power on and then reload kanshi: $(cat "$owlog")"
ow_run "$ow_on" 1
[ $ow_rc = 0 ] || bad "output-wake exits $ow_rc when kanshictl fails, though the outputs are on"
grep -q '^logger.*kanshictl' "$owlog" || bad "output-wake says nothing about a kanshictl that failed: $(cat "$owlog")"
ok "output-wake reloads kanshi after the resume"

# ── sway-settings lid: a closed lid suspends unless this user said otherwise ─
# 2026-11-29: logind's "docked" rule ignored a closed lid while a monitor stood
# connected, and the user asked for suspend as the default with a switch in the
# settings menu. The switch is a user unit that holds a handle-lid-switch
# inhibitor: it dies with the login, so a reboot or a logout suspends again.
ss=$(script sway-settings)
ssfakes=$work/settings-fakes
sslog=$work/settings.log
mkdir -p "$ssfakes" "$work/settings-bare"
# shellcheck disable=SC2016 # the fakes expand these when they run, not here
printf '#!/bin/sh\necho "systemctl $*" >>"$FAKE_LOG"\ncase "$*" in *is-active*) exit "${FAKE_ACTIVE_RC:-3}" ;; esac\nexit "${FAKE_SYSTEMCTL_RC:-0}"\n' >"$ssfakes/systemctl"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho "systemd-run $*" >>"$FAKE_LOG"\nexit "${FAKE_RUN_RC:-0}"\n' >"$ssfakes/systemd-run"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho "notify-send $*" >>"$FAKE_LOG"\n' >"$ssfakes/notify-send"
chmod +x "$ssfakes/systemctl" "$ssfakes/systemd-run" "$ssfakes/notify-send"
sed '/^export PATH=/d' "$ss" >"$work/settings-bare/sway-settings"
chmod +x "$work/settings-bare/sway-settings"
ss=$work/settings-bare/sway-settings
ss_run() { # ss_run ACTIVE_RC ARGS...: sets ss_rc and ss_out, fills $sslog
  local active=$1
  shift
  : >"$sslog"
  ss_out=$(FAKE_LOG=$sslog FAKE_ACTIVE_RC=$active PATH=$ssfakes:$PATH "$ss" "$@" </dev/null 2>&1)
  ss_rc=$?
}
ss_run 3 lid status
[ "$ss_out" = suspend ] && [ $ss_rc = 0 ] || bad "sway-settings lid status with no inhibitor unit says [$ss_out] ($ss_rc), not suspend"
ss_run 0 lid status
[ "$ss_out" = stay-on ] && [ $ss_rc = 0 ] || bad "sway-settings lid status with the inhibitor unit active says [$ss_out] ($ss_rc), not stay-on"
ss_run 3 lid stay-on
[ $ss_rc = 0 ] || bad "sway-settings lid stay-on exits $ss_rc"
grep -q '^systemd-run --user .*--unit=ravnix-lid-stay-on .*systemd-inhibit --what=handle-lid-switch ' "$sslog" || bad "sway-settings lid stay-on did not start a user unit that holds a handle-lid-switch inhibitor: $(cat "$sslog")"
ss_run 0 lid stay-on
[ $ss_rc = 0 ] || bad "sway-settings lid stay-on exits $ss_rc when it is already on"
! grep -q '^systemd-run' "$sslog" || bad "sway-settings lid stay-on started a second unit while one is active: $(cat "$sslog")"
ss_run 0 lid suspend
grep -q '^systemctl --user stop ravnix-lid-stay-on.service$' "$sslog" || bad "sway-settings lid suspend did not stop the inhibitor unit: $(cat "$sslog")"
ss_run 3 lid suspend
[ $ss_rc = 0 ] || bad "sway-settings lid suspend exits $ss_rc when nothing is on"
FAKE_RUN_RC=1 ss_run 3 lid stay-on
[ $ss_rc != 0 ] || bad "sway-settings lid stay-on exits 0 though systemd-run failed, and the lid would still suspend"
ss_run 3 lid frobnicate
[ $ss_rc = 2 ] || bad "sway-settings lid with an unknown word exits $ss_rc, not 2"
ok "sway-settings lid"

# ── sway-tablet button: the drawing tablet's eight buttons ───────────────────
# They send a key only while an Excalidraw drawing of Obsidian has the focus: the
# tools are single letters, which would be typed into a note or a terminal.
stfakes=$work/tablet-fakes
stlog=$work/tablet.log
mkdir -p "$stfakes" "$work/tablet-bare"
# shellcheck disable=SC2016 # the fakes expand these when they run, not here
printf '#!/bin/sh\ncase "$*" in\n*get_tree*) cat "$FAKE_TREE" ;;\n*get_outputs*) cat "$FAKE_OUTPUTS" ;;\n*get_inputs*) cat "$FAKE_INPUTS" ;;\n*) echo "swaymsg $*" >>"$FAKE_LOG" ;;\nesac\n' >"$stfakes/swaymsg"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho "wtype $*" >>"$FAKE_LOG"\n' >"$stfakes/wtype"
chmod +x "$stfakes/swaymsg" "$stfakes/wtype"
st=$work/tablet-bare/sway-tablet
real=$(script sway-tablet)
if [ -n "$real" ]; then sed '/^export PATH=/d' "$real" >"$st"; else printf '#!/bin/sh\nexit 127\n' >"$st"; fi
chmod +x "$st"
focus() { # focus APP_ID TITLE: the tree with that window focused beside another
  jq -n --arg a "$1" --arg t "$2" '{focused: false, nodes: [
    {focused: false, app_id: "md.obsidian.Obsidian", name: "Other.excalidraw - Vault - Obsidian 1.15.1"},
    {focused: true, app_id: $a, name: $t}]}' >"$work/tree.json"
}
st_run() { # st_run ARGS...: sets st_rc and st_out, fills $stlog
  : >"$stlog"
  st_out=$(FAKE_LOG=$stlog FAKE_TREE=$work/tree.json FAKE_OUTPUTS=$work/outputs.json FAKE_INPUTS=$work/inputs.json \
    XDG_STATE_HOME=$work/state PATH=$stfakes:$PATH "$st" "$@" </dev/null 2>&1)
  st_rc=$?
}
sent() { # sent BUTTON WTYPE_ARGS
  st_run button "$1"
  [ $st_rc = 0 ] && [ "$(cat "$stlog")" = "wtype $2" ] || bad "sway-tablet button $1 exits $st_rc and sent [$(cat "$stlog")], not [wtype $2]"
}
silent() { # silent WHAT: the buttons 1 and 4 send nothing and exit 0
  local b
  for b in 1 4; do
    st_run button "$b"
    [ $st_rc = 0 ] && [ ! -s "$stlog" ] || bad "sway-tablet button $b on $1 exits $st_rc and sent [$(cat "$stlog")]"
  done
}
focus md.obsidian.Obsidian "Sketch.excalidraw - Vault - Obsidian 1.15.1"
sent 1 "-M ctrl -k z -m ctrl"
sent 2 "-M ctrl -M shift -k z -m shift -m ctrl"
# Escape closes an open text box first, which would take the letter as text.
sent 3 "-k Escape -s 30 -k p"
sent 4 "-k Escape -s 30 -k e"
sent 5 "-k Escape -s 30 -k v"
sent 6 "-k Escape -s 30 -k r"
sent 7 "-k Escape -s 30 -k a"
sent 8 "-k Escape -s 30 -k t"
for wrong in 0 9 x 11 ""; do
  st_run button "$wrong"
  [ $st_rc = 2 ] && [ ! -s "$stlog" ] || bad "sway-tablet button [$wrong] exits $st_rc, not 2, or sent a key"
done
st_run button
[ $st_rc = 2 ] || bad "sway-tablet button without a number exits $st_rc, not 2"
focus md.obsidian.Obsidian "Note - Vault - Obsidian 1.15.1"
silent "a plain note"
focus com.mitchellh.ghostty "Sketch.excalidraw - Vault - Obsidian 1.15.1"
silent "a terminal with a drawing's name in its title"
echo '{"focused": false, "nodes": []}' >"$work/tree.json"
silent "an empty tree"
: >"$work/tree.json"
silent "no answer from Sway"
ok "sway-tablet button"

# ── sway-tablet map, reapply, status: the pen on one monitor ─────────────────
pen=10429:2309:UGTABLET_10_inch_PenTablet_Pen
tablet_state=$work/state/ravnix/tablet-output
out() { # out NAME MODEL SERIAL WIDTH HEIGHT [ACTIVE]: one output, logical size
  jq -nc --arg n "$1" --arg m "$2" --arg s "$3" --argjson w "$4" --argjson h "$5" --argjson a "${6:-true}" \
    '{name: $n, make: "Example", model: $m, serial: $s, active: $a, rect: {x: 0, y: 0, width: $w, height: $h}}'
}
outs() { printf '%s\n' "$@" | jq -s . >"$work/outputs.json"; }
applied() { # applied WHAT OUTPUT FROM TO: the last run mapped the pen there
  [ $st_rc = 0 ] && [ "$(cat "$stlog")" = "$(printf 'swaymsg -q input %s map_to_output %s\nswaymsg -q input %s map_from_region %s %s' "$pen" "$2" "$pen" "$3" "$4")" ] ||
    bad "$1: sway-tablet exits $st_rc and ran [$(cat "$stlog")], not output $2 from $3 to $4"
}
panel=$(out eDP-1 Panel Unknown 2048 1280)
wide=$(out DP-2 Wide A1 3440 1440)
# Four decimals are not for looks: Sway reads the numbers with strtod, and
# "0x0.1651" would be one hexadecimal number.
whole=(0.0000x0.0000 1.0000x1.0000)
strip=(0.0000x0.1651 1.0000x0.8349)
outs "$wide" "$panel"
rm -rf "$work/state"
st_run reapply
applied "no choice yet, so the panel" eDP-1 "${whole[@]}"
st_run map DP-2
applied "the ultrawide, a strip of the tablet in its shape" DP-2 "${strip[@]}"
st_run reapply
applied "the stored choice" DP-2 "${strip[@]}"
outs "$panel"
st_run reapply
applied "the chosen monitor is gone, so the panel" eDP-1 "${whole[@]}"
outs "$panel" "$(out DP-7 Wide A1 3440 1440)"
st_run reapply
applied "the chosen monitor is back on another connector" DP-7 "${strip[@]}"
outs "$panel" "$(out DP-3 Wide B2 3440 1440)" "$(out DP-4 Wide A1 3440 1440)"
st_run reapply
applied "two monitors of one model, told apart by serial" DP-4 "${strip[@]}"
outs "$panel" "$(out DP-2 Wide A1 3440 1440 false)"
st_run reapply
applied "the chosen monitor is switched off" eDP-1 "${whole[@]}"
outs "$(out DP-2 Wide A1 1440 3440)" "$panel"
st_run map DP-2
applied "a rotated monitor" DP-2 0.3692x0.0000 0.6308x1.0000
before=$(cat "$tablet_state")
st_run map DP-99
[ $st_rc = 1 ] && [ ! -s "$stlog" ] && [ "$(cat "$tablet_state")" = "$before" ] || bad "sway-tablet map on an unknown output exits $st_rc, or changed the choice"
st_run map
[ $st_rc = 2 ] || bad "sway-tablet map without an output exits $st_rc, not 2"
outs "$wide" "$panel"
: >"$tablet_state"
st_run reapply
applied "an empty state file" eDP-1 "${whole[@]}"
# shellcheck disable=SC2016 # a command substitution that must stay text
printf 'x"\\\n$(id)\n' >"$tablet_state"
st_run reapply
applied "a garbled state file" eDP-1 "${whole[@]}"
rm -rf "$work/state"
outs "$(out HDMI-A-1 Wide A1 3440 1440)"
st_run reapply
applied "no panel, so the first monitor" HDMI-A-1 "${strip[@]}"
echo '[]' >"$work/outputs.json"
st_run reapply
[ $st_rc = 0 ] && [ ! -s "$stlog" ] || bad "sway-tablet reapply without outputs exits $st_rc and ran [$(cat "$stlog")]"
outs "$wide" "$panel"
jq -n --arg p "$pen" '[{identifier: $p}]' >"$work/inputs.json"
st_run status
[ $st_rc = 0 ] && [ "$st_out" = eDP-1 ] && [ ! -s "$stlog" ] || bad "sway-tablet status says [$st_out] ($st_rc), not eDP-1, or changed something"
echo '[{"identifier": "1:1:keyboard"}]' >"$work/inputs.json"
st_run status
[ $st_rc = 0 ] && [ -z "$st_out" ] || bad "sway-tablet status without the tablet says [$st_out] ($st_rc), not nothing"
ok "sway-tablet map, reapply and status"

# The row of the settings menu, driven by a fuzzel that keeps the rows it got
# and picks the tablet's row, then the monitor named in FAKE_MONITOR.
# shellcheck disable=SC2016
printf '#!/bin/sh\ncat >"$FAKE_ROWS.new"; cat "$FAKE_ROWS.new" >>"$FAKE_ROWS"\ngrep -m1 -e "Drawing tablet" -e " $FAKE_MONITOR " "$FAKE_ROWS.new"\n' >"$ssfakes/fuzzel"
# shellcheck disable=SC2016
printf '#!/bin/sh\nif [ "$1" = status ]; then echo "$FAKE_TABLET"; else echo "sway-tablet $*" >>"$FAKE_LOG"; fi\n' >"$ssfakes/sway-tablet"
for c in pactl dunstctl; do printf '#!/bin/sh\nexit 0\n' >"$ssfakes/$c"; done
cp "$stfakes/swaymsg" "$ssfakes/swaymsg"
chmod +x "$ssfakes"/*
rows=$work/rows
menu_run() { # menu_run TABLET_STATUS MONITOR: fills $rows and $sslog
  rm -f "$rows" "$rows.new"
  FAKE_ROWS=$rows FAKE_TABLET=$1 FAKE_MONITOR=$2 FAKE_OUTPUTS=$work/outputs.json FAKE_INPUTS=$work/inputs.json \
    FAKE_TREE=$work/tree.json ss_run 3 menu
}
menu_run eDP-1 DP-2
grep -q 'Drawing tablet: eDP-1$' "$rows" || bad "the settings menu has no tablet row that names the monitor: $(cat "$rows")"
grep -q '^sway-tablet map DP-2$' "$sslog" || bad "picking DP-2 did not map the tablet: $(cat "$sslog")"
if ! grep -q '^󰄬 eDP-1 ' "$rows" || ! grep -q '^   DP-2  Wide' "$rows"; then
  bad "the monitor list does not mark the current one: $(cat "$rows")"
fi
menu_run eDP-1 nothing-picked
! grep -q '^sway-tablet map' "$sslog" || bad "leaving the monitor list mapped the tablet: $(cat "$sslog")"
menu_run "" DP-2
! grep -q 'Drawing tablet' "$rows" || bad "the settings menu shows the tablet row without a tablet"
ok "sway-settings tablet row"

# ── sway-mouse in Obsidian: the gestures up and down ─────────────────────────
# nixpkgs' Obsidian has the app id of its Flatpak. The script looked for
# "obsidian", so both gestures did the global action (fullscreen, floating).
sm=$work/tablet-bare/sway-mouse
sed '/^export PATH=/d' "$(script sway-mouse)" >"$sm"
chmod +x "$sm"
gesture() { # gesture SLOT EXPECTED
  : >"$stlog"
  FAKE_LOG=$stlog FAKE_TREE=$work/tree.json PATH=$stfakes:$PATH "$sm" "$1" </dev/null >/dev/null 2>&1
  [ "$(cat "$stlog")" = "$2" ] || bad "sway-mouse $1 ran [$(cat "$stlog")], not [$2]"
}
focus md.obsidian.Obsidian "Note - Vault - Obsidian 1.15.1"
gesture up "wtype -M ctrl -k p -m ctrl"
gesture down "wtype -M ctrl -k o -m ctrl"
gesture left "swaymsg workspace next"
focus com.mitchellh.ghostty "ghostty"
gesture up "swaymsg fullscreen toggle"
ok "sway-mouse in Obsidian"

# The decoys, called waybar and swaylock like the real programs, were in reach of
# every kill and signal above and must have survived them all.
kill -0 "$decoy_waybar" 2>/dev/null || bad "a process called waybar was killed or signalled: the scripts do not stay with WAYBAR_MATCH"
kill -0 "$decoy_swaylock" 2>/dev/null || bad "a process called swaylock was killed or signalled: the scripts do not stay with SWAYLOCK_MATCH"
kill "$decoy_waybar" "$decoy_swaylock" 2>/dev/null
wait "$decoy_waybar" "$decoy_swaylock" 2>/dev/null
ok "the scripts touched only the processes the test started"

[ $fail = 0 ] || exit 1
echo "script tests passed" >"$result"
