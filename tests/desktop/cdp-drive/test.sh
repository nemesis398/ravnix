#!/usr/bin/env bash
# The cdp-drive test: a headless Helium with a debug port, a local page, and
# every command of the usage. Run by tests/desktop/cdp-drive.nix, which sets
# CDP_DRIVE, HELIUM, PAGES, SERVER_PY and PYTHON.
set -uo pipefail

work=$(mktemp -d)
export HOME=$work/home
mkdir -p "$HOME" "$work/dl" "$work/bin"
failures=0
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }
expect() { # expect NAME CONDITION-COMMAND...
    local name=$1; shift
    "$@" || fail "$name"
}
contains() { [[ $1 == *"$2"* ]]; }

PORT=19444
DEAD=19445
WEB=19446
export CDP_PORT=$PORT
base=http://127.0.0.1:$WEB

"$PYTHON" -I "$SERVER_PY" "$PAGES" "$WEB" &
web=$!
# Helium's own uBlock Origin would reload the tab and abort the first
# navigation; the profile marks it as switched off, as the wrapper of
# chrome-devtools-mcp-helium does.
mkdir -p "$work/profile/Default"
printf '{"extensions":{"settings":{"blockjmkbacgjkknlgpkjjiijinjdanf":{"disable_reasons":[1]}}}}\n' \
    >"$work/profile/Default/Preferences"
"$HELIUM" --headless --no-sandbox --disable-gpu --no-first-run \
    --remote-debugging-port=$PORT --user-data-dir="$work/profile" about:blank \
    >"$work/helium.log" 2>&1 &
browser=$!
trap 'kill "$web" "$browser" 2>/dev/null; wait 2>/dev/null; rm -rf "$work"' EXIT

for _ in $(seq 100); do
    curl -sf "http://127.0.0.1:$PORT/json/list" >/dev/null &&
        curl -sf "$base/page.html" >/dev/null && break
    sleep 0.2
done
curl -sf "http://127.0.0.1:$PORT/json/list" >/dev/null || { cat "$work/helium.log" >&2; fail "the browser did not come up"; exit 1; }

d() { timeout 30 "$CDP_DRIVE" "$@"; }

# The usage.
out=$("$CDP_DRIVE" 2>&1); rc=$?
expect "no argument exits 2" test "$rc" = 2
expect "no argument prints the usage" contains "$out" "usage: cdp-drive <command>"
out=$("$CDP_DRIVE" --help 2>&1); rc=$?
expect "--help exits 0" test "$rc" = 0

# goto, text, eval.
out=$(d goto "$base/page.html"); expect "goto answers" contains "$out" "at $base/page.html"
out=$(d eval 'location.pathname'); expect "goto went there: $out" test "$out" = /page.html
out=$(d text); expect "text has the heading: $out" contains "$out" "Probe heading"
out=$(d eval '6 * 7'); expect "eval of a number: $out" test "$out" = 42
out=$(d eval 'document.title'); expect "eval of a string: $out" test "$out" = "Probe page"
out=$(d eval '({a: [1, 2]})'); expect "eval of an object: $out" test "$out" = '{"a":[1,2]}'

# click, wait.
out=$(d click '#btn'); expect "click answers: $out" test "$out" = clicked
out=$(d click '#nothing'); expect "click on nothing: $out" test "$out" = "no element"
out=$(d wait 'document.getElementById("out").textContent === "clicked-btn"' 5000)
expect "wait sees the click: $out" test "$out" = true
out=$(d wait 'false' 600); expect "wait gives up: $out" contains "$out" "the wait is over"

# fill, with characters a quoting bug would eat.
out=$(d fill '#name' "Ada \"Q\" \$HOME 'x' \\ é"); expect "fill answers: $out" test "$out" = filled
out=$(d eval 'document.getElementById("name").value')
expect "fill put the text in: $out" test "$out" "=" "Ada \"Q\" \$HOME 'x' \\ é"
out=$(d fill '#nothing' x); expect "fill on nothing: $out" test "$out" = "no element"

# Commands that cannot work say so and fail.
out=$("$CDP_DRIVE" frobnicate 2>&1); rc=$?
expect "an unknown command exits nonzero (rc $rc)" test "$rc" -ne 0
expect "an unknown command is named: $out" contains "$out" frobnicate
out=$(d goto 2>&1); rc=$?
expect "goto without a url exits nonzero (rc $rc)" test "$rc" -ne 0
expect "goto without a url: no stack trace: $out" test "$out" = "${out//    at /}"

# The link, then back.
out=$(d click '#lnk'); expect "link click: $out" test "$out" = clicked
out=$(d wait 'location.pathname === "/other.html"' 5000); expect "the link was followed: $out" test "$out" = true
out=$(d text); expect "the other page: $out" contains "$out" other-page
d goto "$base/page.html" >/dev/null

