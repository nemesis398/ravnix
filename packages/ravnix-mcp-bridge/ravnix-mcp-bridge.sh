#!/usr/bin/env bash
# ravnix-mcp-bridge: runs mcp-proxy's streamable-HTTP client with a bearer
# token from the environment or the Bitwarden vault, and the token in no
# argument of any process.
#
#   ravnix-mcp-bridge --token-var NAME --url URL [--header KEY VALUE]...
#
# NAME is an environment variable that holds the token. When it is set and
# non-empty, that value is used and rbw is not called. Otherwise NAME is looked
# up in the same table as ravnix.shell.secretEnv (the file with-secret-env
# reads: $RAVNIX_SECRET_ENV, else $XDG_CONFIG_HOME/ravnix/secret-env, else
# ~/.config/ravnix/secret-env, one NAME=item line per secret), and the item is
# read with `rbw get -- ITEM`. The vault must already be unlocked: a locked
# vault is exit 75 with a note to run ai-unlock, never a password prompt.
# Then the token is exported as API_ACCESS_TOKEN (which mcp-proxy 0.13.0 sets
# as Authorization: Bearer), and mcp-proxy is started with `exec`:
#
#   mcp-proxy --transport streamablehttp [-H KEY VALUE]... URL
#
# Tracing is turned off first, whatever bash -x, SHELLOPTS or PS4 say, and the
# token is never printed, logged or put on a command line. What rbw writes to
# stderr is thrown away, so a failing read cannot spill the token.

# Nothing below may be traced: the token is in a variable here.
set +x +T
set -uo pipefail
rbw_bin=${RAVNIX_RBW:-rbw}

say() { printf 'ravnix-mcp-bridge: %s\n' "$1" >&2; }
usage() { printf 'usage: ravnix-mcp-bridge --token-var NAME --url URL [--header KEY VALUE]...\n'; }

token_var=""
url=""
token_var_set=""
url_set=""
headers=()
while (($#)); do
    case $1 in
        --token-var)
            (($# >= 2)) || { usage >&2; exit 2; }
            token_var=$2
            token_var_set=1
            shift 2 ;;
        --url)
            (($# >= 2)) || { usage >&2; exit 2; }
            url=$2
            url_set=1
            shift 2 ;;
        --header)
            (($# >= 3)) || { usage >&2; exit 2; }
            headers+=(-H "$2" "$3")
            shift 3 ;;
        -h | --help)
            usage
            exit 0 ;;
        *)
            usage >&2
            exit 2 ;;
    esac
done
if [[ -z $token_var_set || -z $url_set || -z $token_var || -z $url ]]; then
    usage >&2
    exit 2
fi
if [[ ! $token_var =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    usage >&2
    exit 2
fi

token=""
if [[ -n ${!token_var:-} ]]; then
    token=${!token_var}
fi

if [[ -z $token ]]; then
    table=${RAVNIX_SECRET_ENV:-}
    [[ -n $table ]] || table=${XDG_CONFIG_HOME:-${HOME:-/nonexistent}/.config}/ravnix/secret-env
    if [[ ! -r $table ]]; then
        say "$token_var is not set in the environment and there is no secret table at $table; set ravnix.shell.secretEnv.$token_var in your flake"
        exit 1
    fi
    item=""
    while IFS= read -r line || [[ -n $line ]]; do
        [[ $line == "$token_var="* ]] || continue
        candidate=${line#"$token_var="}
        [[ -n $candidate ]] || continue
        item=$candidate
    done <"$table"
    unset line candidate
    if [[ -z $item ]]; then
        say "$token_var is not set in the environment and not mapped in $table; set ravnix.shell.secretEnv.$token_var in your flake"
        exit 1
    fi
    if [[ $rbw_bin == */* ]]; then
        if [[ ! -x $rbw_bin ]]; then
            say "rbw is not installed"
            exit 1
        fi
    elif ! type -P "$rbw_bin" >/dev/null; then
        say "rbw is not installed"
        exit 1
    fi
    if ! "$rbw_bin" unlocked >/dev/null 2>&1 </dev/null; then
        say "the vault is locked; unlock it with ai-unlock"
        exit 75
    fi
    if ! token=$("$rbw_bin" get -- "$item" 2>/dev/null </dev/null); then
        say "could not read $token_var from rbw"
        exit 1
    fi
    if [[ -z $token ]]; then
        say "$token_var is empty in rbw"
        exit 1
    fi
    unset item
fi
unset token_var
if [[ -z $token ]]; then
    say "the token is empty"
    exit 1
fi

# The token is read; only now set the environment. API_ACCESS_TOKEN is what
# mcp-proxy takes the bearer token from, and it is set by export, a builtin,
# so it is on no command line.
export API_ACCESS_TOKEN="$token"
unset token
# The package sets RAVNIX_MCP_PROXY and RAVNIX_RBW to its own store paths, so
# nothing has to put them on PATH; the tests point both at their stand-ins.
exec "${RAVNIX_MCP_PROXY:-mcp-proxy}" --transport streamablehttp "${headers[@]}" "$url"
