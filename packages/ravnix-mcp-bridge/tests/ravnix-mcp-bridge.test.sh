#!/usr/bin/env bash
# Tests for ravnix-mcp-bridge (packages/ravnix-mcp-bridge), run by the check
# bin-ravnix-mcp-bridge. rbw and mcp-proxy are stand-ins that log what they
# are asked and record what they receive. The cases that matter most are the
# negative ones: the token is never on a command line, in a log or in a trace,
# a locked vault is exit 75 and never a prompt, and no error starts mcp-proxy.
#
# RAVNIX_MCP_BRIDGE_UNDER_TEST=<file> tests another copy; by default it is the
# ravnix-mcp-bridge on the PATH.

# The checks are eval'd, so their $ expand at check time (SC2016), and the
# variables they read are set outside them (SC2034).
# shellcheck disable=SC2016,SC2034

set -uo pipefail

sut_arg=${RAVNIX_MCP_BRIDGE_UNDER_TEST:-$(type -P ravnix-mcp-bridge || true)}
SUT=$(readlink -f -- "$sut_arg" 2>/dev/null || printf '%s' "$sut_arg")
BASH_BIN=$(type -P bash)
SB=$(mktemp -d "${TMPDIR:-/tmp}/ravnix-mcp-bridge-test.XXXXXX")
trap 'rm -r -- "$SB"' EXIT

pass=0 fail=0
ok()  { printf '  \e[32m✓\e[0m %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf '  \e[31m✗\e[0m %s\n%s\n' "$1" "$2"; fail=$((fail + 1)); }

mkdir -p "$SB/bin" "$SB/tools" "$SB/home/.config/ravnix" "$SB/xdg/ravnix" "$SB/onlymp" "$SB/onlyrbw"
# The tools the stand-ins need, found once; the PATH of a run is the stand-ins
# and these.
TOOLS="$SB/tools"
for t in env grep cat tr; do ln -s "$(type -P "$t")" "$TOOLS/$t"; done

stub() { # stub DIR NAME: the script on stdin, made executable, naming this bash
    cat >"$1/$2"
    sed -i "1s|.*|#!$BASH_BIN|" "$1/$2"
    chmod +x "$1/$2"
}
stub "$SB/bin" rbw <<'STUB'
#!/usr/bin/env bash
printf 'rbw %s\n' "$*" >>"$LOG"
printf '%s\0' "$@" >>"$RBW_ARGV"
case $1 in
    unlocked) [[ ${RBW_LOCKED:-0} == 0 ]] ;;
    get)
        # What this child of the bridge could see of the bearer token.
        env | grep -E '^API_ACCESS_TOKEN=' >>"$SEEN" || true
        case $3 in
            "Mapped item") printf 'mapped-secret-1\n' ;;
            "Other item") printf 'other-secret-2\n' ;;
            "-Dash item") printf 'dash-secret-3\n' ;;
            "Weird item") printf '%s\n' 'weird secret=$HOME`id`' ;;
            "Lines item") printf 'line1\nline2\n' ;;
            "Item=with=equals") printf 'eq-secret-4\n' ;;
            "Empty item") ;;
            "Fail item") exit 1 ;;
            "Spill item") printf 'rbw-stderr-spill-secret\n' >&2; exit 1 ;;
            *) exit 1 ;;
        esac ;;
    *) exit 0 ;;
esac
STUB
# The proxy: records its argv (NUL-separated and its own command line from
# /proc) and the bearer token it got. Its exit code comes from MCP_PROXY_RC.
stub "$SB/bin" mcp-proxy <<'STUB'
#!/usr/bin/env bash
printf '%s\0' "$@" >"$OUT.argv"
tr '\0' ' ' </proc/$$/cmdline >"$OUT.cmdline"
printf '%s' "${API_ACCESS_TOKEN-<unset>}" >"$OUT.token"
exit "${MCP_PROXY_RC:-0}"
STUB
ln -s "$SB/bin/mcp-proxy" "$SB/onlymp/mcp-proxy"
ln -s "$SB/bin/rbw" "$SB/onlyrbw/rbw"

