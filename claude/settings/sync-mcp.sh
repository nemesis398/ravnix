#!/usr/bin/env bash
# sync-mcp.sh: puts ravnix's MCP servers into Claude Code's user-scope
# config, an activation step of homeModules.claude-code (claude/README.md).
#
#   sync-mcp.sh CONFIG STATE SERVERS [STORE [LEGACY [PROJECTS]]]
#
# CONFIG is Claude Code's own config file (~/.claude.json, or
# <configDir>/.claude.json when the config directory is not ~/.claude),
# STATE the file where this step records which servers it put in, SERVERS a
# JSON object of ravnix's servers by name, each the JSON object that Claude
# Code's mcpServers holds, STORE the Nix store (default /nix/store), and
# LEGACY the path of the old <configDir>/.config.json (none: not checked),
# and PROJECTS a JSON object of ravnix's servers by project, each key an
# absolute directory and each value an object like SERVERS (none: no project
# declares any).
#
# Why not home-manager's programs.claude-code.mcpServers: it renders the
# servers into a plugin of its own, which Claude Code reports in the scope
# "plugin" under the name plugin:hm:NAME, and whose tools are called
# mcp__plugin_hm_NAME__TOOL instead of mcp__NAME__TOOL. Every permission rule
# and skill that names a server's tools would stop matching. A server in the
# user scope, which is where `claude mcp add --scope user` puts one, keeps
# its name and its tools, and `claude mcp remove` and `claude mcp get` work
# on it.
#
# What it does: removes from CONFIG's mcpServers the servers STATE names
# that SERVERS no longer declares, puts every server of SERVERS in, replacing
# a server of the same name whole, and records the names of SERVERS in STATE.
# Every other server (one that `claude mcp add` wrote) and every other key
# stays as it was, and a second run changes nothing. A server is told as
# ravnix's by its name in STATE, since Claude Code may drop a marker inside
# the entry; a file of STATE lost means that servers dropped from SERVERS
# afterwards stay until `claude mcp remove`.
#
# The same for each project of PROJECTS, in its own list
# (projects.DIR.mcpServers, the local scope): its servers go in, the ones
# STATE names for that directory and PROJECTS no longer declares go out, and
# every other server and key of the entry stays. A directory Claude Code has
# never opened has no entry yet; it gets one with only mcpServers, which
# Claude Code fills in when it opens the directory. The servers of a project
# that ravnix never declared are not touched.
#
# A file whose JSON would not change is not written at all, so its own
# layout stays too, and a run with nothing declared and nothing recorded
# neither makes CONFIG nor STATE.
#
# The values: SERVERS comes from the Nix store, and its headers and
# variables are references (`Bearer ${NAME}`) that Claude Code resolves from
# its environment; the module refuses anything else at evaluation
# (modules/options/claude.nix). This step checks only the shape, an object
# of objects.
#
# The file: a missing or empty one counts as {}, and a missing one is made
# only when there is something to add, with mode 600, as Claude Code makes
# it. An existing one keeps its mode. A symlink is followed and the file it
# names updated, unless that file is in the store, where it cannot be
# written. A config it cannot read (broken JSON, no object, an mcpServers
# that is no object) fails the step and stays as it was.
#
# Claude Code writes CONFIG too, often. How the step changes it without
# losing such a write is cas.sh, which it shares with sync-hooks.sh: Claude
# Code saves CONFIG under a lock (a directory CONFIG.lock, made with mkdir),
# re-reading the file under it, so the step takes the same lock, on CONFIG as
# given, and keeps it until the new file is in place; it also compares a copy
# before the move, for writers that take no lock. The config must be exactly
# one JSON document. What is left is two programs that take a stale lock in
# the same moment, and a writer that takes no lock and writes between the
# step's last comparison and its move (README, Known gaps).
#
# STATE is written around that: before CONFIG with the old names and the new
# ones, so that a run that dies half-way still knows every server it may
# have put in, and after it with the new ones only. STATE is always a JSON
# list of the user scope's names, the one shape that an older step, run by a
# rollback, reads. The names by project go into a second file beside it,
# claude-mcp-project-servers.json, a JSON object {DIR: [NAMES]}, written
# before and after CONFIG the same way, and before STATE each time. A STATE
# of the object shape {"user": [NAMES], "projects": {DIR: [NAMES]}}, which
# 2648bd4 wrote, still reads and is split into the two files at the next
# write. Each must be exactly one JSON document of its shape, or the step
# fails and leaves both as they were.
#
# Two places where Claude Code may not read CONFIG at all, and the step says
# so on stderr (it still writes CONFIG): with LEGACY, an old
# <configDir>/.config.json, which Claude Code 2.1.319 reads instead of CONFIG
# when it is not empty, or when it is writable and CONFIG does not exist yet;
# and with CLAUDE_CODE_CUSTOM_OAUTH_URL set, when it reads
# .claude-custom-oauth.json instead. A CONFIG that is a link into the store is
# left alone with a message as well.
#
# Tests: tests/sync-mcp.test.sh, run with bash and no arguments.

