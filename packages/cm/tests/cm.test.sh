#!/usr/bin/env bash
# Tests for cm (packages/cm), run by the check bin-cm. rbw and claude are
# stand-ins that log what they are asked and record what they receive. The
# cases that matter most are the negative ones: a locked vault is an exit 75
# and never a prompt, an inherited ANTHROPIC_API_KEY is removed, a key reaches
# no command line, no log and no trace, and --deepseek is only a mode when it
# is the first word.
#
# CM_UNDER_TEST=<file> tests another copy; by default it is the cm on the PATH.

# The checks are eval'd, so their $ expand at check time (SC2016), and the
# variables they read are set outside them (SC2034).
# shellcheck disable=SC2016,SC2034

set -uo pipefail

sut_arg=${CM_UNDER_TEST:-$(type -P cm || true)}
SUT=$(readlink -f -- "$sut_arg" 2>/dev/null || printf '%s' "$sut_arg")
BASH_BIN=$(type -P bash)
SB=$(mktemp -d "${TMPDIR:-/tmp}/cm-test.XXXXXX")
trap 'rm -r -- "$SB"' EXIT

pass=0 fail=0
ok()  { printf '  \e[32m✓\e[0m %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf '  \e[31m✗\e[0m %s\n%s\n' "$1" "$2"; fail=$((fail + 1)); }

mkdir -p "$SB/bin" "$SB/home" "$SB/tools" "$SB/onlyclaude"
# The tools the stand-ins need, found once; the PATH of a run is the stand-ins
# and these.
TOOLS="$SB/tools"
for t in env grep cat tr sort; do ln -s "$(type -P "$t")" "$TOOLS/$t"; done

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
        # What this child of cm could see of the key settings.
        env | grep -E '^(ANTHROPIC_AUTH_TOKEN|MINIMAX_API_KEY|DEEPSEEK_API_KEY|ANTHROPIC_BASE_URL)=' >>"$SEEN" || true
        case $3 in
            "MiniMax item") printf 'minimax-secret-1\n' ;;
            "DeepSeek item") printf 'deepseek-secret-2\n' ;;
            "-Dash item") printf 'dash-secret-3\n' ;;
            "Empty item") ;;
            "Fail item") exit 1 ;;
            "Spill item") printf 'rbw-stderr-spill-secret\n' >&2; exit 1 ;;
            *) exit 1 ;;
        esac ;;
    *) exit 0 ;;
esac
STUB
# The command: records its argv (NUL-separated, and its own command line from
# /proc) and its environment. Its exit code comes from CLAUDE_RC.
stub "$SB/bin" claude <<'STUB'
#!/usr/bin/env bash
printf '%s\0' "$@" >"$OUT.argv"
tr '\0' ' ' </proc/$$/cmdline >"$OUT.cmdline"
env | sort >"$OUT.env"
exit "${CLAUDE_RC:-0}"
STUB
ln -s "$SB/bin/claude" "$SB/onlyclaude/claude"