# The table with the mapping of ravnix.shell.secretEnv, written where
# with-secret-env and the bridge look for it by default, and a copy for
# RAVNIX_SECRET_ENV.
cat >"$SB/table" <<'TABLE'
# line or id of the Bitwarden item
EXAMPLE_TOKEN=Mapped item
OTHER_TOKEN=Other item
DASH_TOKEN=-Dash item
WEIRD_TOKEN=Weird item
LINES_TOKEN=Lines item
EQUALS_TOKEN=Item=with=equals
EMPTY_TOKEN=Empty item
FAIL_TOKEN=Fail item
SPILL_TOKEN=Spill item
TABLE
cp "$SB/table" "$SB/home/.config/ravnix/secret-env"
printf 'EXAMPLE_TOKEN=Other item\n' >"$SB/xdg/ravnix/secret-env"

weird='weird secret=$HOME`id`'

# run [ENV=VAL ...] -- ARGS: runs the bridge with the stand-ins; sets $rc,
# $out (stdout), $err (stderr) and $log (what rbw was asked).
run() {
    local envs=()
    while [[ $1 != -- ]]; do envs+=("$1"); shift; done
    shift
    : >"$SB/log"; : >"$SB/rbw.argv"; : >"$SB/seen"; rm -f "$SB"/out.*
    env -i HOME="$SB/home" RAVNIX_MCP_PROXY=mcp-proxy RAVNIX_RBW=rbw PATH="$SB/bin:$TOOLS" LOG="$SB/log" RBW_ARGV="$SB/rbw.argv" SEEN="$SB/seen" OUT="$SB/out" \
        "${envs[@]}" "$BASH_BIN" "$SUT" "$@" >"$SB/stdout" 2>"$SB/stderr" </dev/null
    rc=$?
    out=$(<"$SB/stdout") err=$(<"$SB/stderr") log=$(<"$SB/log")
}
check() { if eval "$2"; then ok "$1"; else bad "$1" "    rc: $rc
    out: ${out:0:400}
    err: ${err:0:600}
    log: ${log:0:400}"; fi; }
asked() { grep -qxF -- "$1" "$SB/log"; }
ran_proxy() { [[ -e $SB/out.argv ]]; }
proxy_argv() { if [[ -r $SB/out.argv ]]; then tr '\0' '|' <"$SB/out.argv"; fi; }
proxy_cmdline() { if [[ -r $SB/out.cmdline ]]; then cat "$SB/out.cmdline"; fi; }
proxy_token() { if [[ -r $SB/out.token ]]; then cat "$SB/out.token"; fi; }

echo "ravnix-mcp-bridge"

# ── the token's sources ────────────────────────────────────────────────────
run EXAMPLE_TOKEN=env-secret-2 -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "env_wins: an environment variable wins over the vault, which is never called" \
    '[[ $rc == 0 && -z $out && -z $err && $(proxy_token) == env-secret-2 && $(proxy_argv) == "--transport|streamablehttp|https://mcp.example.test/mcp|" ]] && [[ -z $log ]]'

run -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "mapping_reads_rbw: with no environment variable, the item is read from rbw after the unlocked check" \
    '[[ $rc == 0 && -z $out && -z $err && $(proxy_token) == mapped-secret-1 && ! -s $SB/seen ]] && asked "rbw unlocked" && asked "rbw get -- Mapped item"'

run API_ACCESS_TOKEN=stale EXAMPLE_TOKEN=env-secret-2 -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "inherited_api_access_token_overridden: a stale API_ACCESS_TOKEN does not reach mcp-proxy" \
    '[[ $rc == 0 && $(proxy_token) == env-secret-2 ]]'

run EXAMPLE_TOKEN= -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "empty_env_var_reads_rbw: a set-but-empty environment variable falls back to the Bitwarden item" \
    '[[ $rc == 0 && $(proxy_token) == mapped-secret-1 ]] && asked "rbw get -- Mapped item"'

run -- --token-var DASH_TOKEN --url https://mcp.example.test/mcp
check "dash_item_read_with_separator: an item whose name starts with a dash is read with rbw get --" \
    '[[ $rc == 0 && $(proxy_token) == dash-secret-3 ]] && asked "rbw get -- -Dash item"'

run -- --token-var EQUALS_TOKEN --url https://mcp.example.test/mcp
check "item_with_equals: a mapping line is split at its first =, so the item keeps the rest" \
    '[[ $rc == 0 && $(proxy_token) == eq-secret-4 ]] && asked "rbw get -- Item=with=equals"'

run -- --token-var WEIRD_TOKEN --url https://mcp.example.test/mcp
check "weird_token_byte_for_byte: a token with spaces, a dollar sign and backticks reaches mcp-proxy unchanged and in no output" \
    '[[ $rc == 0 && -z $out && -z $err && $(proxy_token) == "$weird" && $(proxy_argv) != *"$weird"* && $(proxy_cmdline) != *"$weird"* ]] && ! grep -qaF -- "$weird" "$SB/stdout" "$SB/stderr" "$SB/log" "$SB/rbw.argv"'

run -- --token-var LINES_TOKEN --url https://mcp.example.test/mcp
check "multiline_token_byte_for_byte: a token with a newline reaches mcp-proxy unchanged" \
    '[[ $rc == 0 && $(proxy_token) == $'"'"'line1\nline2'"'"' ]]'

# ── the table the mapping comes from ───────────────────────────────────────
run -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "default_table: with no variable set the table is ~/.config/ravnix/secret-env" \
    '[[ $rc == 0 && $(proxy_token) == mapped-secret-1 ]]'

run XDG_CONFIG_HOME="$SB/xdg" -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "xdg_table: XDG_CONFIG_HOME moves the table" \
    '[[ $rc == 0 && $(proxy_token) == other-secret-2 ]] && asked "rbw get -- Other item"'

run RAVNIX_SECRET_ENV="$SB/table" XDG_CONFIG_HOME="$SB/xdg" -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "ravnix_secret_env_beats_xdg: RAVNIX_SECRET_ENV names the table instead" \
    '[[ $rc == 0 && $(proxy_token) == mapped-secret-1 ]]'

printf '%s\n' '# a comment' '' 'lower=Other item' 'NOEQUALS' '1BAD=Other item' ' SPACED=Other item' 'EXAMPLE_TOKEN=' 'OTHER_TOKEN=Other item' >"$SB/messy"
run RAVNIX_SECRET_ENV="$SB/messy" -- --token-var OTHER_TOKEN --url https://mcp.example.test/mcp
check "messy_table: comments, blank lines and lines that are not NAME=item are not part of the mapping" \
    '[[ $rc == 0 && $(proxy_token) == other-secret-2 && -z $err ]] && ! asked "rbw get -- Other item "'

run RAVNIX_SECRET_ENV="$SB/messy" -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "empty_mapping_ignored: a NAME= line with no item is no mapping" \
    '[[ $rc == 1 && $err == *EXAMPLE_TOKEN* && $err == *ravnix.shell.secretEnv* ]] && ! ran_proxy'

printf '%s\n' 'EXAMPLE_TOKEN=Other item' 'EXAMPLE_TOKEN=Mapped item' >"$SB/dup"
run RAVNIX_SECRET_ENV="$SB/dup" -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "duplicate_mapping: a name that appears twice gets the later item" \
    '[[ $rc == 0 && $(proxy_token) == mapped-secret-1 ]]'

run RAVNIX_SECRET_ENV="$SB/no-such-table" -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "missing_table: a table that is not there exits 1 and starts nothing" \
    '[[ $rc == 1 && $err == *EXAMPLE_TOKEN* && $err == *ravnix.shell.secretEnv* && -z $log ]] && ! ran_proxy'

# ── extra headers ──────────────────────────────────────────────────────────
run EXAMPLE_TOKEN=env-secret-2 -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp \
    --header x-one 1 --header x-two "two words" --header x-empty "" --header x-dash --looks-like-option
check "headers_in_order: extra headers reach mcp-proxy as -H KEY VALUE, in order, with their values intact" \
    '[[ $rc == 0 && $(proxy_argv) == "--transport|streamablehttp|-H|x-one|1|-H|x-two|two words|-H|x-empty||-H|x-dash|--looks-like-option|https://mcp.example.test/mcp|" ]]'

run EXAMPLE_TOKEN=env-secret-2 -- --url https://mcp.example.test/mcp --header x-a v --token-var EXAMPLE_TOKEN
check "options_in_any_order: --url, --header and --token-var may come in any order" \
    '[[ $rc == 0 && $(proxy_token) == env-secret-2 && $(proxy_argv) == "--transport|streamablehttp|-H|x-a|v|https://mcp.example.test/mcp|" ]]'

# ── errors: nothing started, mcp-proxy not run ─────────────────────────────
run RBW_LOCKED=1 -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "locked_vault: a locked vault exits 75, names ai-unlock, never calls rbw get and starts no mcp-proxy" \
    '[[ $rc == 75 && $err == "ravnix-mcp-bridge: the vault is locked; unlock it with ai-unlock" && $log == "rbw unlocked" ]] && ! ran_proxy'

run -- --token-var MISSING_TOKEN --url https://mcp.example.test/mcp
check "unmapped_token: a name that is not in the environment or the table exits 1 and names ravnix.shell.secretEnv" \
    '[[ $rc == 1 && $err == *MISSING_TOKEN* && $err == *ravnix.shell.secretEnv* && -z $log ]] && ! ran_proxy'

run PATH="$SB/onlymp:$TOOLS" -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "rbw_missing: without rbw the bridge exits 1, says so and starts no mcp-proxy" \
    '[[ $rc == 1 && $err == *"rbw is not installed"* ]] && ! ran_proxy'

run PATH="$SB/onlymp:$TOOLS" RAVNIX_RBW="$SB/bin/rbw" -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "rbw_pinned_path: an absolute RAVNIX_RBW is used even when rbw is not on the PATH" \
    '[[ $rc == 0 && $(proxy_token) == mapped-secret-1 ]] && asked "rbw unlocked" && asked "rbw get -- Mapped item"'

run RAVNIX_RBW="$SB/no-such-rbw" -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "rbw_pinned_missing: a missing absolute RAVNIX_RBW exits 1 and does not fall back to the PATH" \
    '[[ $rc == 1 && $err == *"rbw is not installed"* && -z $log ]] && ! ran_proxy'

run -- --token-var FAIL_TOKEN --url https://mcp.example.test/mcp
check "rbw_fails: a failed rbw get exits 1, says so and starts no mcp-proxy" \
    '[[ $rc == 1 && $err == *"could not read"* && $err == *FAIL_TOKEN* ]] && asked "rbw get -- Fail item" && ! ran_proxy'

run -- --token-var SPILL_TOKEN --url https://mcp.example.test/mcp
check "rbw_spill: what rbw writes to stderr when it fails is not passed on" \
    '[[ $rc == 1 && $err != *spill-secret* && $out != *spill-secret* ]] && ! ran_proxy'

run -- --token-var EMPTY_TOKEN --url https://mcp.example.test/mcp
check "empty_item: an empty item exits 1, says so and starts no mcp-proxy" \
    '[[ $rc == 1 && $err == *EMPTY_TOKEN* && $err == *empty* ]] && asked "rbw get -- Empty item" && ! ran_proxy'

run PATH="$SB/onlyrbw:$TOOLS" EXAMPLE_TOKEN=env-secret-2 -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "proxy_missing: without mcp-proxy the exec fails, and there is nothing else to do" \
    '[[ $rc == 127 && $err == *mcp-proxy* ]]'

run EXAMPLE_TOKEN=env-secret-2 MCP_PROXY_RC=7 -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp
check "exit_status: the exit status of mcp-proxy is the bridge's" '[[ $rc == 7 ]]'

# ── no leak of the token ───────────────────────────────────────────────────
: >"$SB/log"; : >"$SB/rbw.argv"; : >"$SB/seen"; rm -f "$SB"/out.*;
env -i HOME="$SB/home" RAVNIX_MCP_PROXY=mcp-proxy RAVNIX_RBW=rbw PATH="$SB/bin:$TOOLS" LOG="$SB/log" RBW_ARGV="$SB/rbw.argv" SEEN="$SB/seen" OUT="$SB/out" \
    "$BASH_BIN" -x "$SUT" --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp >"$SB/stdout" 2>"$SB/stderr" </dev/null
rc=$?
out=$(<"$SB/stdout") err=$(<"$SB/stderr") log=$(<"$SB/log")
check "no_leak_under_x: under bash -x the token is in no stderr line, no output, no argv, no cmdline and no rbw argument" \
    '[[ $rc == 0 && $(proxy_token) == mapped-secret-1 && $err != *mapped-secret-1* && $out != *mapped-secret-1* && $(proxy_argv) != *mapped-secret-1* && $(proxy_cmdline) != *mapped-secret-1* ]] && ! grep -qaF mapped-secret-1 "$SB/log" "$SB/rbw.argv"'
check "trace_off_before_read: tracing is off first, and the trace was on at the start" \
    '[[ $err == *"+ set +x +T"* && $err != *"rbw get -- Mapped item"* ]]'

: >"$SB/log"; : >"$SB/rbw.argv"; : >"$SB/seen"; rm -f "$SB"/out.*;
env -i HOME="$SB/home" RAVNIX_MCP_PROXY=mcp-proxy RAVNIX_RBW=rbw PATH="$SB/bin:$TOOLS" LOG="$SB/log" RBW_ARGV="$SB/rbw.argv" SEEN="$SB/seen" OUT="$SB/out" \
    EXAMPLE_TOKEN=env-secret-2 "$BASH_BIN" -x "$SUT" --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp >"$SB/stdout" 2>"$SB/stderr" </dev/null
rc=$?
out=$(<"$SB/stdout") err=$(<"$SB/stderr") log=$(<"$SB/log")
check "no_leak_env_under_x: under bash -x a token from the environment is in no stderr line, no output, no argv and no cmdline" \
    '[[ $rc == 0 && $(proxy_token) == env-secret-2 && $err != *env-secret-2* && $out != *env-secret-2* && $(proxy_argv) != *env-secret-2* && $(proxy_cmdline) != *env-secret-2* ]] && ! grep -qaF env-secret-2 "$SB/log" "$SB/rbw.argv"'

: >"$SB/log"; : >"$SB/rbw.argv"; : >"$SB/seen"; rm -f "$SB"/out.*;
env -i HOME="$SB/home" RAVNIX_MCP_PROXY=mcp-proxy RAVNIX_RBW=rbw PATH="$SB/bin:$TOOLS" LOG="$SB/log" RBW_ARGV="$SB/rbw.argv" SEEN="$SB/seen" OUT="$SB/out" \
    SHELLOPTS=xtrace EXAMPLE_TOKEN=env-secret-2 "$BASH_BIN" "$SUT" --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp >"$SB/stdout" 2>"$SB/stderr" </dev/null
rc=$?
out=$(<"$SB/stdout") err=$(<"$SB/stderr") log=$(<"$SB/log")
check "no_leak_shellopts: with SHELLOPTS=xtrace the token is in no stderr line, no output, no argv and no cmdline" \
    '[[ $rc == 0 && $(proxy_token) == env-secret-2 && $err != *env-secret-2* && $out != *env-secret-2* && $(proxy_argv) != *env-secret-2* && $(proxy_cmdline) != *env-secret-2* ]] && ! grep -qaF env-secret-2 "$SB/log" "$SB/rbw.argv"'

# ── usage ──────────────────────────────────────────────────────────────────
run --
check "no_args: usage on stderr, exit 2" '[[ $rc == 2 && $err == "usage: ravnix-mcp-bridge"* && -z $out ]] && ! ran_proxy'

run -- --token-var EXAMPLE_TOKEN
check "missing_url: usage on stderr, exit 2" '[[ $rc == 2 && $err == "usage: ravnix-mcp-bridge"* ]] && ! ran_proxy'

run -- --url https://mcp.example.test/mcp
check "missing_token_var: usage on stderr, exit 2" '[[ $rc == 2 && $err == "usage: ravnix-mcp-bridge"* ]] && ! ran_proxy'

run -- --token-var EXAMPLE_TOKEN --url
check "--url with no value: usage, exit 2" '[[ $rc == 2 && $err == "usage: ravnix-mcp-bridge"* ]] && ! ran_proxy'

run -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp --header x-one
check "--header with one value: usage, exit 2" '[[ $rc == 2 && $err == "usage: ravnix-mcp-bridge"* ]] && ! ran_proxy'

run -- --token-var EXAMPLE_TOKEN --url https://mcp.example.test/mcp --bogus
check "unknown option: usage, exit 2" '[[ $rc == 2 && $err == "usage: ravnix-mcp-bridge"* ]] && ! ran_proxy'

run -- --token-var 1BAD --url https://mcp.example.test/mcp
check "bad token variable name: usage, exit 2" '[[ $rc == 2 && $err == "usage: ravnix-mcp-bridge"* ]] && ! ran_proxy'

run -- --token-var EXAMPLE_TOKEN --url ""
check "empty URL: usage, exit 2" '[[ $rc == 2 && $err == "usage: ravnix-mcp-bridge"* ]] && ! ran_proxy'

run -- --help
check "--help prints the usage on stdout, exit 0" '[[ $rc == 0 && $out == "usage: ravnix-mcp-bridge"* && -z $err ]] && ! ran_proxy'

printf '\n%d passed, %d failed\n' "$pass" "$fail"
((fail == 0))
