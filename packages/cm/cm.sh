#!/usr/bin/env bash
# cm: run Claude Code on the MiniMax plan, or with --deepseek on DeepSeek's
# Anthropic-compatible API.
#
#   cm [--deepseek] [CLAUDE ARGUMENTS...]
#
# The key comes from MINIMAX_API_KEY (or DEEPSEEK_API_KEY with --deepseek)
# when it is set and non-empty, otherwise from the Bitwarden item named by
# CM_MINIMAX_ITEM (or CM_DEEPSEEK_ITEM), which the module writes from
# ravnix.scripts.cm. The key is read before anything is exported, so no rbw
# child sees it, and only into a shell variable, so it reaches no command
# line. Tracing is turned off first, so bash -x leaks nothing, and an
# inherited ANTHROPIC_API_KEY is removed so it cannot override the plan's
# token.
#
# The exit status 75 means the vault is locked or rbw is not logged in; cm
# never prompts for a password itself, so a headless run fails instead of
# hanging.

# Nothing below may be traced: the key is in a variable here.
set +x +T
set -uo pipefail

say() { printf 'cm: %s\n' "$1" >&2; }

mode=minimax
if [[ ${1:-} == --deepseek ]]; then
    mode=deepseek
    shift
fi

if [[ $mode == deepseek ]]; then
    item=${CM_DEEPSEEK_ITEM:-}
    key=${DEEPSEEK_API_KEY:-}
    option=deepseekItem
else
    item=${CM_MINIMAX_ITEM:-}
    key=${MINIMAX_API_KEY:-}
    option=minimaxItem
fi

if [[ -z $key ]]; then
    if [[ -z $item ]]; then
        say "set ravnix.scripts.cm.$option in your flake"
        exit 1
    fi
    if ! type -P rbw >/dev/null; then
        say "rbw is not installed"
        exit 1
    fi
    if ! rbw unlocked >/dev/null 2>&1 </dev/null; then
        say "the vault is locked or rbw is not logged in; unlock it with ai-unlock"
        exit 75
    fi
    if ! key=$(rbw get -- "$item" 2>/dev/null </dev/null) || [[ -z $key ]]; then
        say "could not read the key from rbw"
        exit 1
    fi
fi

# The key is read; only now set the environment. unset clears what the caller
# had, so no inherited ANTHROPIC_API_KEY overrides the plan's token, the
# session sees neither mode's key outside ANTHROPIC_AUTH_TOKEN, and nothing
# sends it to another provider, adds a header or names a model the endpoint
# lacks.
unset ANTHROPIC_API_KEY MINIMAX_API_KEY DEEPSEEK_API_KEY
unset CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY
unset ANTHROPIC_CUSTOM_HEADERS ANTHROPIC_SMALL_FAST_MODEL
export ANTHROPIC_AUTH_TOKEN="$key"
unset key item option

if [[ $mode == deepseek ]]; then
    export ANTHROPIC_BASE_URL="https://api.deepseek.com/anthropic"
    export ANTHROPIC_MODEL="deepseek-flash"
    export ANTHROPIC_DEFAULT_FABLE_MODEL="deepseek-flash"
    export ANTHROPIC_DEFAULT_OPUS_MODEL="deepseek-flash"
    export ANTHROPIC_DEFAULT_SONNET_MODEL="deepseek-flash"
    export ANTHROPIC_DEFAULT_HAIKU_MODEL="deepseek-flash"
    unset CLAUDE_CODE_AUTO_COMPACT_WINDOW
else
    # The MiniMax plan serves DeepSeek V4.1 Flash too, so one endpoint covers
    # all four tiers. The session starts on the Opus tier's model.
    export ANTHROPIC_BASE_URL="https://api.minimax.io/anthropic"
    export ANTHROPIC_MODEL="DeepSeek-Flash[1m]"
    export ANTHROPIC_DEFAULT_FABLE_MODEL="MiniMax-M4[1m]"
    export ANTHROPIC_DEFAULT_OPUS_MODEL="DeepSeek-Flash[1m]"
    export ANTHROPIC_DEFAULT_SONNET_MODEL="DeepSeek-Flash[1m]"
    export ANTHROPIC_DEFAULT_HAIKU_MODEL="MiniMax-M3.1-Flash[1m]"
    export CLAUDE_CODE_AUTO_COMPACT_WINDOW="524288"
fi

# For now: neither endpoint runs auto mode's server-side safety check, so
# Claude Code refuses every action that needs it. 0 makes it check with a
# classifier request to the session's own provider instead: the provider's
# model then judges its own actions. Claude Code ignores the 0 from
# 2027-02-16; remove this line then.
export CLAUDE_CODE_AUTO_MODE_SERVER=0

exec claude "$@"