set -u

file=$1 state=$2 servers=$3 store=${4:-/nix/store} legacy=${5:-} projects=${6:-}

fail() {
    printf 'ravnix: cannot put the MCP servers into %s: %s\n' "$file" "$1" >&2
    exit 1
}

warn() {
    printf 'ravnix: %s\n' "$1" >&2
}

# cas.sh sits beside this file. ${BASH_SOURCE[0]%/*} is the name itself when
# the step is run by its bare name from its own directory, hence the ".".
here=${BASH_SOURCE[0]%/*}
[[ $here != "${BASH_SOURCE[0]}" ]] || here=.
# A failed `.` does not stop a script, and everything below needs cas.sh.
# shellcheck source=claude/settings/cas.sh
. "$here/cas.sh" || {
    printf 'ravnix: cannot load cas.sh from %s\n' "$here" >&2
    exit 1
}

jq -es 'length == 1 and (.[0] | type == "object" and all(.[]; type == "object"))' "$servers" >/dev/null 2>&1 ||
    fail "$servers holds something other than one JSON object of servers"
if [[ -n $projects ]]; then
    jq -es 'length == 1 and (.[0] | type == "object" and all(to_entries[];
        (.key | startswith("/")) and (.value | type == "object" and all(.[]; type == "object"))))' "$projects" >/dev/null 2>&1 ||
        fail "$projects holds something other than one JSON object of absolute directories to objects of servers"
else
    projects=/dev/null
fi

# The project names sit in a file of their own beside STATE (see the header).
if [[ $state == */* ]]; then pstate=${state%/*}/claude-mcp-project-servers.json
else pstate=claude-mcp-project-servers.json; fi
[[ ${state##*/} != claude-mcp-project-servers.json ]] ||
    fail "$state has the name of the file beside it that holds the project names; give the state another name"

