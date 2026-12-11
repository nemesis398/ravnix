#!/usr/bin/env bash
# Tests for sync-mcp.sh, one directory up: the activation step that puts
# ravnix's MCP servers into Claude Code's user-scope config, keeps every
# server and every key it did not write, and removes the servers it wrote
# before and no longer declares.
#
# Each case writes a config file, a servers file and a state file into a
# directory of its own and runs the script on them; nothing outside that
# directory is read or written. The servers are made up (example.test is
# reserved for documentation), and so are the variables they name.
#
# Run:  bash sync-mcp.test.sh          (exit 0 = all green)
# The sandbox lives under ${TMPDIR:-/tmp} and is removed on exit.

# The checks are strings that check evals, and jq filters, so their $ expand
# later.
# shellcheck disable=SC2016
set -uo pipefail

SELF=$(readlink -f "$0")
SYNC=${SELF%/*/*}/sync-mcp.sh
JQ_BIN=$(type -P jq) || { echo "the tests need jq, which is not installed" >&2; exit 2; }

pass=0
fail=0
CASE=""
RC=0 ERR=""

ok()  { pass=$((pass+1)); printf '  \033[32m✓\033[0m %s\n' "$CASE"; }
bad() { fail=$((fail+1)); printf '  \033[31m✗\033[0m %s\n     %s\n' "$CASE" "$1"
        printf 'rc: %s\nstderr: %s\nfile: %s\nstate: %s\n' "$RC" "$ERR" "$(cat "$F" 2>/dev/null)" "$(cat "$T" 2>/dev/null)" | sed 's/^/       | /'; }

ROOT=$(mktemp -d "${TMPDIR:-/tmp}/sync-mcp-test.XXXXXX")
trap 'rm -rf -- "$ROOT"' EXIT

STORE=$ROOT/store
mkdir -p "$STORE"

# The waits of the lock and of the tries, short: the defaults add up to
# about 20 s (cas.sh).
export RAVNIX_CAS_LOCK_DELAYS="0.02 0.02 0.02"
export RAVNIX_CAS_TRY_DELAYS="0.01 0.01 0.01 0.01"

# ravnix's servers as the module renders them: a bearer token and a plain
# value, both as references; the store holds nothing else.
OURS='{
  "alpha": {"type": "http", "url": "https://mcp.example.test/mcp",
            "headers": {"Authorization": "Bearer ${EXAMPLE_TOKEN}", "x-example": "${EXAMPLE_VALUE}"}},
  "beta": {"type": "stdio", "command": "example-mcp", "args": ["--flag", "x y"], "env": {"EXAMPLE": "${EXAMPLE_VALUE}"}}
}'

# A server that Claude Code added itself (`claude mcp add --scope user`).
ADDED='{"type": "http", "url": "https://added.example.test/mcp"}'

# A config as Claude Code leaves it: much besides the servers, a project
# with a server of its own (local scope), non-ASCII text and numbers.
CONFIG='{
  "numStartups": 322,
  "firstStartTime": "2026-01-01T00:00:00.000Z",
  "oauthAccount": {"emailAddress": "alice@example.test", "organizationRole": null},
  "cachedExtraUsageDisabledReason": 0.1,
  "projects": {
    "/home/alice/p": {
      "allowedTools": [],
      "history": [{"display": "ünï ✓ \"q\"", "pastedContents": {}}],
      "lastCost": 0.123456789,
      "mcpServers": {"local": {"type": "http", "url": "https://local.example.test"}}
    }
  },
  "mcpServers": {"added": '"$ADDED"'}
}'

# setup <config JSON or "none"> [<servers JSON> [<state JSON or "none">
# [<project servers JSON>]]]: a fresh case directory with .claude.json (none:
# no file), servers.json (default: OURS), state.json (default: none, no
# file) and projects.json (default: none, and the step gets no such
# argument).
setup() {
    D=$(mktemp -d "$ROOT/case.XXXXXX")
    F=$D/.claude.json S=$D/servers.json T=$D/state/servers.json P=
    PT=$D/state/claude-mcp-project-servers.json
    [[ $1 == none ]] || printf '%s\n' "$1" >"$F"
    printf '%s\n' "${2:-$OURS}" >"$S"
    if [[ ${3:-none} != none ]]; then mkdir -p "$D/state"; printf '%s\n' "$3" >"$T"; fi
    if [[ -n ${4-} ]]; then P=$D/projects.json; printf '%s\n' "$4" >"$P"; fi
}

# sync [file]: runs the script. Sets RC and ERR.
sync() {
    "$BASH" "$SYNC" "${1:-$F}" "$T" "$S" "$STORE" "${LEGACY-}" ${P:+"$P"} 2>"$D/err"
    RC=$?
    ERR=$(<"$D/err")
}

# check <condition>: passes when the condition holds, the script exited 0
# and wrote nothing to stderr.
check() {
    if   [ "$RC" -ne 0 ]; then bad "expected exit 0"
    elif [ -n "$ERR" ];   then bad "expected nothing on stderr"
    elif ! eval "$1";     then bad "failed: $1"
    else ok; fi
}

# refused <config file> <what it names>: passes when the script failed,
# named that file on stderr, and left the config and no temporary file.
refused() {
    if [[ $RC -ne 0 && $ERR == *"$2"* ]] && cmp -s "$F" "$D/before" && [[ -z $(find "$D" -name '.claude.json.*' -print -quit) ]]; then ok
    else bad "expected a failure that names $2 and leaves the config, no temporary file and no lock behind"; fi
}

# q <jq filter>: the filter's result on the config file, compact.
q() { "$JQ_BIN" -c "$1" "$F"; }
# servers: the names in the config's mcpServers, sorted, one per line.
servers() { "$JQ_BIN" -r '.mcpServers // {} | keys[]' "$F"; }
# state: the names in the state file, compact.
state() { "$JQ_BIN" -c . "$T"; }
# pstate: the project names in the file beside it, compact.
pstate() { "$JQ_BIN" -c . "$PT"; }

echo "what it keeps"

setup "$CONFIG"
"$JQ_BIN" -S 'del(.mcpServers)' "$F" >"$D/rest-before"
sync
CASE="a server Claude Code added stays, ravnix's two join it, and no other key changes"
check '[[ $(servers | tr "\n" " ") == "added alpha beta " ]] &&
    [[ $(q ".mcpServers.added") == "$("$JQ_BIN" -c . <<<"$ADDED")" ]] &&
    "$JQ_BIN" -S "del(.mcpServers)" "$F" | cmp -s - "$D/rest-before"'

CASE="a project's own servers (local scope) are not touched"
check '[[ $(q ".projects[\"/home/alice/p\"].mcpServers | keys") == "[\"local\"]" ]]'

CASE="the servers are in the file as declared, references and all"
check '[[ $(q ".mcpServers.alpha") == "$("$JQ_BIN" -c .alpha <<<"$OURS")" && $(q ".mcpServers.beta") == "$("$JQ_BIN" -c .beta <<<"$OURS")" ]] &&
    [[ $(q ".mcpServers.alpha.headers.Authorization") == "\"Bearer \${EXAMPLE_TOKEN}\"" ]]'

CASE="the state file names the servers ravnix put in, and only those"
check '[[ $(state) == "[\"alpha\",\"beta\"]" ]]'

cp "$F" "$D/first"
sync
CASE="a second run changes nothing, byte for byte"
check 'cmp -s "$F" "$D/first"'

setup '{"mcpServers": {"alpha": {"type": "sse", "url": "https://old.example.test/sse", "headers": {"x-old": "1"}, "stale": true}, "added": '"$ADDED"'}}'
sync
CASE="a declared server replaces a same-named one whole, no key of the old one is left"
check '[[ $(q ".mcpServers.alpha") == "$("$JQ_BIN" -c .alpha <<<"$OURS")" && $(q ".mcpServers.added.url") == "\"https://added.example.test/mcp\"" ]]'

setup '{"mcpServers": {"added": '"$ADDED"', "zeta": {"type": "http", "url": "https://zeta.example.test"}}}'
sync
CASE="a server it did not write is left where it was, and a new one goes after it"
check '[[ $(q ".mcpServers | keys_unsorted | join(\" \")") == "\"added zeta alpha beta\"" ]]'

CASE="a name with a dot, a space, a quote and non-ASCII letters is one key like any other"
NAMES='{"a.b": {"type": "http", "url": "https://a.example.test"}, "with space": {"type": "http", "url": "https://b.example.test"}, "qu\"ote": {"type": "http", "url": "https://c.example.test"}, "ünï": {"type": "http", "url": "https://d.example.test"}, "__proto__": {"type": "http", "url": "https://e.example.test"}}'
setup '{"mcpServers": {}}' "$NAMES"
sync
check '[[ $(q ".mcpServers | length") == 5 && $(q ".mcpServers[\"qu\\\"ote\"].url") == "\"https://c.example.test\"" && $(q ".mcpServers[\"ünï\"].url") == "\"https://d.example.test\"" ]]'
cp "$F" "$D/first"
sync
CASE="and a second run with such names changes nothing"
check 'cmp -s "$F" "$D/first"'

echo "what it removes"

setup '{"mcpServers": {"alpha": {"type": "http", "url": "https://old.example.test"}, "gone": {"type": "http", "url": "https://gone.example.test"}, "added": '"$ADDED"'}}' "$OURS" '["alpha","gone"]'
sync
CASE="a server ravnix put in earlier and no longer declares goes; one it never wrote stays"
check '[[ $(servers | tr "\n" " ") == "added alpha beta " ]] && [[ $(state) == "[\"alpha\",\"beta\"]" ]]'

setup "$CONFIG" '{}' '["alpha","beta"]'
"$JQ_BIN" '.mcpServers += {"alpha": {"type": "http", "url": "https://old.example.test"}}' "$F" >"$D/x" && mv "$D/x" "$F"
sync
CASE="with nothing declared every server ravnix wrote goes, the state file empties and the others stay"
check '[[ $(servers) == added ]] && [[ $(state) == "[]" ]]'

setup '{"model": "x", "mcpServers": {"alpha": {"type": "http", "url": "https://old.example.test"}}}' '{}' '["alpha"]'
sync
CASE="when nothing is left, an empty mcpServers stays as Claude Code writes it"
check '[[ $(q ".mcpServers") == "{}" && $(q .model) == "\"x\"" ]]'

setup '{"model": "x"}' '{}'
cp "$F" "$D/before"
sync
CASE="nothing declared, nothing written before: the file is left byte for byte and no state file appears"
check 'cmp -s "$F" "$D/before" && [[ ! -e $T ]]'

setup "$CONFIG" '{}'
cp "$F" "$D/before"
sync
CASE="the same with servers of Claude Code's own in it"
check 'cmp -s "$F" "$D/before" && [[ ! -e $T ]]'

setup '{"mcpServers": {"alpha": '"$ADDED"'}}' "$OURS" '["gone"]'
sync
CASE="a name from the state that is not declared and not in the file is no trouble"
check '[[ $(servers | tr "\n" " ") == "alpha beta " ]] && [[ $(state) == "[\"alpha\",\"beta\"]" ]]'

setup "$CONFIG" "$OURS" '["alpha","beta"]'
"$JQ_BIN" '.mcpServers += $o[0]' --slurpfile o "$S" "$F" >"$D/x" && mv "$D/x" "$F"
cp "$F" "$D/before"
sync
CASE="a file that already holds the servers is left alone, and the state file is brought up to date"
check 'cmp -s "$F" "$D/before" && [[ $(state) == "[\"alpha\",\"beta\"]" ]]'

echo "the file"

setup none
sync
CASE="a missing file is made, with ravnix's servers only and mode 600"
check '[[ $(stat -c %a "$F") == 600 && $(q "keys") == "[\"mcpServers\"]" && $(servers | tr "\n" " ") == "alpha beta " ]]'

setup none '{}'
sync
CASE="a missing file with no servers to add stays missing, and so does the state file"
check '[[ ! -e $F && ! -e $T ]]'

setup none '{}' '["alpha"]'
sync
CASE="a missing file with only names to take out stays missing, and the state file empties"
check '[[ ! -e $F && $(state) == "[]" ]]'

setup ''
: >"$F"
sync
CASE="an empty file counts as {}"
check '[[ $(servers | tr "\n" " ") == "alpha beta " ]]'

setup '{"model": "x"}'
chmod 640 "$F"
sync
CASE="the file keeps its mode"
check '[[ $(stat -c %a "$F") == 640 ]]'

setup '{"model": "x"}'
mv "$F" "$D/real.json"; ln -s real.json "$F"
sync
CASE="a link outside the store: the file it names is updated, the link stays"
check '[[ -L $F && $(readlink "$F") == real.json && $("$JQ_BIN" -r ".mcpServers | keys | length" "$D/real.json") == 2 ]]'

setup none
printf '{"model": "x"}\n' >"$STORE/claude.json"; chmod 444 "$STORE/claude.json"
ln -s "$STORE/claude.json" "$F"
sync
CASE="a link into the store is left alone, and so is the state, and the step says so on stderr"
if [[ $RC -eq 0 && $ERR == *"$F"*"store"* && -L $F && $(cat "$STORE/claude.json") == "{\"model\": \"x\"}" && ! -e $T && ! -e $F.lock ]]; then ok
else bad "expected exit 0 with a message that names the link and the store, and nothing written"; fi

setup '{"model": "x"}'
mkdir "$D/bin"
# Only the rename onto the config fails; the state file's goes through.
printf '#!%s\ncase "$*" in *"%s") exit 1 ;; esac\nexec %s "$@"\n' "$BASH" "$F" "$(type -P mv)" >"$D/bin/mv"; chmod +x "$D/bin/mv"
# shellcheck disable=SC2034  # the check's eval reads it
inode=$(stat -c %i "$F")
PATH="$D/bin:$PATH" "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="when the rename fails (a file bind-mounted by impermanence), it is written in place"
check '[[ $(stat -c %i "$F") == "$inode" && $(servers | tr "\n" " ") == "alpha beta " && $(q .model) == "\"x\"" ]] &&
    [[ -z $(find "$D" -name ".claude.json.*" -print -quit) ]]'

big=$("$JQ_BIN" -cn '{projects: ([range(20000) | {key: "/home/alice/project-\(.)", value: {history: [{display: "prompt \(.)"}]}}] | from_entries)}')
setup "$big"
sync
CASE="a file far above the 128 KiB of one argument works"
check '[[ $(q ".projects | length") == 20000 && $(servers | tr "\n" " ") == "alpha beta " ]]'

hugeservers=$("$JQ_BIN" -cn '[range(3000) | {key: "server-\(.)", value: {type: "http", url: "https://s\(.).example.test/mcp", headers: {Authorization: "Bearer ${EXAMPLE_TOKEN}"}}}] | from_entries')
setup '{"model": "x"}' "$hugeservers"
sync
CASE="and so do thousands of servers, which no command line could hold"
check '[[ $(q ".mcpServers | length") == 3000 && $(state | "$JQ_BIN" "length") == 3000 ]]'

for bad_json in '{"model": ' '[1,2]' '"text"' '{"mcpServers": [1]}' '{"mcpServers": "none"}' $'\n  \n' '{"model": 1}{"other": 2}' $'{"model": 1}\n{"other": 2}\n'; do
    setup "$bad_json"
    cp "$F" "$D/before"
    sync
    CASE="a config that is not one JSON document ($(printf '%s' "$bad_json" | tr '\n' ' ')) fails the step, names the file, and stays as it was"
    refused "$F" "$F"
done

echo "the state file"

for bad_state in '{"alpha": 1}' '[1]' '"alpha"' '["alpha",' $'\n \n' '["alpha"]["beta"]' $'["alpha"]\n["beta"]'; do
    setup '{"model": "x"}' "$OURS" "$bad_state"
    cp "$F" "$D/before"
    sync
    CASE="a state file that is not one list of names ($(printf '%s' "$bad_state" | tr '\n' ' ')) fails the step, names it, and leaves the config"
    cp "$T" "$D/state-before"
    refused "$F" "$T"
    CASE="and the state file itself stays as it was, not wiped by the failure"
    if cmp -s "$T" "$D/state-before"; then ok; else bad "the state file changed"; fi
done

setup '{"model": "x"}' "$OURS" ''
: >"$T"
sync
CASE="an empty state file counts as no servers written before"
check '[[ $(servers | tr "\n" " ") == "alpha beta " && $(state) == "[\"alpha\",\"beta\"]" ]]'

setup '{"model": "x"}'
CASE="the directory of the state file is made when it is missing"
rm -rf "$D/state"
T=$D/deep/er/state.json
sync
check '[[ $(state) == "[\"alpha\",\"beta\"]" ]]'

echo "what it refuses to add"

for bad_servers in '[]' '"x"' '{"a": 1}' '{"a": null}' '{"a": []}' '{"a": {"type": "http"}, "b": "x"}'; do
    setup '{"model": "x"}' "$bad_servers"
    cp "$F" "$D/before"
    sync
    CASE="servers that are not an object of objects ($bad_servers) are refused, and the config stays"
    refused "$F" "$S"
done

echo "a writer at the same time"

setup '{"model": "x"}'
# With the lock's own waits, not the short ones of these tests: four runs
# that each hold the lock for a jq pass outlast 60 ms on a busy machine
# (the gate, 2026-12-11), and this case is about the lock, not the clock.
for _ in 1 2 3 4; do env -u RAVNIX_CAS_LOCK_DELAYS "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" 2>>"$D/err" & done
wait
RC=0 ERR=$(<"$D/err")
CASE="four runs at once leave one whole file, each server in it once, and no temporary file"
check '[[ $(servers | tr "\n" " ") == "alpha beta " && $(q .model) == "\"x\"" && $(state) == "[\"alpha\",\"beta\"]" ]] &&
    [[ -z $(find "$D" -name ".claude.json.*" -print -quit) && -z $(find "$D/state" -name "servers.json.*" -print -quit) ]]'

# A fake jq: the real one, and after the step's main filter has read the
# file, a write as Claude Code makes it, a whole new file moved into place.
# Every run of the filter writes once more while $D/writes counts below
# $1.
fake_writer() {
    mkdir -p "$D/bin"
    cat >"$D/bin/jq" <<EOF
#!$BASH
"$JQ_BIN" "\$@"; rc=\$?
case " \$* " in
*" --slurpfile ours "*)
    n=\$(( \$(cat "$D/writes" 2>/dev/null || echo 0) + 1 ))
    if (( n <= $1 )); then
        echo \$n >"$D/writes"
        printf '{"model": "x", "mcpServers": {"claude-%s": {"type": "http", "url": "https://c.example.test"}}}\n' \$n >"$F.claude"
        mv -f "$F.claude" "$F"
    fi ;;
esac
exit \$rc
EOF
    chmod +x "$D/bin/jq"
}

setup '{"model": "x"}'
fake_writer 1
PATH="$D/bin:$PATH" "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="a write between its read and its rename is kept, and ravnix's servers go in on top of it"
check '[[ $(servers | tr "\n" " ") == "alpha beta claude-1 " ]]'

setup '{"model": "x"}'
fake_writer 99
PATH="$D/bin:$PATH" "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="a file that changes at every try fails the step, keeps the other writer's last write, and records no name it never wrote"
if [[ $RC -ne 0 && $ERR == *"$F"*"changed"* ]] && [[ $(servers) == "claude-$(<"$D/writes")" ]] &&
    [[ -z $(find "$D" -name '.claude.json.*' -print -quit) ]] && [[ $(state) == '["alpha","beta"]' ]]; then ok
else bad "expected a failure that says the file changed, with the last foreign write in place, no temporary file, and the names recorded before the write (so that a later run can take them out)"; fi

setup none
fake_writer 1
PATH="$D/bin:$PATH" "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="a file made by another writer after a missing one was read is kept too"
check '[[ $(servers | tr "\n" " ") == "alpha beta claude-1 " ]]'

echo "the lock Claude Code takes"

# Claude Code saves ~/.claude.json under a lock of proper-lockfile: a
# directory made with mkdir beside the file, ".lock" added, stale after 10 s.
# The step takes the same one, on the path as given (not through a link).
# stray: lists what the step left in a case directory besides its inputs.
stray() { find "$D" \( -name '.claude.json.*' -o -name 'real.json.*' -o -name '*.lock' \) -print -quit; }

setup '{"model": "x"}'
sync
CASE="after a run that wrote there is no lock and no temporary file"
check '[[ -z $(stray) && $(servers | tr "\n" " ") == "alpha beta " ]]'

setup '{"model": "x"}' "$OURS"
cp "$F" "$D/before"
sync
sync
CASE="and none after a run that had nothing to change"
check '[[ -z $(stray) ]]'

setup '{"model": ' 
cp "$F" "$D/before"
sync
CASE="and none after a run that failed on the file"
if [[ $RC -ne 0 && -z $(stray) ]]; then ok; else bad "expected a failure with no lock or temporary file left"; fi

setup '{"model": "x"}'
mkdir "$D/bin"
# The rename onto the config reports whether the lock was there.
printf '#!%s\ncase "$*" in *"%s") [ -d "%s.lock" ] && echo held >"%s/held" ;; esac\nexec %s "$@"\n' "$BASH" "$F" "$F" "$D" "$(type -P mv)" >"$D/bin/mv"; chmod +x "$D/bin/mv"
PATH="$D/bin:$PATH" "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="the lock is held when the file is moved into place, and gone after"
check '[[ $(cat "$D/held") == held && ! -e $F.lock ]]'

setup '{"model": "x"}'
mkdir "$F.lock"
cp "$F" "$D/before"
sync
CASE="a lock that is fresh and never released: the step waits, fails without writing, names the lock, and leaves it"
if [[ $RC -ne 0 && $ERR == *"$F.lock"* && -d $F.lock ]] && cmp -s "$F" "$D/before" && [[ -z $(find "$D" -name '.claude.json.*' -not -name '*.lock' -print -quit) ]]; then ok
else bad "expected a failure that names the lock, with the config as it was, the other writer's lock left and no temporary file"; fi

setup '{"model": "x"}'
export RAVNIX_CAS_LOCK_DELAYS="0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1"
# The holder has the lock before the step starts, and keeps it 500 ms.
start=$(date +%s%N)
mkdir "$F.lock"
( sleep 0.5 && rmdir "$F.lock" ) &
holder=$!
sync
elapsed=$(( ($(date +%s%N) - start) / 1000000 ))
wait "$holder"
export RAVNIX_CAS_LOCK_DELAYS="0.02 0.02 0.02"
CASE="a lock that is released while the step waits: the step waits for it (at least the 500 ms it was held, took ${elapsed} ms), then writes"
if [[ $RC -eq 0 && $ERR == "" && $elapsed -ge 500 && $(servers | tr "\n" " ") == "alpha beta " && -z $(stray) ]]; then ok
else bad "expected the step to write only after the holder let go, at least 500 ms in, with no lock left"; fi

setup '{"model": "x"}'
mkdir "$F.lock"; touch -d '1 minute ago' "$F.lock"
sync
CASE="a stale lock (older than 10 s) is taken over, and removed after"
check '[[ $(servers | tr "\n" " ") == "alpha beta " && -z $(stray) ]]'

# A holder can let go of the lock between the step's mkdir, which found it,
# and the step's next look. Four runs at once under load did, in the gate
# (2026-12-11). The first mkdir of the lock here answers as if the lock were
# there, and no directory is: the step has to try again, not fail.
setup '{"model": "x"}'
mkdir "$D/bin"
cat >"$D/bin/mkdir" <<EOF
#!$BASH
if [[ \${@: -1} == "$F.lock" && ! -e "$D/raced" ]]; then
    : >"$D/raced"
    echo "mkdir: cannot create directory '$F.lock': File exists" >&2
    exit 1
fi
exec $(type -P mkdir) "\$@"
EOF
chmod +x "$D/bin/mkdir"
PATH="$D/bin:$PATH" "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="a lock let go of between the step's mkdir and its next look: the step takes it then, and writes"
if [[ -e $D/raced && $RC -eq 0 && $ERR == "" && $(servers | tr "\n" " ") == "alpha beta " && -z $(stray) ]]; then ok
else bad "expected the step to try again and write, with nothing on stderr and no lock left"; fi

# A mkdir that fails for another reason than a lock that is there is an
# error, and says which.
setup '{"model": "x"}'
mkdir "$D/bin"
cat >"$D/bin/mkdir" <<EOF
#!$BASH
if [[ \${@: -1} == "$F.lock" ]]; then
    echo "mkdir: cannot create directory '$F.lock': Permission denied" >&2
    exit 1
fi
exec $(type -P mkdir) "\$@"
EOF
chmod +x "$D/bin/mkdir"
cp "$F" "$D/before"
PATH="$D/bin:$PATH" "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="a lock that cannot be made for another reason: the step fails, names the lock and the reason, and leaves the file"
if [[ $RC -ne 0 && $ERR == *"cannot make the lock $F.lock"*"Permission denied"* ]] && cmp -s "$F" "$D/before"; then ok
else bad "expected a failure naming the lock and 'Permission denied', with the config as it was"; fi

setup '{"model": "x"}'
mv "$F" "$D/real.json"; ln -s real.json "$F"
mkdir "$F.lock"
cp "$D/real.json" "$D/before"
sync
CASE="the lock sits beside the path as given, not the file a link names: a held one beside the link blocks the step"
if [[ $RC -ne 0 && $ERR == *"$F.lock"* ]] && cmp -s "$D/real.json" "$D/before"; then ok
else bad "expected a failure that names $F.lock and leaves the file the link names"; fi
rmdir "$F.lock"
sync
CASE="and with it released the step writes through the link, with no lock beside the target"
check '[[ $("$JQ_BIN" -r ".mcpServers | keys | length" "$D/real.json") == 2 && -z $(stray) ]]'

setup '{"model": "x"}'
fake_writer 99
export RAVNIX_CAS_TRY_DELAYS="0.05 0.05 0.05 0.05"
start=$(date +%s%N)
PATH="$D/bin:$PATH" "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
elapsed=$(( ($(date +%s%N) - start) / 1000000 ))
export RAVNIX_CAS_TRY_DELAYS="0.01 0.01 0.01 0.01"
CASE="the tries wait a little longer after each miss (four waits of 50 ms: at least 150 ms, took ${elapsed} ms), and no lock is left after the failure"
if [[ $RC -ne 0 && $elapsed -ge 150 && ! -e $F.lock ]]; then ok; else bad "expected a failure after at least 150 ms with no lock left"; fi

# A fake cmp for the CAS miss: it reports "different" on its first call
# (so the step tries again), after $1 has run, then compares for real.
fake_cmp() {
    mkdir -p "$D/bin"
    printf '#!%s\nn=$(cat "%s/cmps" 2>/dev/null || echo 0); echo $((n+1)) >"%s/cmps"\nif [ "$n" = 0 ]; then %s; exit 1; fi\nexec %s "$@"\n' \
        "$BASH" "$D" "$D" "$1" "$(type -P cmp)" >"$D/bin/cmp"
    chmod +x "$D/bin/cmp"
}

setup '{"model": "x"}'
fake_cmp "rmdir '$F.lock'"
PATH="$D/bin:$PATH" "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="a lock removed under the step is not made again by its touch: the step goes on, writes, says so, and leaves no lock or file named like it"
if [[ $RC -eq 0 && $ERR == *"taken from this run"* && $(servers | tr "\n" " ") == "alpha beta " && ! -e $F.lock && -z $(stray) ]]; then ok
else bad "expected exit 0 with a message that the lock was taken, the servers written, and no $F.lock of any kind"; fi

setup '{"model": "x"}'
# The other writer's lock gets an mtime in the past and its stamp is saved;
# a touch by the step would move the mtime to now.
fake_cmp "rmdir '$F.lock'; mkdir '$F.lock'; touch -d '5 seconds ago' '$F.lock'; stat -c '%i %.9Y' '$F.lock' >'$D/stamp'"
PATH="$D/bin:$PATH" "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="a lock that someone else took after the step lost its own is left alone: neither touched (same inode and mtime) nor removed"
if [[ $RC -eq 0 && $ERR == *"taken from this run"* && $(servers | tr "\n" " ") == "alpha beta " && -d $F.lock ]] &&
    [[ -s $D/stamp && $(stat -c '%i %.9Y' "$F.lock") == "$(<"$D/stamp")" ]]; then ok
else bad "expected exit 0, a message that the lock was taken, the servers written, and the other writer's lock still there with the inode and mtime it had"; fi

echo "what it needs beside it"

setup '{"model": "x"}'
mkdir "$D/lonely"; cp "$SYNC" "$D/lonely/"
cp "$F" "$D/before"
"$BASH" "$D/lonely/sync-mcp.sh" "$F" "$T" "$S" "$STORE" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="a step without cas.sh beside it fails and says so, instead of going on"
if [[ $RC -ne 0 && $ERR == *"cannot load cas.sh"* ]] && cmp -s "$F" "$D/before" && [[ ! -e $T ]]; then ok
else bad "expected a failure that says cas.sh cannot be loaded, with the config and the state untouched"; fi

setup '{"model": "x"}'
( cd "${SYNC%/*}" && "$BASH" sync-mcp.sh "$F" "$T" "$S" "$STORE" ) 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="run by its bare name from inside its own directory, it finds cas.sh"
check '[[ $(servers | tr "\n" " ") == "alpha beta " ]]'

echo "what it says about a config Claude Code may not read"

setup '{"model": "x"}'
mkdir -p "$D/home/.claude"; printf '{"mcpServers": {}}\n' >"$D/home/.claude/.config.json"
LEGACY=$D/home/.claude/.config.json sync
CASE="a legacy .config.json that is not empty: a warning that names it, and the config is still updated"
if [[ $RC -eq 0 && $ERR == *".config.json"* && $(servers | tr "\n" " ") == "alpha beta " ]]; then ok
else bad "expected exit 0, a message that names the legacy file, and the servers in the config"; fi

setup '{"model": "x"}'
: >"$D/home/.config.json"; chmod 444 "$D/home/.config.json"
LEGACY=$D/home/.config.json sync
CASE="an empty read-only legacy file: nothing to say, Claude Code ignores it"
check '[[ $(servers | tr "\n" " ") == "alpha beta " ]]'

setup '{"model": "x"}'
LEGACY=$D/home/none.json sync
CASE="no legacy file, no warning"
check '[[ $(servers | tr "\n" " ") == "alpha beta " ]]'

setup '{"model": "x"}'
CLAUDE_CODE_CUSTOM_OAUTH_URL=https://oauth.example.test sync
CASE="CLAUDE_CODE_CUSTOM_OAUTH_URL set: a warning, because Claude Code then reads .claude-custom-oauth.json instead"
if [[ $RC -eq 0 && $ERR == *"custom-oauth"* && $(servers | tr "\n" " ") == "alpha beta " ]]; then ok
else bad "expected exit 0 and a message that names .claude-custom-oauth.json"; fi

echo "the servers of a project (projects.DIR.mcpServers)"

# ravnix's servers of one project, as the module renders them.
PROJ='{"/home/alice/p": {"proj": {"type": "http", "url": "https://proj.example.test/mcp", "headers": {"Authorization": "Bearer ${COOLIFY_LIVE_TOKEN}"}}}}'
# pq <dir> <jq filter>: the filter on that project's entry, compact.
pq() { "$JQ_BIN" -c --arg d "$1" ".projects[\$d] | $2" "$F"; }

setup "$CONFIG" "$OURS" none "$PROJ"
"$JQ_BIN" -S '.projects["/home/alice/p"] | del(.mcpServers)' "$F" >"$D/entry-before"
"$JQ_BIN" -S 'del(.projects["/home/alice/p"].mcpServers, .mcpServers)' "$F" >"$D/rest-before"
env -u COOLIFY_LIVE_TOKEN "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" "" "$P" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="a server lands in an existing project entry, next to the project's own, and every other key of that entry stays"
check '[[ $(pq /home/alice/p ".mcpServers | keys_unsorted | join(\" \")") == "\"local proj\"" ]] &&
    "$JQ_BIN" -S ".projects[\"/home/alice/p\"] | del(.mcpServers)" "$F" | cmp -s - "$D/entry-before"'
CASE="and nothing else of the file changes, the user scope included"
check '"$JQ_BIN" -S "del(.projects[\"/home/alice/p\"].mcpServers, .mcpServers)" "$F" | cmp -s - "$D/rest-before" &&
    [[ $(servers | tr "\n" " ") == "added alpha beta " ]]'
CASE="a token reference is written as is, though its variable is unset: it fails at connect, not here"
check '[[ $(pq /home/alice/p ".mcpServers.proj.headers.Authorization") == "\"Bearer \${COOLIFY_LIVE_TOKEN}\"" ]] &&
    [[ $(pq /home/alice/p ".mcpServers.proj") == "$("$JQ_BIN" -c ".[\"/home/alice/p\"].proj" <<<"$PROJ")" ]]'
CASE="the state file stays a plain list of the user scope's names, and the project's go into the file beside it"
check '[[ $(state) == "[\"alpha\",\"beta\"]" && $(pstate) == "{\"/home/alice/p\":[\"proj\"]}" ]]'
cp "$F" "$D/first"; cp "$T" "$D/state-first"; cp "$PT" "$D/pstate-first"
sync
CASE="a second run changes nothing, byte for byte, the two state files included"
check 'cmp -s "$F" "$D/first" && cmp -s "$T" "$D/state-first" && cmp -s "$PT" "$D/pstate-first"'

setup "$CONFIG" "$OURS" none '{"/home/alice/never opened": {"proj": {"type": "http", "url": "https://proj.example.test/mcp"}}}'
sync
CASE="a project the file does not know gets an entry with only mcpServers, and the known one stays as it was"
check '[[ $(pq "/home/alice/never opened" "keys") == "[\"mcpServers\"]" && $(pq "/home/alice/never opened" ".mcpServers | keys") == "[\"proj\"]" ]] &&
    [[ $(pq /home/alice/p ".mcpServers | keys") == "[\"local\"]" ]]'

setup '{"model": "x"}' '{}' none "$PROJ"
sync
CASE="a file with no projects at all gets the key, with that one entry"
check '[[ $(q ".projects | keys") == "[\"/home/alice/p\"]" && $(pq /home/alice/p "keys") == "[\"mcpServers\"]" && $(q "has(\"mcpServers\")") == false ]]'

setup none '{}' none "$PROJ"
sync
CASE="a missing file is made with the project's servers alone, mode 600"
check '[[ $(stat -c %a "$F") == 600 && $(q "keys") == "[\"projects\"]" && $(pq /home/alice/p ".mcpServers | keys") == "[\"proj\"]" ]]'

setup '{"model": "x"}' '{}' none '{"/home/alice/empty": {}}'
cp "$F" "$D/before"
sync
CASE="a project declared with no servers makes no entry, and the file is left byte for byte"
check 'cmp -s "$F" "$D/before" && [[ ! -e $T && ! -e $PT ]]'

old='{"projects": {"/home/alice/p": {"allowedTools": ["x"], "mcpServers": {"local": {"type": "http", "url": "https://local.example.test"}, "proj": {"type": "sse", "url": "https://old.example.test"}, "gone": {"type": "http", "url": "https://gone.example.test"}}}}}'
setup "$old" '{}' '{"user": [], "projects": {"/home/alice/p": ["proj", "gone"]}}' "$PROJ"
sync
CASE="a server ravnix put into a project and no longer declares goes, a foreign one in the same project stays, and a state of the object shape is split into the two files"
check '[[ $(pq /home/alice/p ".mcpServers | keys_unsorted | join(\" \")") == "\"local proj\"" && $(pq /home/alice/p ".mcpServers.proj.type") == "\"http\"" && $(pq /home/alice/p ".allowedTools") == "[\"x\"]" ]] &&
    [[ $(state) == "[]" && $(pstate) == "{\"/home/alice/p\":[\"proj\"]}" ]]'

setup "$old" "$OURS" '{"user": ["alpha", "beta"], "projects": {"/home/alice/p": ["proj", "gone"]}}' '{}'
sync
CASE="a project no longer declared loses ravnix's servers, keeps its own, and leaves a plain list and no file of project names"
check '[[ $(pq /home/alice/p ".mcpServers | keys") == "[\"local\"]" && $(pq /home/alice/p ".allowedTools") == "[\"x\"]" && $(state) == "[\"alpha\",\"beta\"]" && ! -e $PT ]]'

setup "$old" '{}' '{"projects": {"/home/alice/p": ["local"]}}'
sync
CASE="the same without the argument at all, as an older module calls the step"
check '[[ $(pq /home/alice/p ".mcpServers | keys") == "[\"gone\",\"proj\"]" && $(state) == "[]" ]]'

setup '{"projects": {"/home/alice/p": {"allowedTools": []}}}' '{}' '{"projects": {"/home/alice/p": ["proj"]}}'
cp "$F" "$D/before"
sync
CASE="a project whose recorded servers are gone already is left byte for byte, without an empty mcpServers"
check 'cmp -s "$F" "$D/before" && [[ $(state) == "[]" ]]'

setup '{"mcpServers": {"alpha": {"type": "http", "url": "https://old.example.test"}, "gone": {"type": "http", "url": "https://gone.example.test"}}}' "$OURS" '["alpha","gone"]' "$PROJ"
sync
CASE="a state file of the old shape, a plain list, counts as the user scope's names"
check '[[ $(servers | tr "\n" " ") == "alpha beta " && $(state) == "[\"alpha\",\"beta\"]" && $(pstate) == "{\"/home/alice/p\":[\"proj\"]}" ]]'

for bad_config in '{"projects": []}' '{"projects": {"/home/alice/p": "x"}}' '{"projects": {"/home/alice/p": {"mcpServers": [1]}}}'; do
    setup "$bad_config" "$OURS" none "$PROJ"
    cp "$F" "$D/before"
    sync
    CASE="a config whose project is no object ($bad_config) fails the step, names the file, and stays as it was"
    refused "$F" "$F"
done

for bad_projects in '[]' '"x"' '{"relative/dir": {}}' '{"": {}}' '{"/home/alice/p": []}' '{"/home/alice/p": {"a": 1}}' '{"/home/alice/p": {"a": null}}' '{"/d": {}}{"/e": {}}'; do
    setup '{"model": "x"}' "$OURS" none "$bad_projects"
    cp "$F" "$D/before"
    sync
    CASE="project servers that are not an object of absolute directories to objects of objects ($bad_projects) are refused, and the config stays"
    refused "$F" "$P"
done

for bad_state in '{"user": ["a"], "other": 1}' '{"projects": {"/d": [1]}}' '{"projects": ["a"]}' '{"user": "a"}'; do
    setup '{"model": "x"}' "$OURS" "$bad_state" "$PROJ"
    cp "$F" "$D/before"
    sync
    CASE="a state file of the object shape that is malformed ($bad_state) fails the step, names it, and leaves the config"
    refused "$F" "$T"
done

for bad_pstate in '["a"]' '{"/d": [1]}' '{"/d": "a"}' '{"/d": []}{"/e": []}'; do
    setup '{"model": "x"}' "$OURS" '["alpha"]' "$PROJ"
    printf '%s\n' "$bad_pstate" >"$PT"
    cp "$F" "$D/before"
    sync
    CASE="a file of project names that is malformed ($bad_pstate) fails the step, names it, and leaves the config"
    refused "$F" "$PT"
done

# A rollback runs the step of an older generation on the state this one
# left. The step as it was before project servers (ravnix 4c716b7) is kept
# as a fixture, because it reads a plain list of names only and fails the
# whole activation on anything else: so the test holds after a merge and in
# the build sandbox, where there is no git.
OLD=${SELF%/*}/fixtures/sync-mcp-4c716b7
for start in none '{"user": ["alpha"], "projects": {"/home/alice/p": ["proj"]}}'; do
    setup "$CONFIG" "$OURS" "$start" "$PROJ"
    sync
    # shellcheck disable=SC2034  # read by check
    rc_new=$RC
    "$BASH" "$OLD/sync-mcp.sh" "$F" "$T" "$S" "$STORE" "" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
    CASE="the step of 4c716b7, a rollback, reads the state this one left (from state $start) and exits 0"
    check '[[ $rc_new == 0 && $(servers | tr "\n" " ") == "added alpha beta " ]]'
done

setup '{"model": "x"}' "$OURS" none "$PROJ"
# With the lock's own waits, not the short ones of these tests: four runs
# that each hold the lock for a jq pass outlast 60 ms on a busy machine
# (the gate, 2026-12-11), and this case is about the lock, not the clock.
for _ in 1 2 3 4; do env -u RAVNIX_CAS_LOCK_DELAYS "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" "" "$P" 2>>"$D/err" & done
wait
RC=0 ERR=$(<"$D/err")
CASE="four runs at once with project servers leave one whole file with each server once"
check '[[ $(servers | tr "\n" " ") == "alpha beta " && $(pq /home/alice/p ".mcpServers | keys") == "[\"proj\"]" && $(q .model) == "\"x\"" ]]'

setup '{"model": "x"}' "$OURS" none "$PROJ"
fake_writer 1
PATH="$D/bin:$PATH" "$BASH" "$SYNC" "$F" "$T" "$S" "$STORE" "" "$P" 2>"$D/err"; RC=$? ERR=$(<"$D/err")
CASE="a write between its read and its rename is kept, and the project's servers go in on top of it"
check '[[ $(servers | tr "\n" " ") == "alpha beta claude-1 " && $(pq /home/alice/p ".mcpServers | keys") == "[\"proj\"]" ]]'

echo
printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