# upload, with a picture at the first change.
printf 'upload-body\n' >"$work/up.txt"
# (a page that answers at once, as this one does, must be seen too)
out=$(d upload '#file' "$work/up.txt" "$work/up.png")
expect "upload answers: $out" contains "$out" "uploaded $work/up.txt"
expect "upload: the foot says: $out" contains "$out" "the foot says: got up.txt 12"
expect "upload: a picture at the change" test -s "$work/up.png"

# shot, cookies.
out=$(d shot "$work/shot.png"); expect "shot answers: $out" contains "$out" "wrote $work/shot.png"
expect "shot: a PNG with a size" test -s "$work/shot.png"
expect "shot: the PNG signature" test "$(head -c 4 "$work/shot.png" | tail -c 3)" = PNG
out=$(d cookies "$work/cookies.json"); expect "cookies answers: $out" contains "$out" "wrote $work/cookies.json"
expect "cookies has the page's cookie" grep -q '"probe"' "$work/cookies.json"

# download.
out=$(d download "$base/dl.txt" "$work/dl"); expect "download answers: $out" contains "$out" "downloading $base/dl.txt into $work/dl"
expect "download says it is done: $out" contains "$out" "the download completed"
for _ in $(seq 50); do [[ -s $work/dl/dl.txt ]] && break; sleep 0.2; done
expect "download: the file is in the folder" test "$(cat "$work/dl/dl.txt" 2>/dev/null)" = downloaded-content
d goto "$base/page.html" >/dev/null

# fillclipboard with a stub wl-paste. The token must be in no command line
# while the command runs; the stub keeps the command alive for a while. A
# control, `fill` with the token as an argument, shows the watcher would see it.
token='s3cret-T0ken'
printf '%s' "$token" >"$work/token"
cat >"$work/bin/wl-paste" <<STUB
#!/bin/sh
printf '%s' '$token'
sleep 2
STUB
chmod +x "$work/bin/wl-paste"
watch() { # watch OUTFILE: hits of the token in any command line, until stopped
    : >"$1"
    while [[ -e $work/watching ]]; do
        grep -l -a -F -f "$work/token" /proc/[0-9]*/cmdline 2>/dev/null >>"$1" || true
        echo tick >>"$1.ticks"
        sleep 0.05
    done
}
touch "$work/watching"; watch "$work/hits.control" & w=$!
d fill '#pw' "$token" >/dev/null
rm "$work/watching"; wait "$w"
expect "control: the watcher sees a token on a command line" test -s "$work/hits.control"
d fill '#pw' '' >/dev/null
rm -f "$work/hits.ticks"

touch "$work/watching"; watch "$work/hits" & w=$!
out=$(PATH="$work/bin:$PATH" d fillclipboard '#pw')
rm "$work/watching"; wait "$w"
expect "fillclipboard answers: $out" contains "$out" "filled 12 characters"
out=$(d eval 'document.getElementById("pw").value'); expect "fillclipboard put the token in" test "$out" = "$token"
expect "the watcher ran during the command" test "$(wc -l <"$work/hits.ticks")" -gt 10
expect "the token is on no command line" test ! -s "$work/hits"
case $out in *"$token"*) ;; esac

# A port nobody listens on.
start=$SECONDS
out=$(CDP_PORT=$DEAD timeout 10 "$CDP_DRIVE" text 2>&1); rc=$?
expect "a dead port: exit nonzero, not a timeout (rc $rc)" test "$rc" -ne 0 -a "$rc" -ne 124
expect "a dead port: the message names the port: $out" contains "$out" "$DEAD"
expect "a dead port: no stack trace: $out" test "$out" = "${out//    at /}"
expect "a dead port: within 10 s" test $((SECONDS - start)) -lt 10

# A browser killed in the middle of a command.
d goto "$base/page.html" >/dev/null
( timeout 20 "$CDP_DRIVE" wait 'false' 60000 >"$work/killed.out" 2>&1; echo $? >"$work/killed.rc" ) &
sleep 2
start=$SECONDS
pkill -KILL -P "$browser" 2>/dev/null; kill -KILL "$browser" 2>/dev/null
pkill -KILL -f -- "--user-data-dir=$work/profile" 2>/dev/null
for _ in $(seq 100); do [[ -e $work/killed.rc ]] && break; sleep 0.1; done
rc=$(cat "$work/killed.rc" 2>/dev/null || echo none)
expect "a killed browser: exit nonzero, not a timeout (rc $rc): $(cat "$work/killed.out")" test "$rc" != none -a "$rc" != 0 -a "$rc" != 124
expect "a killed browser: the message says so: $(cat "$work/killed.out")" grep -q "went away" "$work/killed.out"
expect "a killed browser: no stack trace" test -z "$(grep '^ *at ' "$work/killed.out")"
expect "a killed browser: within 10 s" test $((SECONDS - start)) -lt 10

if ((failures > 0)); then tail -n 30 "$work/helium.log" >&2; echo "$failures failure(s)" >&2; exit 1; fi
echo "all cdp-drive checks passed"