# The state as jq: norm reads STATE, a list or the object by scope that
# 2648bd4 wrote, into {user, projects} with every list sorted and no empty
# project; tidy does the same for the project file, and join adds $b's names
# to the state's.
# shellcheck disable=SC2016  # the $ are jq's
state_jq='
def names: type == "array" and all(.[]; type == "string");
def dirs: type == "object" and all(.[]; names);
def tidy: map_values(unique) | with_entries(select(.value != []));
def norm:
  if names then {user: unique, projects: {}}
  elif type == "object" and (keys - ["projects", "user"]) == []
    and (.user // [] | names) and (.projects // {} | dirs)
  then {user: (.user // [] | unique), projects: (.projects // {} | tidy)}
  else error("no state") end;
def join($b):
  {user: (.user + $b.user),
   projects: (reduce ($b.projects | to_entries[]) as $e (.projects; .[$e.key] += $e.value))} | norm;'

# names_in FILE: STATE's names as {user, projects}, compact. users_in FILE:
# them as the file should hold them, a sorted list, unless the file is of
# the object shape. projects_in FILE: the project file's, sorted. Each fails
# unless the file is exactly one JSON document of its shape.
names_in() {
    jq -Ssec "$state_jq"' if length == 1 then .[0] | norm else error("no state") end' "$1" 2>/dev/null
}
users_in() {
    jq -Ssec "$state_jq"' if length == 1 then .[0] | if names then unique else norm end else error("no state") end' "$1" 2>/dev/null
}
projects_in() {
    jq -Ssec "$state_jq"' if length == 1 and (.[0] | dirs) then .[0] | tidy else error("no state") end' "$1" 2>/dev/null
}
bad_state="$state is not one JSON list of server names, nor an object of them by scope"
bad_pstate="$pstate is not one JSON object of project directories to lists of server names"

# The names recorded by the last run, from both files. An empty (zero-byte)
# or missing file records none.
empty='{"projects":{},"user":[]}'
prev=$empty
if [[ -s $state ]]; then
    prev=$(names_in "$state") ||
        fail "$bad_state; delete it to start over, and the servers ravnix put in earlier stay until claude mcp remove"
fi
if [[ -s $pstate ]]; then
    recorded=$(projects_in "$pstate") ||
        fail "$bad_pstate; delete it to start over, and the servers ravnix put into projects earlier stay until claude mcp remove"
    prev=$(jq -Scn --argjson a "$prev" --argjson p "$recorded" "$state_jq"' $a | join({user: [], projects: $p})') ||
        fail "cannot join the names in $state with those in $pstate"
fi
names=$(jq -Sc --slurpfile p "$projects" "$state_jq"' {user: keys, projects: ($p[0] // {} | map_values(keys))} | norm' "$servers") ||
    fail "cannot read $servers"
union=$(jq -Scn --argjson a "$prev" --argjson b "$names" "$state_jq"' $a | join($b)') ||
    fail "cannot join the names in $state with those in $servers"

# put FILE CURRENT WANT NONE: FILE with the JSON WANT, unless it holds that
# already (CURRENT), or WANT is NONE and there is no file.
put() {
    local f=$1 cur=$2 want=$3 none=$4 tmp
    [[ $cur == "$want" ]] && return 0
    [[ $want == "$none" && ! -e $f ]] && return 0
    [[ $f != */* ]] || mkdir -p -- "${f%/*}" || fail "cannot make ${f%/*}"
    tmp=$(mktemp "$f.XXXXXX") || fail "cannot write beside $f"
    if ! { printf '%s\n' "$want" >"$tmp" && mv -fT -- "$tmp" "$f"; }; then
        rm -f -- "$tmp"
        fail "cannot write $f"
    fi
}

# write_state <state as norm writes it>: the project file and then STATE
# with these names, so that a STATE of the object shape is only replaced
# once its project names are in the other file.
write_state() {
    local want=$1 cur_users='[]' cur_projects='{}' users projects
    if [[ -s $state ]]; then cur_users=$(users_in "$state") || fail "$bad_state"; fi
    if [[ -s $pstate ]]; then cur_projects=$(projects_in "$pstate") || fail "$bad_pstate"; fi
    users=$(jq -Scn --argjson s "$want" '$s.user') || fail "cannot write $state"
    projects=$(jq -Scn --argjson s "$want" '$s.projects') || fail "cannot write $pstate"
    put "$pstate" "$cur_projects" "$projects" '{}'
    put "$state" "$cur_users" "$users" '[]'
}

if ! cas_resolve "$file" "$store"; then
    warn "not putting the MCP servers into $file: it is a link into the Nix store ($cas_target), which cannot be written"
    exit 0
fi

if [[ ! -e $cas_target && $names == "$empty" ]]; then
    write_state "$names"
    exit 0
fi

# Where Claude Code may read something else (see the header).
if [[ -n $legacy && -f $legacy ]]; then
    if [[ -s $legacy ]] || { (( 0$(stat -c %a -- "$legacy") & 0222 )) && [[ ! -e $cas_target ]]; }; then
        warn "Claude Code reads $legacy instead of $file while that old file stays as it is, so the MCP servers put into $file may not show; move its content into $file or remove it"
    fi
fi
if [[ -n ${CLAUDE_CODE_CUSTOM_OAUTH_URL-} ]]; then
    warn "CLAUDE_CODE_CUSTOM_OAUTH_URL is set, and then Claude Code reads ${file%.json}-custom-oauth.json instead of $file, so the MCP servers put into $file may not show"
fi

# Before the file, so that no server in it is ever missing from the state.
if [[ $union != "$prev" ]]; then write_state "$union"; fi

# $ours[0] is the declared servers, $proj[0] the declared ones by project
# (none when PROJECTS is not given), and $prev the state of the last run.
# Position stays where it was for a server that is replaced, and a new one
# goes last. An empty mcpServers that was not there is not made, and neither
# is the entry of a project that would hold nothing.
# shellcheck disable=SC2016
filter='
# merge(old; drop; ours): the servers old, without the names in drop, with ours.
def merge($old; $drop; $ours): $old | with_entries(select(.key | IN($drop[]) | not)) + $ours;
if type != "object" then error("the config is no JSON object") else . end
| (.mcpServers // {}) as $old
| if ($old | type) != "object" then error("its mcpServers are no JSON object") else . end
| merge($old; $prev.user - ($ours[0] | keys); $ours[0]) as $new
| if $new == {} and has("mcpServers") == false then . else .mcpServers = $new end
| ($proj[0] // {}) as $decl
| reduce (($prev.projects | keys) + ($decl | keys) | unique[]) as $dir (.;
    ($decl[$dir] // {}) as $want
    | if (.projects // {} | type) != "object" then error("its projects are no JSON object") else . end
    | .projects[$dir] as $entry
    | if $entry == null then
        if $want == {} then . else .projects[$dir] = {mcpServers: $want} end
      elif ($entry | type) != "object" then error("its project \($dir) is no JSON object")
      elif ($entry.mcpServers // {} | type) != "object" then error("the mcpServers of its project \($dir) are no JSON object")
      else
        merge($entry.mcpServers // {}; ($prev.projects[$dir] // []) - ($want | keys); $want) as $new
        | if $new == {} and ($entry | has("mcpServers") | not) then . else .projects[$dir].mcpServers = $new end
      end)'

cas_apply "$file" "$filter" --argjson prev "$prev" --slurpfile ours "$servers" --slurpfile proj "$projects"

write_state "$names"
