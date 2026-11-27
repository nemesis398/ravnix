#!/usr/bin/env bash
# The step that merges "cli": true into ~/.config/obsidian/obsidian.json.
# $STEP is the program. Each case runs in a home of its own.
set -u
fails=0
fail() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
n=0
newhome() { n=$((n + 1)); H=$root/h$n; mkdir -p "$H"; F=$H/.config/obsidian/obsidian.json; }
run() { HOME=$H XDG_CONFIG_HOME="" "$STEP" 2>"$H/err"; echo $? >"$H/status"; }
status() { cat "$H/status"; }

# 1. A missing file is created, with its folders.
newhome; run
[ "$(status)" = 0 ] || fail "missing: exit $(status)"
[ "$(jq -c . "$F" 2>/dev/null)" = '{"cli":true}' ] || fail "missing: not created as {cli:true}: $(cat "$F" 2>&1)"

# 2. Every other key stays, vaults above all; nested and odd values too.
newhome; mkdir -p "$(dirname "$F")"
cat >"$F" <<'JSON'
{"vaults":{"abc":{"path":"/home/x/Näch ste","ts":1700000000123,"open":true}},"frame":"hidden","big":12345678901234567890,"cli":false}
JSON
run
[ "$(status)" = 0 ] || fail "merge: exit $(status)"
jq -e '.cli == true and .vaults.abc.path == "/home/x/Näch ste" and .vaults.abc.ts == 1700000000123 and .frame == "hidden" and .vaults.abc.open == true' "$F" >/dev/null || fail "merge: keys lost: $(cat "$F")"
grep -q 12345678901234567890 "$F" || fail "merge: a big number was changed: $(cat "$F")"
[ "$(jq 'keys|length' "$F")" = 4 ] || fail "merge: key count changed"

# 3. A file with cli already true is left byte for byte, and not rewritten.
newhome; mkdir -p "$(dirname "$F")"; printf '{ "cli": true,   "a": 1 }' >"$F"
touch -d '2001-01-01' "$F"; before=$(stat -c '%Y %s' "$F")
run
[ "$(status)" = 0 ] || fail "already: exit $(status)"
[ "$(stat -c '%Y %s' "$F")" = "$before" ] || fail "already: file rewritten"
[ "$(cat "$F")" = '{ "cli": true,   "a": 1 }' ] || fail "already: content changed"

# 4. Anything that is no JSON object is left alone, with a warning, exit 0.
for bad in '' '[1,2]' '"text"' '42' 'null' '{"vaults":' 'not json' $'{"a":1}\n{"b":2}garbage'; do
  newhome; mkdir -p "$(dirname "$F")"; printf '%s' "$bad" >"$F"
  run
  [ "$(status)" = 0 ] || fail "bad '$bad': exit $(status)"
  [ "$(cat "$F")" = "$bad" ] || fail "bad '$bad': file changed: $(cat "$F")"
  grep -qi 'warn' "$H/err" || fail "bad '$bad': no warning: $(cat "$H/err")"
  grep -q "obsidian.json" "$H/err" || fail "bad '$bad': the warning does not name the file"
done

# 5. Atomic: no temporary file stays, the mode is kept, a symlinked file is
# not replaced by a plain one.
newhome; mkdir -p "$(dirname "$F")"; echo '{"a":1}' >"$F"; chmod 640 "$F"
run
[ "$(stat -c %a "$F")" = 640 ] || fail "atomic: mode $(stat -c %a "$F")"
[ "$(find "$(dirname "$F")" -mindepth 1 | wc -l)" = 1 ] || fail "atomic: stray files: $(find "$(dirname "$F")" -mindepth 1)"
newhome; mkdir -p "$(dirname "$F")"; echo '{"a":1}' >"$H/real.json"; ln -s "$H/real.json" "$F"
run
[ -L "$F" ] || fail "symlink: replaced by a plain file"
jq -e '.cli == true and .a == 1' "$H/real.json" >/dev/null || fail "symlink: target not merged"

# 6. A second run changes nothing.
newhome; run; a=$(cat "$F"); run; [ "$(cat "$F")" = "$a" ] || fail "twice: content changed"

# 7. A home that cannot take the file fails the step loudly, not silently
# (a regular file where the folder should be).
newhome; mkdir -p "$H/.config"; : >"$H/.config/obsidian"
run
[ "$(status)" != 0 ] || fail "blocked: exit 0 although nothing could be written"

[ "$fails" = 0 ] || { echo "$fails failed" >&2; exit 1; }
echo ok