# run [ENV=VAL ...] -- ARGS: runs cm with the stand-ins; sets $rc, $out, $err
# and $log (what rbw was asked).
run() {
    local envs=()
    while [[ $1 != -- ]]; do envs+=("$1"); shift; done
    shift
    : >"$SB/log"; : >"$SB/rbw.argv"; : >"$SB/seen"; rm -f "$SB"/out.*
    env -i HOME="$SB/home" PATH="$SB/bin:$TOOLS" LOG="$SB/log" RBW_ARGV="$SB/rbw.argv" SEEN="$SB/seen" OUT="$SB/out" \
        "${envs[@]}" "$BASH_BIN" "$SUT" "$@" >"$SB/stdout" 2>"$SB/stderr" </dev/null
    rc=$?
    out=$(<"$SB/stdout") err=$(<"$SB/stderr") log=$(<"$SB/log")
}
check() { if eval "$2"; then ok "$1"; else bad "$1" "    rc: $rc
    out: ${out:0:400}
    err: ${err:0:600}
    log: ${log:0:400}"; fi; }
asked() { grep -qxF -- "$1" "$SB/log"; }
ran_claude() { [[ -e $SB/out.argv ]]; }
child_argv() { if [[ -r $SB/out.argv ]]; then tr '\0' '|' <"$SB/out.argv"; fi; }
child_cmdline() { if [[ -r $SB/out.cmdline ]]; then cat "$SB/out.cmdline"; fi; }
# The ANTHROPIC_*, compact-window and auto-mode-server lines of the claude environment, sorted.
claude_vars() {
    [[ -r $SB/out.env ]] || return 0
    grep -E '^(ANTHROPIC_|CLAUDE_CODE_AUTO_COMPACT_WINDOW=|CLAUDE_CODE_AUTO_MODE_SERVER=)' "$SB/out.env" | sort || true
}
has_compact_window() { grep -q '^CLAUDE_CODE_AUTO_COMPACT_WINDOW=' "$SB/out.env" 2>/dev/null; }
env_prefix() { [[ -r $SB/out.env ]] && grep -qE -- "^$1" "$SB/out.env"; }

expected_minimax=$(
    printf '%s\n' \
        'ANTHROPIC_AUTH_TOKEN=minimax-secret-1' \
        'ANTHROPIC_BASE_URL=https://api.minimax.io/anthropic' \
        'ANTHROPIC_DEFAULT_FABLE_MODEL=MiniMax-M4[1m]' \
        'ANTHROPIC_DEFAULT_HAIKU_MODEL=MiniMax-M3.1-Flash[1m]' \
        'ANTHROPIC_DEFAULT_OPUS_MODEL=DeepSeek-Flash[1m]' \
        'ANTHROPIC_DEFAULT_SONNET_MODEL=DeepSeek-Flash[1m]' \
        'ANTHROPIC_MODEL=DeepSeek-Flash[1m]' \
        'CLAUDE_CODE_AUTO_COMPACT_WINDOW=524288' \
        'CLAUDE_CODE_AUTO_MODE_SERVER=0' | sort
)
expected_minimax_k=${expected_minimax/minimax-secret-1/k}
expected_minimax_own=${expected_minimax/minimax-secret-1/own-key}
expected_minimax_env=${expected_minimax/minimax-secret-1/env-secret-4}
expected_deepseek=$(
    printf '%s\n' \
        'ANTHROPIC_AUTH_TOKEN=deepseek-secret-2' \
        'ANTHROPIC_BASE_URL=https://api.deepseek.com/anthropic' \
        'ANTHROPIC_DEFAULT_FABLE_MODEL=deepseek-flash' \
        'ANTHROPIC_DEFAULT_HAIKU_MODEL=deepseek-flash' \
        'ANTHROPIC_DEFAULT_OPUS_MODEL=deepseek-flash' \
        'ANTHROPIC_DEFAULT_SONNET_MODEL=deepseek-flash' \
        'ANTHROPIC_MODEL=deepseek-flash' \
        'CLAUDE_CODE_AUTO_MODE_SERVER=0' | sort
)
expected_deepseek_d=${expected_deepseek/deepseek-secret-2/d}
expected_deepseek_own=${expected_deepseek/deepseek-secret-2/own-deepseek-key}

echo "cm"

# ── the two modes ──────────────────────────────────────────────────────────
run CM_MINIMAX_ITEM="MiniMax item" --
check "cm_minimax_env: the default run exports exactly the nine MiniMax values, the key from the table" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_minimax" && ! -s $SB/seen ]] && asked "rbw unlocked" && asked "rbw get -- MiniMax item"'

run CM_DEEPSEEK_ITEM="DeepSeek item" CLAUDE_CODE_AUTO_COMPACT_WINDOW=999 -- --deepseek -p x
check "cm_deepseek_mode: --deepseek drops the flag, sets the DeepSeek base, the models and the auto mode bypass, and no compact window" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_deepseek" && $(child_argv) == "-p|x|" ]] && ! has_compact_window && asked "rbw get -- DeepSeek item" && ! asked "rbw get -- MiniMax item"'

# ── the key's sources ──────────────────────────────────────────────────────
run CM_MINIMAX_ITEM="Nonexistent item" MINIMAX_API_KEY=k --
check "cm_env_key_wins: MINIMAX_API_KEY wins over rbw, which is never called" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_minimax_k" && ! -s $SB/log && -z $log ]]'

run CM_DEEPSEEK_ITEM="Nonexistent item" DEEPSEEK_API_KEY=d -- --deepseek -p x
check "cm_deepseek_env_key_wins: DEEPSEEK_API_KEY wins over rbw, which is never called" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_deepseek_d" && ! -s $SB/log && -z $log ]]'

run CM_DEEPSEEK_ITEM="DeepSeek item" MINIMAX_API_KEY=k -- --deepseek -p x
check "cm_deepseek_ignores_minimax_key: --deepseek reads the DeepSeek item, not MINIMAX_API_KEY" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_deepseek" ]] && asked "rbw get -- DeepSeek item" && ! env_prefix "MINIMAX_API_KEY="'

run CM_MINIMAX_ITEM="MiniMax item" DEEPSEEK_API_KEY=d --
check "cm_minimax_ignores_deepseek_key: the MiniMax mode reads the MiniMax item, not DEEPSEEK_API_KEY" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_minimax" ]] && asked "rbw get -- MiniMax item" && ! env_prefix "DEEPSEEK_API_KEY="'

run CM_MINIMAX_ITEM="MiniMax item" MINIMAX_API_KEY= --
check "cm_empty_env_key_reads_rbw: a set-but-empty MINIMAX_API_KEY falls back to the Bitwarden item" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_minimax" ]] && asked "rbw get -- MiniMax item"'

run CM_DEEPSEEK_ITEM="DeepSeek item" DEEPSEEK_API_KEY= -- --deepseek -p x
check "cm_empty_deepseek_key_reads_rbw: a set-but-empty DEEPSEEK_API_KEY falls back to the Bitwarden item" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_deepseek" ]] && asked "rbw get -- DeepSeek item"'

run CM_MINIMAX_ITEM="-Dash item" --
check "cm_dash_item: an item whose name starts with a dash is read with rbw get --" \
    '[[ $rc == 0 ]] && claude_vars | grep -qxF "ANTHROPIC_AUTH_TOKEN=dash-secret-3" && asked "rbw get -- -Dash item"'

# ── what reaches claude ────────────────────────────────────────────────────
run CM_MINIMAX_ITEM="MiniMax item" ANTHROPIC_API_KEY=x -- -p hi
check "cm_api_key_unset: an inherited ANTHROPIC_API_KEY is not in the claude environment" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_minimax" ]] && ! env_prefix "ANTHROPIC_API_KEY="'

run CM_MINIMAX_ITEM="Nonexistent item" MINIMAX_API_KEY=own-key DEEPSEEK_API_KEY=other-key \
    CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_USE_VERTEX=1 CLAUDE_CODE_USE_FOUNDRY=1 \
    ANTHROPIC_CUSTOM_HEADERS='X-Leak: 1' ANTHROPIC_SMALL_FAST_MODEL=stale-model --
check "cm_env_hygiene: the claude environment has neither API key variable and no provider, header or small-fast override" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_minimax_own" && ! -s $SB/log ]] && ! env_prefix "MINIMAX_API_KEY=" && ! env_prefix "DEEPSEEK_API_KEY=" && ! env_prefix "CLAUDE_CODE_USE_BEDROCK=" && ! env_prefix "CLAUDE_CODE_USE_VERTEX=" && ! env_prefix "CLAUDE_CODE_USE_FOUNDRY=" && ! env_prefix "ANTHROPIC_CUSTOM_HEADERS=" && ! env_prefix "ANTHROPIC_SMALL_FAST_MODEL="'

run CM_DEEPSEEK_ITEM="Nonexistent item" MINIMAX_API_KEY=other-key DEEPSEEK_API_KEY=own-deepseek-key \
    CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_USE_VERTEX=1 CLAUDE_CODE_USE_FOUNDRY=1 \
    ANTHROPIC_CUSTOM_HEADERS='X-Leak: 1' ANTHROPIC_SMALL_FAST_MODEL=stale-model -- --deepseek -p x
check "cm_deepseek_env_hygiene: the DeepSeek claude environment has neither API key variable and no provider, header or small-fast override" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_deepseek_own" && ! -s $SB/log ]] && ! env_prefix "MINIMAX_API_KEY=" && ! env_prefix "DEEPSEEK_API_KEY=" && ! env_prefix "CLAUDE_CODE_USE_BEDROCK=" && ! env_prefix "CLAUDE_CODE_USE_VERTEX=" && ! env_prefix "CLAUDE_CODE_USE_FOUNDRY=" && ! env_prefix "ANTHROPIC_CUSTOM_HEADERS=" && ! env_prefix "ANTHROPIC_SMALL_FAST_MODEL="'

run CM_MINIMAX_ITEM="MiniMax item" ANTHROPIC_AUTH_TOKEN=stale-token \
    ANTHROPIC_BASE_URL=https://stale.example/anthropic ANTHROPIC_MODEL=stale-model \
    ANTHROPIC_DEFAULT_FABLE_MODEL=stale-model CLAUDE_CODE_AUTO_MODE_SERVER=1 -- -p hi
check "cm_inherited_anthropic_overridden: an inherited token, base URL and model are overridden in MiniMax mode" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_minimax" ]]'

run CM_DEEPSEEK_ITEM="DeepSeek item" ANTHROPIC_AUTH_TOKEN=stale-token \
    ANTHROPIC_BASE_URL=https://stale.example/anthropic ANTHROPIC_MODEL=stale-model \
    ANTHROPIC_DEFAULT_FABLE_MODEL=stale-model CLAUDE_CODE_AUTO_MODE_SERVER=1 -- --deepseek -p x
check "cm_inherited_anthropic_overridden_deepseek: an inherited token, base URL and model are overridden in DeepSeek mode" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_deepseek" ]]'

run CM_MINIMAX_ITEM="MiniMax item" CLAUDE_RC=7 -- -p hi
check "cm_exit_status: the exit status of claude is the command's" '[[ $rc == 7 ]]'

run CM_MINIMAX_ITEM="MiniMax item" -- --model DeepSeek-Flash -p "a  b" "" "--deepseek"
check "cm_args_verbatim: every argument reaches claude verbatim, a later --deepseek included and no mode" \
    '[[ $rc == 0 && $(child_argv) == "--model|DeepSeek-Flash|-p|a  b||--deepseek|" && $(claude_vars) == "$expected_minimax" ]]'

# ── errors: nothing started, claude not run ────────────────────────────────
run --
check "cm_item_missing: with no minimax item, exit 1 and a message naming ravnix.scripts.cm.minimaxItem" \
    '[[ $rc == 1 && $err == "cm: set ravnix.scripts.cm.minimaxItem in your flake" && ! -s $SB/log ]] && ! ran_claude'

run -- --deepseek
check "cm_deepseek_item_missing: with no deepseek item, exit 1 and a message naming the options" \
    '[[ $rc == 1 && $err == "cm: set ravnix.scripts.cm.deepseekItem in your flake" && ! -s $SB/log ]] && ! ran_claude'

run CM_MINIMAX_ITEM="MiniMax item" RBW_LOCKED=1 --
check "cm_vault_locked: a locked vault exits 75, names ai-unlock, never calls rbw get and asks for no password" \
    '[[ $rc == 75 && $err == "cm: the vault is locked or rbw is not logged in; unlock it with ai-unlock" && $log == "rbw unlocked" ]] && ! ran_claude'

run CM_MINIMAX_ITEM="Fail item" --
check "cm_rbw_fails: a failed rbw get exits 1, says so and does not run claude" \
    '[[ $rc == 1 && $err == "cm: could not read the key from rbw" ]] && asked "rbw get -- Fail item" && ! ran_claude'

run CM_MINIMAX_ITEM="Spill item" --
check "cm_rbw_spill: what rbw writes to stderr when it fails is not passed on" \
    '[[ $rc == 1 && $err == "cm: could not read the key from rbw" && $err != *spill-secret* && $out != *spill-secret* ]] && ! ran_claude'

run CM_MINIMAX_ITEM="Empty item" --
check "cm_rbw_empty: an empty item exits 1, says so and does not run claude" \
    '[[ $rc == 1 && $err == "cm: could not read the key from rbw" ]] && ! ran_claude'

run PATH="$SB/onlyclaude:$TOOLS" CM_MINIMAX_ITEM="MiniMax item" --
check "cm_rbw_missing: without rbw, exit 1 and claude is not run" \
    '[[ $rc == 1 && $err == *"rbw"* ]] && ! ran_claude'

# ── no leak of the key ─────────────────────────────────────────────────────
: >"$SB/log"; : >"$SB/rbw.argv"; : >"$SB/seen"; rm -f "$SB"/out.*;
env -i HOME="$SB/home" PATH="$SB/bin:$TOOLS" LOG="$SB/log" RBW_ARGV="$SB/rbw.argv" SEEN="$SB/seen" OUT="$SB/out" \
    CM_MINIMAX_ITEM="MiniMax item" "$BASH_BIN" -x "$SUT" -p hi >"$SB/stdout" 2>"$SB/stderr" </dev/null
rc=$?
out=$(<"$SB/stdout") err=$(<"$SB/stderr") log=$(<"$SB/log")
check "cm_no_leak: under bash -x the key is in no stderr line, no argv and no rbw argument" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_minimax" ]] && [[ $err != *minimax-secret-1* && $out != *minimax-secret-1* ]] && [[ $(child_argv) != *minimax-secret-1* && $(child_cmdline) != *minimax-secret-1* ]] && ! grep -qaF minimax-secret-1 "$SB/log" "$SB/rbw.argv"'

check "cm_no_leak: tracing is off before the key is read, and the trace was on at the start" \
    '[[ $err == *"+ set +x +T"* && $err != *"rbw get -- MiniMax item"* ]]'

# The environment path: the key is already in the caller's environment.
: >"$SB/log"; : >"$SB/rbw.argv"; : >"$SB/seen"; rm -f "$SB"/out.*;
env -i HOME="$SB/home" PATH="$SB/bin:$TOOLS" LOG="$SB/log" RBW_ARGV="$SB/rbw.argv" SEEN="$SB/seen" OUT="$SB/out" \
    MINIMAX_API_KEY=env-secret-4 "$BASH_BIN" -x "$SUT" -p hi >"$SB/stdout" 2>"$SB/stderr" </dev/null
rc=$?
out=$(<"$SB/stdout") err=$(<"$SB/stderr") log=$(<"$SB/log")
check "cm_no_leak_env: under bash -x the key from MINIMAX_API_KEY is in no stderr line, no stdout, no argv and no rbw argument" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_minimax_env" && $err == *"+ set +x +T"* ]] && [[ $err != *env-secret-4* && $out != *env-secret-4* ]] && [[ $(child_argv) != *env-secret-4* && $(child_cmdline) != *env-secret-4* ]] && ! grep -qaF env-secret-4 "$SB/log" "$SB/rbw.argv"'

: >"$SB/log"; : >"$SB/rbw.argv"; : >"$SB/seen"; rm -f "$SB"/out.*;
env -i HOME="$SB/home" PATH="$SB/bin:$TOOLS" LOG="$SB/log" RBW_ARGV="$SB/rbw.argv" SEEN="$SB/seen" OUT="$SB/out" \
    SHELLOPTS=xtrace MINIMAX_API_KEY=env-secret-4 "$BASH_BIN" "$SUT" -p hi >"$SB/stdout" 2>"$SB/stderr" </dev/null
rc=$?
out=$(<"$SB/stdout") err=$(<"$SB/stderr") log=$(<"$SB/log")
check "cm_no_leak_env_shellopts: with SHELLOPTS=xtrace the key from MINIMAX_API_KEY is in no stderr line, no stdout, no argv and no rbw argument" \
    '[[ $rc == 0 && $(claude_vars) == "$expected_minimax_env" && $err == *"+ set +x +T"* ]] && [[ $err != *env-secret-4* && $out != *env-secret-4* ]] && [[ $(child_argv) != *env-secret-4* && $(child_cmdline) != *env-secret-4* ]] && ! grep -qaF env-secret-4 "$SB/log" "$SB/rbw.argv"'

printf '\n%d passed, %d failed\n' "$pass" "$fail"
((fail == 0))
