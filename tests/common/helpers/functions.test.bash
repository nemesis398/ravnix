#!/usr/bin/env bash
# Tests for the shell functions of modules/common/bash/: the ones ported from
# the Fedora .bashrc, and ai-unlock. Each test runs the function in a fresh
# bash that has sourced the files, with stand-in tools on PATH that record
# their arguments in $scratch/calls. Run it with git, jq, file, script, awk
# and sort on PATH:
#
#   bash tests/common/helpers/functions.test.bash modules/common/bash RESERVED
#
# RESERVED is what ravnix.shell.secretEnv refuses, as functions.nix reads it
# from the option's message: the names, and each family as PREFIX*, separated
# by spaces.
#
# It prints PASS or FAIL per test and exits non-zero if any test failed.

# The test scripts hand strings to a bash -c; they are data for that shell.
# shellcheck disable=SC2016

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/tests/lib.sh
. "$here/../../../scripts/tests/lib.sh"

dir="$(cd "${1:?usage: functions.test.bash MODULE_BASH_DIR RESERVED}" && pwd)"
reserved_names="${2-}"
bin="$scratch/bin"
calls="$scratch/calls"
mkdir -p "$bin"
: >"$calls"

# A stand-in tool: records its name and arguments, one call per line with the
# arguments separated by '|', and then runs the optional body lines.
stub() {
	local name="$1"
	shift
	write_script "$bin/$name" \
		'IFS="|"; printf "%s|%s\n" "'"$name"'" "$*" >>"'"$calls"'"' \
		"$@"
}

# Runs SCRIPT in a bash that has sourced the module's files, in the current
# directory, with the stand-ins first on PATH.
run() {
	capture env PATH="$bin:$PATH" LC_ALL=C.UTF-8 XDG_CACHE_HOME="$scratch/cache" \
		HOME="$scratch/home" \
		bash -c '
			for f in "$1"/functions.bash "$1"/secrets.bash; do
				. "$f" || exit 99
			done
			# The list of secrets as scripts.nix writes it, to
			# ~/.config/ravnix/secret-env: two comment lines, then one
			# "NAME=item" a line; and the variable that names it.
			secret_list() {
				_ravnix_secrets_file=$HOME/.config/ravnix/secret-env
				mkdir -p "${_ravnix_secrets_file%/*}"
				printf "%s\n" "# Written by ravnix from ravnix.shell.secretEnv." "# No value is here." "$@" >"$_ravnix_secrets_file"
			}
			shift
			eval "$1"
		' bash "$dir" "$1" </dev/null
}

# Whether the stand-ins were called with exactly these arguments.
called() {
	grep -qxF -- "$1" "$calls" || {
		echo "  expected the call '$1'; calls were:"
		sed 's/^/    /' "$calls"
		return 1
	}
}
# Whether the stand-in NAME was never called.
not_called() {
	! grep -q -- "^$1|" "$calls" || {
		echo "  expected no call of '$1'; calls were:"
		sed 's/^/    /' "$calls"
		return 1
	}
}

# Whether the stand-ins were never called with a first word matching the
# extended regular expression $1 (a call is "name|arguments").
never_called() {
	if grep -qE -- "^($1)(\||\$)" "$calls"; then
		echo "  expected no call matching '$1'; calls were:"
		sed 's/^/    /' "$calls"
		return 1
	fi
}

setup() {
	rm -r -- "${scratch:?}/home" "${scratch:?}/cache" "${scratch:?}/work" "${scratch:?}/rbw" "${scratch:?}/configured" 2>/dev/null || true
	rm -f -- "${bin:?}"/*
	mkdir -p "$scratch/home" "$scratch/cache" "$scratch/work"
	: >"$calls"
	rm -f -- "${scratch:?}"/claude.* "${scratch:?}"/configured.*
	unset TERM_PROGRAM CLAUDECODE
	cd "$scratch/work"
}

# A repository at $1 with one commit on main.
new_repo() {
	git init -q -b main "$1"
	git -C "$1" config user.name t
	git -C "$1" config user.email t@example.org
	git -C "$1" config commit.gpgsign false
	git -C "$1" commit -q --allow-empty -m init
}

# A clone of a fresh repository, as new_repo makes it, at $2.
new_clone() {
	new_repo "$1"
	git clone -q "$1" "$2"
	git -C "$2" config user.name t
	git -C "$2" config user.email t@example.org
	git -C "$2" config commit.gpgsign false
}

# --- over ---------------------------------------------------------------

over_prints_the_lines_wider_than_eighty_with_their_numbers() {
	setup
	printf 'short\n%81s\nalso short\n%90s\n' x y >in.txt
	run 'over 80 in.txt'
	expect_status 0
	expect_lines 2
	[[ "$(printf '%s\n' "$out" | cut -c1-5)" == $'   2 \n   4 ' ]]
}

over_takes_the_width_and_reads_stdin() {
	setup
	run 'printf "abc\nabcdef\n" | over 4'
	expect_status 0
	expect_out '   2 abcdef'
	expect_lines 1
}

over_counts_a_tab_as_the_columns_it_occupies() {
	setup
	# A tab at the start occupies 8 columns, so the line is 9 wide.
	run 'printf "\tx\n" | over 8; printf "\tx\n" | over 9'
	expect_status 0
	expect_out '   1 '
	expect_lines 1
}

over_on_empty_input_prints_nothing() {
	setup
	run 'printf "" | over'
	expect_status 0
	[[ -z "$out" ]]
}

over_counts_characters_and_not_bytes() {
	setup
	# 80 umlauts are 160 bytes and 80 columns.
	run 'awk "BEGIN { for (i = 0; i < 80; i++) printf \"ä\"; print \"\" }" | over'
	expect_status 0
	[[ -z "$out" ]]
}

# --- gr, gmb, gbd, gsm, gmm ---------------------------------------------

gr_goes_to_the_root_or_below_it() {
	setup
	new_repo repo
	mkdir -p repo/sub/deeper "repo/with space"
	cd repo/sub/deeper
	run 'gr; pwd; gr sub/deeper; pwd; gr "with space"; pwd'
	expect_status 0
	[[ "$out" == "$scratch/work/repo"$'\n'"$scratch/work/repo/sub/deeper"$'\n'"$scratch/work/repo/with space" ]]
}

gr_outside_a_repository_stays_and_fails() {
	setup
	run 'gr; echo "after $?"; pwd'
	expect_status 0
	expect_said 'not a git repository'
	expect_out "$scratch/work"
	expect_no_out 'after 0'
}

gr_uses_the_builtin_cd_even_when_cd_is_something_else() {
	setup
	new_repo repo
	mkdir repo/sub
	cd repo/sub
	# cd is zd on the laptop, which would hand a missing directory to zoxide.
	run 'cd() { echo CD-CALLED; }; gr; pwd'
	expect_status 0
	expect_no_out CD-CALLED
	expect_out "$scratch/work/repo"
}

gmb_names_the_main_branch_from_origin_head() {
	setup
	new_clone up repo
	run 'cd repo && gmb'
	expect_status 0
	[[ "$out" == main ]]
}

gmb_keeps_a_slash_in_the_branch_name() {
	setup
	new_repo repo
	git -C repo update-ref refs/remotes/origin/release/1 HEAD
	git -C repo symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/release/1
	run 'cd repo && gmb'
	expect_status 0
	[[ "$out" == release/1 ]]
}

gmb_without_origin_head_says_what_to_do() {
	setup
	new_repo repo
	run 'cd repo && gmb; echo "status $?"'
	expect_said 'origin/HEAD is not set'
	expect_said 'git remote set-head origin --auto'
	expect_out 'status 1'
}

gmb_outside_a_repository_fails() {
	setup
	run 'gmb; echo "status $?"'
	expect_out 'status 1'
}

gbd_shows_what_the_branch_changed_and_not_what_main_gained() {
	setup
	new_clone up repo
	git -C repo switch -q -c topic
	echo topic >repo/topic.txt
	git -C repo add topic.txt
	git -C repo commit -q -m topic
	git -C repo switch -q main
	echo gained >repo/gained.txt
	git -C repo add gained.txt
	git -C repo commit -q -m gained
	git -C repo switch -q topic
	run 'cd repo && gbd | command cat'
	expect_status 0
	expect_out 'topic.txt'
	expect_no_out 'gained.txt'
}

gsm_switches_to_main_and_pulls() {
	setup
	new_clone up repo
	git -C repo switch -q -c topic
	git -C up commit -q --allow-empty -m "newer on the remote"
	run 'cd repo && gsm && git branch --show-current && git log -1 --format=%s'
	expect_status 0
	expect_out $'main\nnewer on the remote'
}

gmm_merges_main_into_the_branch() {
	setup
	new_clone up repo
	git -C repo switch -q -c topic
	git -C repo commit -q --allow-empty -m "on topic"
	git -C repo switch -q main
	git -C repo commit -q --allow-empty -m "on main"
	git -C repo switch -q topic
	run 'cd repo && gmm >/dev/null && git log --format=%s | tr "\n" ,'
	expect_status 0
	expect_out 'on main'
	expect_out 'on topic'
}

# --- gho ----------------------------------------------------------------

gho_builds_a_github_url_from_an_scp_remote_and_opens_it() {
	setup
	new_repo repo
	git -C repo remote add origin git@github.com:alice/proj.git
	run 'open() { echo "OPEN $1"; }; cd repo && gho'
	expect_status 0
	[[ "$out" == $'https://github.com/alice/proj/tree/main\nOPEN https://github.com/alice/proj/tree/main' ]]
}

gho_builds_a_forgejo_url_from_an_ssh_remote_and_drops_the_port() {
	setup
	new_repo repo
	git -C repo remote add origin ssh://git@forge.example.org:2222/alice/proj.git
	run 'open() { :; }; cd repo && gho'
	expect_status 0
	[[ "$out" == https://forge.example.org/alice/proj/src/branch/main ]]
}

gho_uses_blob_for_a_file_and_the_path_below_the_repository() {
	setup
	new_repo repo
	mkdir -p repo/sub
	: >repo/sub/a.txt
	git -C repo remote add origin https://github.com/alice/proj
	run 'open() { :; }; cd repo/sub && gho a.txt; gho'
	expect_status 0
	[[ "$out" == $'https://github.com/alice/proj/blob/main/sub/a.txt\nhttps://github.com/alice/proj/tree/main/sub' ]]
}

gho_takes_a_dot_for_the_directory_it_is_in() {
	setup
	new_repo repo
	mkdir -p repo/sub
	git -C repo remote add origin https://github.com/alice/proj
	run 'open() { :; }; cd repo/sub && gho .; cd .. && gho .'
	expect_status 0
	[[ "$out" == $'https://github.com/alice/proj/tree/main/sub\nhttps://github.com/alice/proj/tree/main' ]]
}

gho_escapes_spaces_in_the_path() {
	setup
	new_repo repo
	mkdir "repo/a dir"
	git -C repo remote add origin https://github.com/alice/proj
	run 'open() { :; }; cd repo && gho "a dir"'
	expect_out 'https://github.com/alice/proj/tree/main/a%20dir'
}

gho_names_the_commit_when_head_is_detached() {
	setup
	new_repo repo
	git -C repo remote add origin https://forge.example.org/alice/proj.git
	git -C repo checkout -q --detach
	run 'open() { :; }; cd repo && gho'
	expect_out "https://forge.example.org/alice/proj/src/commit/$(git -C repo rev-parse HEAD)"
}

gho_takes_another_remote() {
	setup
	new_repo repo
	git -C repo remote add origin https://github.com/alice/proj
	git -C repo remote add backup https://forge.example.org/alice/proj
	run 'open() { :; }; cd repo && gho "" backup'
	expect_out 'https://forge.example.org/alice/proj/src/branch/main'
}

gho_without_the_remote_fails_and_opens_nothing() {
	setup
	new_repo repo
	run 'open() { echo OPENED; }; cd repo && gho; echo "status $?"'
	expect_said "no remote named 'origin'"
	expect_no_out OPENED
	expect_out 'status 1'
}

gho_refuses_a_remote_url_it_cannot_read() {
	setup
	new_repo repo
	git -C repo remote add origin 'not a url'
	run 'open() { echo OPENED; }; cd repo && gho; echo "status $?"'
	expect_said 'cannot read the remote URL'
	expect_no_out OPENED
	expect_out 'status 1'
}

# --- open, sudo, sff ----------------------------------------------------

open_returns_at_once_and_stays_silent() {
	setup
	stub xdg-open 'echo noise; echo more >&2; sleep 2'
	local start=$SECONDS
	run 'open "a file.txt" https://example.org'
	expect_status 0
	[[ -z "$out" && -z "$err" ]]
	((SECONDS - start < 2))
	# The call is written by the background job; wait for it, up to 10 s,
	# instead of guessing how long a loaded builder needs.
	local _
	for _ in $(seq 100); do
		grep -qxF 'xdg-open|a file.txt|https://example.org' "$calls" && break
		sleep 0.1
	done
	called 'xdg-open|a file.txt|https://example.org'
}

sudo_nvim_with_a_file_becomes_sudoedit() {
	setup
	stub sudo
	stub sudoedit
	run 'sudo nvim /etc/hosts "/etc/a b"'
	expect_status 0
	called 'sudoedit|/etc/hosts|/etc/a b'
	not_called sudo
}

sudo_leaves_every_other_call_to_sudo() {
	setup
	stub sudo
	stub sudoedit
	run 'sudo nvim; sudo ls -l /root; sudo -u bob nvim file; sudo'
	expect_status 0
	called 'sudo|nvim'
	called 'sudo|ls|-l|/root'
	called 'sudo|-u|bob|nvim|file'
	called 'sudo|'
	not_called sudoedit
}

sff_wants_a_destination() {
	setup
	run 'sff; echo "status $?"'
	expect_out 'Usage: sff <destination>'
	expect_out 'status 1'
}

# --- zd -----------------------------------------------------------------

zd_goes_home_into_a_directory_or_asks_zoxide() {
	setup
	mkdir -p "$scratch/home/sub"
	run 'z() { echo "Z $*"; return 0; }
		zd; pwd; zd "$HOME/sub"; pwd; zd nowhere dir; pwd'
	expect_status 0
	[[ "$out" == "$scratch/home"$'\n'"$scratch/home/sub"$'\n'"Z nowhere dir"$'\n'"$scratch/home/sub" ]]
}

zd_reports_a_directory_zoxide_does_not_know() {
	setup
	run 'z() { return 1; }; zd nowhere; echo "status $?"'
	expect_out 'Error: Directory not found'
	expect_out 'status 1'
}

zd_enters_a_directory_with_an_odd_name_without_asking_zoxide() {
	setup
	mkdir -- "-odd" "a b"
	run 'z() { echo ZOXIDE; }; zd ./-odd; pwd; cd "$OLDPWD"; zd "a b"; pwd'
	expect_no_out ZOXIDE
	expect_out "$scratch/work/-odd"
	expect_out "$scratch/work/a b"
}

# --- ob, ot -------------------------------------------------------------

ob_builds_the_package_in_the_directory() {
	setup
	stub odin
	mkdir pkg
	run 'ob pkg'
	expect_status 0
	called "odin|build|.|-vet"
}

ob_names_the_output_before_or_after_the_directory() {
	setup
	stub odin
	mkdir pkg
	run 'ob -o tool pkg; ob pkg -o sub/tool; ob -o /abs/tool pkg'
	expect_status 0
	called 'odin|build|.|-vet|-out:tool'
	called "odin|build|.|-vet|-out:$scratch/work/sub/tool"
	called 'odin|build|.|-vet|-out:/abs/tool'
}

ob_wants_one_directory_and_a_name_for_o() {
	setup
	stub odin
	run 'ob a b; echo "status $?"'
	expect_said 'ob: one directory only'
	expect_out 'status 2'
	run 'ob -o; echo "status $?"'
	expect_said 'ob: -o needs a file name'
	not_called odin
}

ob_does_not_move_the_callers_directory() {
	setup
	stub odin
	mkdir pkg
	run 'ob pkg; pwd'
	expect_out "$scratch/work"
}

ot_runs_the_tests_of_the_package_or_its_tests_folder() {
	setup
	stub odin
	mkdir -p plain withdir/tests
	run 'ot plain; ot withdir'
	expect_status 0
	called 'odin|test|.'
	called 'odin|test|tests'
}

ot_with_b_builds_first_and_tests_only_when_the_build_passed() {
	setup
	stub odin 'case "$1" in build) exit 1 ;; esac'
	mkdir pkg
	run 'ot -b pkg; echo "status $?"'
	expect_out 'status 1'
	called 'odin|build|.|-vet'
	never_called 'odin\|test'
}

# --- cat ----------------------------------------------------------------

png() {
	printf '\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89' >"$1"
}

# Runs cat in a pseudo terminal (script), because it draws images only when
# stdout is a terminal.
cat_on_a_tty() {
	capture env PATH="$bin:$PATH" LC_ALL=C.UTF-8 HOME="$scratch/home" COLUMNS=100 \
		TERM_PROGRAM="${TERM_PROGRAM-}" \
		script -qec "bash -c '. \"$dir\"/functions.bash; $1'" /dev/null
}

cat_sends_text_and_pipes_to_bat() {
	setup
	stub bat
	stub chafa
	: >text.txt
	run 'cat text.txt other.txt; cat < text.txt | cat'
	expect_status 0
	called 'bat|text.txt|other.txt'
	called 'bat|'
	not_called chafa
}

cat_sends_a_text_file_on_a_terminal_to_bat_too() {
	setup
	stub bat
	stub chafa
	: >text.txt
	cat_on_a_tty 'cat text.txt'
	called 'bat|text.txt'
	not_called chafa
}

cat_draws_images_on_a_terminal_half_the_width() {
	setup
	stub bat
	stub chafa
	png a.png
	png b.png
	cat_on_a_tty 'cat a.png b.png'
	called 'chafa|-c|full|--animate=off|--scale|max|--view-size|50x|--|a.png|b.png'
	not_called bat
}

cat_forces_the_kitty_protocol_under_herdr_and_ghostty() {
	setup
	stub bat
	stub chafa
	png a.png
	TERM_PROGRAM=ghostty cat_on_a_tty 'cat a.png'
	called 'chafa|-f|kitty|-c|full|--animate=off|--scale|max|--view-size|50x|--|a.png'
	: >"$calls"
	TERM_PROGRAM=herdr cat_on_a_tty 'cat a.png'
	called 'chafa|-f|kitty|-c|full|--animate=off|--scale|max|--view-size|50x|--|a.png'
}

cat_takes_a_size_for_the_image_as_its_first_argument() {
	setup
	stub bat
	stub chafa
	png a.png
	cat_on_a_tty 'cat -s 40x20 a.png; cat --size=30 a.png'
	called 'chafa|-c|full|--animate=off|--scale|max|-s|40x20|--|a.png'
	called 'chafa|-c|full|--animate=off|--scale|max|-s|30|--|a.png'
}

cat_hands_a_mix_of_text_and_images_to_bat_whole() {
	setup
	stub bat
	stub chafa
	png a.png
	: >text.txt
	cat_on_a_tty 'cat a.png text.txt'
	called 'bat|a.png|text.txt'
	not_called chafa
}

cat_hands_a_missing_file_or_an_option_to_bat() {
	setup
	stub bat
	stub chafa
	cat_on_a_tty 'cat nothing.png; cat -n x.png'
	called 'bat|nothing.png'
	called 'bat|-n|x.png'
	not_called chafa
}

cat_without_arguments_reads_stdin_through_bat() {
	setup
	stub bat
	stub chafa
	cat_on_a_tty 'cat </dev/null'
	called 'bat|'
	not_called chafa
}

# --- ai-unlock, claude --------------------------------------------------

# A stand-in rbw whose behavior the test sets in files under $scratch/rbw/:
#   sync        its exit code ("0" by default) and sync.msg its stderr
#   unlock      its exit code ("0" by default)
#   unlocked    its exit code ("0" by default)
#   config.json what `rbw config show` prints (a default account if missing)
#   items/NAME  the secret rbw get prints for the item NAME (a missing file is
#               an item that does not exist)
# Like the real one it may read its standard input, which `get` does here:
# a caller that leaves its own input open to rbw loses it. And `get` records,
# as "rbwenv|N" in $calls, how many of A_TOKEN and B_TOKEN it finds in its own
# environment.
fake_rbw() {
	mkdir -p "$scratch/rbw/items"
	write_script "$bin/rbw" \
		'IFS="|"; printf "rbw|%s\n" "$*" >>"'"$calls"'"' \
		'r="'"$scratch"'/rbw"' \
		'case "$1" in' \
		'sync) [ -f "$r/sync.msg" ] && cat "$r/sync.msg" >&2; exit "$(cat "$r/sync" 2>/dev/null || echo 0)" ;;' \
		'unlock) exit "$(cat "$r/unlock" 2>/dev/null || echo 0)" ;;' \
		'unlocked) exit "$(cat "$r/unlocked" 2>/dev/null || echo 0)" ;;' \
		'stop-agent) exit 0 ;;' \
		'config) if [ -f "$r/config.json" ]; then cat "$r/config.json"; else printf "{\"base_url\":\"https://vault.example.org\",\"email\":\"alice@example.org\"}\n"; fi ;;' \
		'get) cat >/dev/null; printf "rbwenv|%s\n" "$(env | grep -cE "^(A|B)_TOKEN=")" >>"'"$calls"'"; shift; [ "$1" = -- ] && shift; [ -f "$r/items/$1" ] && { cat "$r/items/$1"; exit 0; }; echo "no item $1" >&2; exit 1 ;;' \
		'esac'
}

# A stand-in claude at PATH_OF_IT: it writes its environment (NUL-separated),
# its arguments (NUL-separated) and its standard input to
# $scratch/LABEL.{env,args,stdin}, logs "LABEL|ARGUMENTS" in $calls, and exits
# with the code in $scratch/LABEL.rc (0 by default).
fake_claude_at() {
	local path="$1" label="$2"
	write_script "$path" \
		'IFS="|"; printf "'"$label"'|%s\n" "$*" >>"'"$calls"'"' \
		'env -0 >"'"$scratch"'/'"$label"'.env"' \
		'printf "%s\0" "$@" >"'"$scratch"'/'"$label"'.args"' \
		'cat >"'"$scratch"'/'"$label"'.stdin"' \
		'exit "$(cat "'"$scratch"'/'"$label"'.rc" 2>/dev/null || echo 0)"'
}

# The claude a person's PATH finds: first on the stand-ins' PATH.
fake_claude() {
	fake_claude_at "$bin/claude" claude
}

# The claude that bash.nix names in _ravnix_claude_bin: another stand-in, in a
# directory that is on no PATH, so that only the function can start it. DIR
# defaults to $scratch/configured. It sets $configured to the path of the
# stand-in, and $set_bin to the shell text that assigns it the way bash.nix
# does. Its label is "configured" (see fake_claude_at); a test that reads its
# environment sets `claude_label=configured`.
fake_configured_claude() {
	configured="${1:-$scratch/configured}/claude"
	fake_claude_at "$configured" configured
	printf -v set_bin '_ravnix_claude_bin=%q' "$configured"
}

# A directory with env, cat and grep only, for the tests that must run without
# rbw or without claude on PATH while the stand-ins still find their tools.
bare_path() {
	mkdir -p "$scratch/nobin"
	ln -sf "$(command -v env)" "$scratch/nobin/env"
	ln -sf "$(command -v cat)" "$scratch/nobin/cat"
	ln -sf "$(command -v grep)" "$scratch/nobin/grep"
}

# Whether the stand-in claude had NAME=VALUE in its environment, exactly. It
# is the claude of the PATH, or the configured one when the test has set
# claude_label=configured.
claude_env_has() {
	local rec
	while IFS= read -r -d '' rec; do
		[[ $rec == "$1=$2" ]] && return 0
	done <"$scratch/${claude_label:-claude}.env"
	echo "  ${claude_label:-claude} had no $1 with that value in its environment"
	return 1
}
# Whether the stand-in claude had no variable NAME at all.
claude_env_lacks() {
	local rec
	while IFS= read -r -d '' rec; do
		if [[ $rec == "$1="* ]]; then
			echo "  ${claude_label:-claude} had $1 in its environment"
			return 1
		fi
	done <"$scratch/${claude_label:-claude}.env"
}

# The list scripts.nix writes from ravnix.shell.secretEnv to
# ~/.config/ravnix/secret-env, "NAME=item" a line in name order, for two secrets (secret_list is defined by
# run, in the shell under test).
two_secrets='secret_list "A_TOKEN=Item One" "B_TOKEN=Item Two"'

ai_unlock_unlocks_and_loads_nothing() {
	setup
	fake_rbw
	printf 'token-one\n' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run "$two_secrets"'
		ai-unlock; echo "status $?"; echo "[${A_TOKEN-unset}][${B_TOKEN-unset}]"; env | grep -cE "token-(one|two)"'
	expect_out 'status 0'
	called 'rbw|sync'
	called 'rbw|unlock'
	# Unlocking reads no item, and no secret is in the shell or its children.
	never_called 'rbw\|get'
	expect_out '[unset][unset]'
	expect_no_out 'token-'
	# It says what claude will get, by variable name.
	expect_out 'A_TOKEN B_TOKEN'
	expect_out 'claude'
}

ai_unlock_syncs_before_it_unlocks() {
	setup
	fake_rbw
	run 'secret_list; ai-unlock'
	[[ "$(grep -n '^rbw|sync' "$calls" | cut -d: -f1)" -lt "$(grep -n '^rbw|unlock' "$calls" | cut -d: -f1)" ]]
}

ai_unlock_fails_when_the_unlock_fails() {
	setup
	fake_rbw
	echo 1 >"$scratch/rbw/unlock"
	run "$two_secrets"'; ai-unlock; echo "status $?"'
	expect_out 'status 1'
	never_called 'rbw\|get'
}

ai_unlock_uses_the_cached_copy_when_the_sync_fails() {
	setup
	fake_rbw
	echo 1 >"$scratch/rbw/sync"
	echo "network is down" >"$scratch/rbw/sync.msg"
	mkdir -p "$scratch/cache/rbw"
	local db="$scratch/cache/rbw/https%3A%2F%2Fvault.example.org:alice@example.org.json"
	echo '{}' >"$db"
	run "$two_secrets"'; ai-unlock; echo "status $?"'
	expect_out 'status 0'
	expect_err 'network is down'
	expect_err 'using the cached vault copy'
	# The cache is left as it was.
	[[ -f "$db" ]]
	never_called 'rbw\|stop-agent'
}

rejected_token() {
	echo 1 >"$scratch/rbw/sync"
	printf 'rbw sync: failed to parse JSON: missing field `access_token`\n' >"$scratch/rbw/sync.msg"
}

ai_unlock_logs_in_again_when_the_refresh_token_was_rejected() {
	setup
	fake_rbw
	rejected_token
	mkdir -p "$scratch/cache/rbw"
	local db="$scratch/cache/rbw/https%3A%2F%2Fvault.example.org:alice@example.org.json"
	echo '{"stale":true}' >"$db"
	# The unlock logs in and writes a new cache, as rbw does; the stand-in
	# does it by hand once it is asked to unlock.
	run 'secret_list; rbw() { if [[ $1 == unlock ]]; then echo "{\"fresh\":true}" >"'"$db"'"; fi; command rbw "$@"; }
		ai-unlock; echo "status $?"'
	expect_out 'status 0'
	expect_err 'logging in again'
	called 'rbw|stop-agent'
	called 'rbw|unlock'
	# The new cache is the one rbw made. The dead copy is gone: once the
	# unlock worked it has nothing the user needs, and it holds the encrypted
	# vault.
	[[ "$(cat "$db")" == '{"fresh":true}' ]]
	local stale=("$db".stale-*)
	[[ ! -e "${stale[0]}" ]]
}

ai_unlock_keeps_the_dead_copy_when_the_login_fails() {
	setup
	fake_rbw
	rejected_token
	echo 1 >"$scratch/rbw/unlock"
	mkdir -p "$scratch/cache/rbw"
	local db="$scratch/cache/rbw/https%3A%2F%2Fvault.example.org:alice@example.org.json"
	echo '{"stale":true}' >"$db"
	run 'secret_list; ai-unlock; echo "status $?"'
	expect_out 'status 1'
	[[ ! -e "$db" ]]
	# Moved aside and not deleted: it is all there is until a login works.
	local stale=("$db".stale-*)
	[[ -e "${stale[0]}" && "$(cat "${stale[0]}")" == '{"stale":true}' ]]
}

ai_unlock_survives_a_missing_cache_when_the_refresh_token_was_rejected() {
	setup
	fake_rbw
	rejected_token
	run 'secret_list; ai-unlock; echo "status $?"'
	expect_out 'status 0'
	called 'rbw|unlock'
	expect_no_err 'logging in again'
}

# rbw names the cache after the server as written in its config, with the
# control characters, "/", "%" and ":" in percent form (rbw's src/dirs.rs),
# and after the email as it is.
ai_unlock_finds_the_cache_of_a_server_url_with_reserved_characters() {
	setup
	fake_rbw
	rejected_token
	printf '{"base_url":"https://vault.example.org:8443/a+b=c@d?e%%f;g,h~i","email":"al+ice@example.org"}\n' >"$scratch/rbw/config.json"
	mkdir -p "$scratch/cache/rbw"
	local db="$scratch/cache/rbw/https%3A%2F%2Fvault.example.org%3A8443%2Fa+b=c@d?e%25f;g,h~i:al+ice@example.org.json"
	echo '{"stale":true}' >"$db"
	run 'secret_list; ai-unlock; echo "status $?"'
	expect_err 'logging in again'
	[[ ! -e "$db" ]]
	local stale=("$db".stale-*)
	[[ -e "${stale[0]}" ]]
}

ai_unlock_encodes_what_is_not_ascii_the_way_rbw_does() {
	setup
	fake_rbw
	rejected_token
	printf '{"base_url":"https://vault.example.org/k\xc3\xb6ln\\t","email":"a@example.org"}\n' >"$scratch/rbw/config.json"
	mkdir -p "$scratch/cache/rbw"
	local db="$scratch/cache/rbw/https%3A%2F%2Fvault.example.org%2Fk%C3%B6ln%09:a@example.org.json"
	echo '{"stale":true}' >"$db"
	run 'secret_list; ai-unlock'
	[[ ! -e "$db" ]]
	local stale=("$db".stale-*)
	[[ -e "${stale[0]}" ]]
}

ai_unlock_names_the_default_server_when_the_config_has_none() {
	setup
	fake_rbw
	rejected_token
	printf '{"base_url":null,"email":"a@example.org"}\n' >"$scratch/rbw/config.json"
	mkdir -p "$scratch/cache/rbw"
	local db="$scratch/cache/rbw/default:a@example.org.json"
	echo '{"stale":true}' >"$db"
	run 'secret_list; ai-unlock'
	[[ ! -e "$db" ]]
}

ai_unlock_honors_the_rbw_profile() {
	setup
	fake_rbw
	rejected_token
	mkdir -p "$scratch/cache/rbw-work" "$scratch/cache/rbw"
	local name="https%3A%2F%2Fvault.example.org:alice@example.org.json"
	echo '{"profile":true}' >"$scratch/cache/rbw-work/$name"
	echo '{"default":true}' >"$scratch/cache/rbw/$name"
	run 'export RBW_PROFILE=work; secret_list; ai-unlock'
	# The profile's cache is the one moved, and the default one is left alone.
	[[ ! -e "$scratch/cache/rbw-work/$name" ]]
	[[ -e "$scratch/cache/rbw/$name" ]]
}

ai_unlock_cleans_up_the_dead_copies_of_its_own_cache_only_after_an_unlock() {
	setup
	fake_rbw
	mkdir -p "$scratch/cache/rbw"
	local name="https%3A%2F%2Fvault.example.org:alice@example.org.json"
	local db="$scratch/cache/rbw/$name"
	echo '{}' >"$db"
	echo old >"$db.stale-2026-01-01-000000"
	echo older >"$db.stale-2025-12-31-000000"
	echo other >"$scratch/cache/rbw/https%3A%2F%2Fvault.example.org:bob@example.org.json.stale-2026-01-01-000000"
	# A failed unlock keeps them.
	echo 1 >"$scratch/rbw/unlock"
	run 'secret_list; ai-unlock'
	[[ -e "$db.stale-2026-01-01-000000" && -e "$db.stale-2025-12-31-000000" ]]
	# A good one removes the copies of this account, and nothing else.
	echo 0 >"$scratch/rbw/unlock"
	run 'secret_list; ai-unlock'
	[[ ! -e "$db.stale-2026-01-01-000000" && ! -e "$db.stale-2025-12-31-000000" ]]
	[[ -e "$db" ]]
	[[ -e "$scratch/cache/rbw/https%3A%2F%2Fvault.example.org:bob@example.org.json.stale-2026-01-01-000000" ]]
}

ai_unlock_does_not_clean_up_when_there_is_no_live_cache() {
	setup
	fake_rbw
	mkdir -p "$scratch/cache/rbw"
	local db="$scratch/cache/rbw/https%3A%2F%2Fvault.example.org:alice@example.org.json"
	echo old >"$db.stale-2026-01-01-000000"
	run 'secret_list; ai-unlock'
	# An unlock that left no cache behind has not replaced the dead copy.
	[[ -e "$db.stale-2026-01-01-000000" ]]
}

ai_unlock_with_no_secrets_configured_says_so() {
	setup
	fake_rbw
	run 'secret_list; ai-unlock; echo "status $?"'
	expect_out 'status 0'
	expect_out 'ravnix.shell.secretEnv'
	called 'rbw|unlock'
}

ai_unlock_never_prints_a_secret() {
	setup
	fake_rbw
	printf 'hunter2-secret' >"$scratch/rbw/items/Item One"
	run "$two_secrets"'; ai-unlock'
	expect_no_out 'hunter2-secret'
	expect_no_err 'hunter2-secret'
	never_called 'rbw\|get'
}

# What `claude` is: a bash function and not a script on PATH. A script named
# claude would stand in front of the package that home-manager puts on PATH
# for every program, not only the interactive shell, and would have to be
# installed beside it. The function adds the secrets for the one command a
# person types, and everything else (a launcher, ssh host claude, an editor)
# runs the binary as it is.

claude_gives_the_secrets_to_claude_and_to_nothing_else() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one\n' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run "$two_secrets"'
		# (stdenv exports a `name` of its own in the build sandbox.)
		before=${name-unset}
		claude; echo "status $?"
		echo "[${A_TOKEN-unset}][${B_TOKEN-unset}]"
		# Nothing of it is in the shell, in its exported variables, or in the
		# environment of a child started afterwards.
		echo "TOKENS $({ declare -p; export -p; env; sh -c env; } | grep -cE token-\(one\|two\))"
		for v in item value entry bin line secrets; do [[ -v $v ]] && echo "LEFT $v"; done
		[[ ${name-unset} == "$before" ]] || echo "LEFT name"
		true'
	expect_out 'status 0'
	expect_out '[unset][unset]'
	expect_no_out 'LEFT'
	# No line of the shell's variables, of its exports, of its own environment
	# or of a child's holds a token.
	expect_out 'TOKENS 0'
	[[ -z "$err" ]]
	claude_env_has A_TOKEN token-one
	claude_env_has B_TOKEN token-two
	called 'rbw|unlocked'
	called 'rbw|get|--|Item One'
	called 'rbw|get|--|Item Two'
}

claude_passes_arguments_standard_input_and_the_exit_status_on() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	echo 7 >"$scratch/claude.rc"
	run "$two_secrets"'; printf "piped in\nsecond line\n" | claude -p "two words" "" --flag="a b" -- -x; echo "status $?"'
	expect_out 'status 7'
	[[ "$(cat "$scratch/claude.stdin")" == $'piped in\nsecond line' ]]
	[[ "$(tr '\0' '|' <"$scratch/claude.args")" == '-p|two words||--flag=a b|--|-x|' ]]
}

claude_passes_straight_through_inside_claude_code() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	run "$two_secrets"'; export CLAUDECODE=1 A_TOKEN=inherited; claude --version; echo "status $?"'
	expect_out 'status 0'
	# Nothing was asked of rbw, and the environment is what it was.
	never_called 'rbw'
	claude_env_has A_TOKEN inherited
	claude_env_lacks B_TOKEN
	[[ "$(tr '\0' '|' <"$scratch/claude.args")" == '--version|' ]]
}

claude_starts_without_the_secrets_when_the_vault_is_locked() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	echo 1 >"$scratch/rbw/unlocked"
	run "$two_secrets"'; claude --version; echo "status $?"'
	expect_out 'status 0'
	# It never asks for a password, never reads an item, and says what to do.
	never_called 'rbw\|(get|unlock|sync)'
	expect_err 'ai-unlock'
	expect_err 'A_TOKEN'
	expect_err 'B_TOKEN'
	claude_env_lacks A_TOKEN
	called 'claude|--version'
}

claude_starts_without_the_secrets_when_rbw_is_not_installed() {
	setup
	fake_claude
	bare_path
	run "$two_secrets"'; PATH='"$scratch/nobin:$bin"'; claude --version; echo "status $?"'
	expect_out 'status 0'
	expect_err 'ai-unlock'
	claude_env_lacks A_TOKEN
	called 'claude|--version'
}

claude_is_the_plain_binary_when_no_secrets_are_configured() {
	setup
	fake_rbw
	fake_claude
	run 'secret_list; claude --version; echo "status $?"'
	expect_out 'status 0'
	never_called 'rbw'
	[[ -z "$err" ]]
}

claude_names_an_item_it_cannot_read_and_goes_on_with_the_others() {
	setup
	fake_rbw
	fake_claude
	printf 'there' >"$scratch/rbw/items/Item One"
	run 'secret_list "A_TOKEN=Item One" "B_TOKEN=Gone"; claude; echo "status $?"'
	expect_out 'status 0'
	expect_err 'B_TOKEN'
	expect_err 'Gone'
	claude_env_has A_TOKEN there
	claude_env_lacks B_TOKEN
}

claude_passes_a_secret_on_as_it_is_and_never_evaluates_it() {
	setup
	fake_rbw
	fake_claude
	# Values a human might store: spaces, a comment, command substitutions, a
	# quote, a glob, an equals sign and a leading dash; and one with a newline.
	local odd='a b #c $(touch pwned) `touch pwned2` "q" '"'"'s'"'"' * = -x'
	printf '%s' "$odd" >"$scratch/rbw/items/Item One"
	printf 'first\nsecond' >"$scratch/rbw/items/Item Two"
	run "$two_secrets"'; claude'
	[[ ! -e pwned && ! -e pwned2 ]]
	claude_env_has A_TOKEN "$odd"
	claude_env_has B_TOKEN $'first\nsecond'
}

claude_never_puts_a_secret_on_a_command_line_or_into_a_message() {
	setup
	fake_rbw
	fake_claude
	printf 'hunter2-secret' >"$scratch/rbw/items/Item One"
	run 'secret_list "A_TOKEN=Item One" "B_TOKEN=Gone"; claude --version'
	expect_no_out 'hunter2-secret'
	expect_no_err 'hunter2-secret'
	# The stand-ins log every argument they get: item names, no values.
	! grep -q 'hunter2-secret' "$calls"
}

claude_leaves_no_loader_variable_behind_even_under_allexport() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run "$two_secrets"'; set -a; claude'
	local rec seen=0
	while IFS= read -r -d '' rec; do
		case $rec in
		name=* | item=* | value=* | entry=* | bin=* | line=* | secrets=* | _ravnix_secrets=* | _ravnix_secrets_file=* | _ravnix_[a-z]*=*)
			# A variable the test's own environment holds as it is (the
			# build's `name`, under nix) is not the function's.
			env | grep -qxF -- "$rec" || { echo "  leaked: ${rec%%=*}" && return 1; }
			;;
		*token-one* | *token-two*) seen=$((seen + 1)) ;;
		esac
	done <"$scratch/claude.env"
	# Each secret is in the environment once, under its own name.
	((seen == 2))
}

# xtrace prints every command with its words expanded, so `export A_TOKEN=...`
# would put the value on stderr, or into the file BASH_XTRACEFD names. The
# function turns it off before it reads anything, and gives it back.
claude_never_traces_a_secret_to_stderr() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	# A PS4 that shows the loader's variables, and a trace that is on.
	run "$two_secrets"'; PS4="+<\${value-}\${A_TOKEN-}\${B_TOKEN-}> "; set -x; claude; set +x'
	claude_env_has A_TOKEN token-one
	claude_env_has B_TOKEN token-two
	expect_no_err 'token-one'
	expect_no_err 'token-two'
	expect_no_out 'token-one'
	expect_no_out 'token-two'
}

claude_never_traces_a_secret_to_the_trace_file() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run "$two_secrets"'; exec {fd}>"'"$scratch"'/trace.log"; BASH_XTRACEFD=$fd; set -x; claude; set +x; exec {fd}>&-'
	claude_env_has A_TOKEN token-one
	claude_env_has B_TOKEN token-two
	# The trace is there (the call is in it), and holds neither value.
	[[ -s "$scratch/trace.log" ]]
	if grep -qE 'token-(one|two)' "$scratch/trace.log"; then
		echo "  the trace holds a secret:"
		grep -E 'token-(one|two)' "$scratch/trace.log" | sed 's/^/    /'
		return 1
	fi
	expect_no_err 'token-one'
	expect_no_err 'token-two'
}

# With functrace (set -T) a DEBUG trap is inherited by functions and subshells
# and runs before every command in them, with the loader's variables in
# reach. The function turns functrace off for the time it has the values, and
# gives it back.
claude_hides_the_secrets_from_a_debug_trap_under_functrace() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run "$two_secrets"'; dbg() { echo "DBG [${value-}] [${pairs[*]-}] [${A_TOKEN-}] [${B_TOKEN-}] [$_]" >>"'"$scratch"'/trap.log"; }
		set -T; trap dbg DEBUG; claude; case $- in *T*) echo "FUNCTRACE-ON" ;; *) echo "FUNCTRACE-OFF" ;; esac
		trap - DEBUG; set +T'
	claude_env_has A_TOKEN token-one
	claude_env_has B_TOKEN token-two
	expect_out 'FUNCTRACE-ON'
	# The trap ran (for the call in the caller), and saw no value.
	[[ -s "$scratch/trap.log" ]]
	if grep -qE 'token-(one|two)' "$scratch/trap.log"; then
		echo "  the DEBUG trap saw a secret:"
		grep -E 'token-(one|two)' "$scratch/trap.log" | sed 's/^/    /'
		return 1
	fi
}

claude_gives_xtrace_back_to_the_caller() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	run "$two_secrets"'; set -x; claude 2>/dev/null; case $- in *x*) echo "XTRACE-ON" ;; *) echo "XTRACE-OFF-" ;; esac; set +x
		claude; case $- in *x*) echo "XTRACE-ON2" ;; *) echo "XTRACE-OFF2" ;; esac'
	expect_out 'XTRACE-ON'
	expect_no_out 'XTRACE-OFF-'
	expect_out 'XTRACE-OFF2'
}

# The reads happen before any export: an `rbw get` is a child, and a child
# of the loop would carry every value read so far.
claude_reads_every_item_before_it_exports_one() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run "$two_secrets"'; claude'
	# Two reads, and neither found a secret in its environment.
	[[ "$(grep -c '^rbwenv|' "$calls")" == 2 ]]
	[[ "$(grep -c '^rbwenv|0$' "$calls")" == 2 ]] || {
		echo "  an rbw get inherited a secret:"
		grep '^rbwenv|' "$calls" | sed 's/^/    /'
		return 1
	}
	claude_env_has A_TOKEN token-one
	claude_env_has B_TOKEN token-two
}

claude_exports_the_secrets_that_could_be_read_when_one_item_is_missing() {
	setup
	fake_rbw
	fake_claude
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run 'secret_list "A_TOKEN=Gone" "B_TOKEN=Item Two"; claude'
	claude_env_has B_TOKEN token-two
	claude_env_lacks A_TOKEN
	[[ "$(grep -c '^rbwenv|0$' "$calls")" == 2 ]]
}

claude_with_nothing_readable_starts_with_nothing_added_and_prints_no_environment() {
	setup
	fake_rbw
	fake_claude
	run 'secret_list "A_TOKEN=Gone" "B_TOKEN=Gone too"; claude --version; echo "status $?"'
	expect_out 'status 0'
	# A bare `export` would list the whole environment on stdout.
	expect_no_out 'declare -x'
	expect_no_out 'PATH='
	claude_env_lacks A_TOKEN
	claude_env_lacks B_TOKEN
	called 'claude|--version'
}

claude_takes_an_item_name_that_starts_with_a_dash_as_a_name() {
	setup
	fake_rbw
	fake_claude
	printf 'dashed' >"$scratch/rbw/items/-odd"
	run 'secret_list "A_TOKEN=-odd"; claude'
	claude_env_has A_TOKEN dashed
	called 'rbw|get|--|-odd'
}

claude_that_is_not_installed_fails_like_any_missing_command() {
	setup
	fake_rbw
	printf 'token-one' >"$scratch/rbw/items/Item One"
	bare_path
	run "$two_secrets"'; PATH='"$scratch/nobin"'; claude; echo "status $?"'
	expect_out 'status 127'
	# It did not read the vault for a program it could not start.
	never_called 'rbw'
}

claude_runs_the_binary_and_not_itself() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	# A binary that is claude's own name must be the one that runs, and the
	# function must not call itself.
	run "$two_secrets"'; claude; type -t claude; type -P claude'
	expect_out 'function'
	expect_out "$bin/claude"
	called 'claude|'
}

# --- claude, with the binary bash.nix names -----------------------------
# With programs.claude-code enabled, bash.nix sets _ravnix_claude_bin to the
# claude in home-manager's profile (a path that follows every switch; the
# tests take it as a value). A person's PATH may find another claude first (a
# native install in ~/.local/bin, say), and neither the secrets nor any
# fallback may go there. In these tests fake_claude is that other one, which
# must stay unstarted, and fake_configured_claude is the one the function must
# start.

claude_gives_the_secrets_to_the_configured_binary_and_not_to_the_one_on_path() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude
	local claude_label=configured
	printf 'token-one\n' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run "$two_secrets; $set_bin"'; claude -p hi; echo "status $?"'
	expect_out 'status 0'
	[[ -z "$err" ]]
	claude_env_has A_TOKEN token-one
	claude_env_has B_TOKEN token-two
	called 'configured|-p|hi'
	# The claude of the PATH was never started.
	not_called claude
	[[ ! -e "$scratch/claude.env" ]]
	# And the reads still come before the exports.
	[[ "$(grep -c '^rbwenv|0$' "$calls")" == 2 ]]
}

claude_passes_arguments_standard_input_and_the_exit_status_to_the_configured_binary() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	echo 7 >"$scratch/configured.rc"
	run "$two_secrets; $set_bin"'; printf "piped in\nsecond line\n" | claude -p "two words" "" --flag="a b" -- -x; echo "status $?"'
	expect_out 'status 7'
	[[ "$(cat "$scratch/configured.stdin")" == $'piped in\nsecond line' ]]
	[[ "$(tr '\0' '|' <"$scratch/configured.args")" == '-p|two words||--flag=a b|--|-x|' ]]
	not_called claude
}

claude_starts_the_configured_binary_inside_claude_code() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude
	local claude_label=configured
	printf 'token-one' >"$scratch/rbw/items/Item One"
	run "$two_secrets; $set_bin"'; export CLAUDECODE=1 A_TOKEN=inherited; claude --version; echo "status $?"'
	expect_out 'status 0'
	never_called 'rbw'
	claude_env_has A_TOKEN inherited
	claude_env_lacks B_TOKEN
	called 'configured|--version'
	not_called claude
}

claude_starts_the_configured_binary_when_no_secrets_are_configured() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude
	run "secret_list; $set_bin"'; claude --version; echo "status $?"'
	expect_out 'status 0'
	never_called 'rbw'
	[[ -z "$err" ]]
	called 'configured|--version'
	not_called claude
}

claude_starts_the_configured_binary_without_the_secrets_when_the_vault_is_locked() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude
	local claude_label=configured
	printf 'token-one' >"$scratch/rbw/items/Item One"
	echo 1 >"$scratch/rbw/unlocked"
	run "$two_secrets; $set_bin"'; claude --version; echo "status $?"'
	expect_out 'status 0'
	never_called 'rbw\|(get|unlock|sync)'
	expect_err 'ai-unlock'
	expect_err 'A_TOKEN'
	expect_err 'B_TOKEN'
	claude_env_lacks A_TOKEN
	called 'configured|--version'
	not_called claude
}

claude_starts_the_configured_binary_without_the_secrets_when_rbw_is_not_installed() {
	setup
	fake_claude
	fake_configured_claude
	bare_path
	local claude_label=configured
	run "$two_secrets; $set_bin"'; PATH='"$scratch/nobin:$bin"'; claude --version; echo "status $?"'
	expect_out 'status 0'
	expect_err 'ai-unlock'
	claude_env_lacks A_TOKEN
	called 'configured|--version'
	not_called claude
}

claude_returns_the_exit_status_of_the_configured_binary_on_every_fallback() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	echo 9 >"$scratch/configured.rc"
	run "$two_secrets; $set_bin; CLAUDECODE=1"'; claude -p "a b"; echo "status $?"'
	expect_out 'status 9'
	run "secret_list; $set_bin"'; claude -p "a b"; echo "status $?"'
	expect_out 'status 9'
	echo 1 >"$scratch/rbw/unlocked"
	run "$two_secrets; $set_bin"'; claude -p "a b"; echo "status $?"'
	expect_out 'status 9'
	[[ "$(tr '\0' '|' <"$scratch/configured.args")" == '-p|a b|' ]]
	not_called claude
}

# A host installs Claude Code through home-manager, and nothing needs another
# one on the PATH. (The function used to look one up first, and to start none
# when it found none.)
claude_needs_no_claude_on_the_path_when_a_binary_is_configured() {
	setup
	fake_rbw
	fake_configured_claude
	bare_path
	local claude_label=configured
	printf 'token-one' >"$scratch/rbw/items/Item One"
	run "$two_secrets; $set_bin"'; PATH='"$bin:$scratch/nobin"'; claude --version; echo "status $?"'
	expect_out 'status 0'
	called 'rbw|get|--|Item One'
	claude_env_has A_TOKEN token-one
	called 'configured|--version'
}

# A configured binary that is gone is an error like any missing command. It
# is not a reason to start whatever claude the PATH has, and not a reason to
# read the vault.
claude_does_not_start_another_claude_when_the_configured_binary_is_missing() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	run "$two_secrets"'; _ravnix_claude_bin='"$scratch"'/gone/claude; claude; echo "status $?"'
	expect_out 'status 127'
	never_called 'rbw'
	not_called claude
	[[ ! -e "$scratch/claude.env" ]]
	run "$two_secrets"'; _ravnix_claude_bin='"$scratch"'/gone/claude; CLAUDECODE=1 claude; echo "status $?"'
	expect_out 'status 127'
	not_called claude
}

claude_does_not_start_another_claude_when_the_configured_binary_is_not_executable() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	mkdir -p "$scratch/plain"
	printf '#!%s\n' "$BASH" >"$scratch/plain/claude"
	run "$two_secrets"'; _ravnix_claude_bin='"$scratch"'/plain/claude; claude; echo "status $?"'
	expect_out 'status 126'
	never_called 'rbw'
	not_called claude
}

claude_takes_a_configured_path_with_spaces_and_glob_characters() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude "$scratch/a b [x]*?"
	local claude_label=configured
	printf 'token-one' >"$scratch/rbw/items/Item One"
	run "$two_secrets; $set_bin"'; claude --version; echo "status $?"'
	expect_out 'status 0'
	claude_env_has A_TOKEN token-one
	called 'configured|--version'
	run "$set_bin"'; CLAUDECODE=1 claude -p x; echo "status $?"'
	expect_out 'status 0'
	called 'configured|-p|x'
	not_called claude
}

# An empty _ravnix_claude_bin is a host without programs.claude-code: the
# function is what it was, and starts the claude the PATH finds.
claude_with_an_empty_binary_starts_the_claude_on_the_path_with_the_secrets() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run "$two_secrets"'; _ravnix_claude_bin=; claude -p hi; echo "status $?"'
	expect_out 'status 0'
	claude_env_has A_TOKEN token-one
	claude_env_has B_TOKEN token-two
	called 'claude|-p|hi'
	not_called configured
}

claude_with_an_empty_binary_starts_the_claude_on_the_path_on_every_fallback() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	run "$two_secrets; _ravnix_claude_bin="'; CLAUDECODE=1 claude --inside; echo "status $?"'
	expect_out 'status 0'
	run 'secret_list; _ravnix_claude_bin='"; claude --plain; echo \"status \$?\""
	expect_out 'status 0'
	echo 1 >"$scratch/rbw/unlocked"
	run "$two_secrets; _ravnix_claude_bin="'; claude --locked; echo "status $?"'
	expect_out 'status 0'
	called 'claude|--inside'
	called 'claude|--plain'
	called 'claude|--locked'
	not_called configured
}

claude_leaves_no_loader_variable_behind_with_a_configured_binary_under_allexport() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run "$two_secrets; $set_bin"'; set -a; claude'
	local rec seen=0
	while IFS= read -r -d '' rec; do
		case $rec in
		name=* | item=* | value=* | entry=* | bin=* | launch=* | pairs=* | line=* | secrets=* | _ravnix_secrets=* | _ravnix_secrets_file=* | _ravnix_[a-z]*=*)
			env | grep -qxF -- "$rec" || { echo "  leaked: ${rec%%=*}" && return 1; }
			;;
		*token-one* | *token-two*) seen=$((seen + 1)) ;;
		esac
	done <"$scratch/configured.env"
	((seen == 2))
}

claude_never_traces_a_secret_to_a_configured_binary_under_xtrace_and_functrace() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude
	local claude_label=configured
	printf 'token-one' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run "$two_secrets; $set_bin"'; dbg() { echo "DBG [${value-}] [${pairs[*]-}] [${A_TOKEN-}] [${B_TOKEN-}] [$_]" >>"'"$scratch"'/trap.log"; }
		PS4="+<\${value-}\${A_TOKEN-}\${B_TOKEN-}> "; set -x -T; trap dbg DEBUG; claude; trap - DEBUG; set +x +T'
	claude_env_has A_TOKEN token-one
	claude_env_has B_TOKEN token-two
	[[ -s "$scratch/trap.log" ]]
	if grep -qE 'token-(one|two)' "$scratch/trap.log"; then
		echo "  the DEBUG trap saw a secret"
		return 1
	fi
	expect_no_err 'token-one'
	expect_no_err 'token-two'
	expect_no_out 'token-one'
	expect_no_out 'token-two'
}

# A shell reads the bashrc once and lives for days, and the path it holds is a
# profile's, whose claude changes at every switch. The function looks at the
# path at every call, so it starts what is there then: the build of the first
# call before the switch, the build of the second after it, and an error, with
# nothing else started, when the profile has no claude at all.
claude_starts_whatever_the_profile_holds_at_each_call() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	fake_claude_at "$scratch/gen1/claude" gen1
	fake_claude_at "$scratch/gen2/claude" gen2
	mkdir -p "$scratch/profile/bin"
	ln -sfn "$scratch/gen1/claude" "$scratch/profile/bin/claude"
	local bin_path="$scratch/profile/bin/claude"
	run "$two_secrets; _ravnix_claude_bin=$bin_path"'
		claude --first; echo "status $?"
		ln -sfn "'"$scratch"'/gen2/claude" "'"$bin_path"'"
		claude --second; echo "status $?"
		CLAUDECODE=1 claude --third; echo "status $?"
		rm -- "'"$bin_path"'"
		claude --fourth; echo "status $?"'
	called 'gen1|--first'
	called 'gen2|--second'
	called 'gen2|--third'
	not_called claude
	# The fourth call has no claude to start: not the one of the PATH, and the
	# vault is not read for it (the first and second calls read two items each).
	[[ "$(grep -c '^rbw|get' "$calls")" == 4 ]]
	expect_out 'status 127'
	[[ "$(grep -c 'status 0' <<<"$out")" == 3 ]]
}

# --- the list of secrets, read at each call ---------------------------------

# scripts.nix writes the list to ~/.config/ravnix/secret-env, which
# home-manager links anew on every switch, and both functions read it when
# they run: a shell that started before the list
# changed (a herdr pane lives for days) gives claude the list of now.
claude_and_ai_unlock_read_the_list_at_each_call() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run 'secret_list "A_TOKEN=Item One"
		claude --first
		# The switch: the same path, a new list.
		printf "%s\n" "A_TOKEN=Item One" "B_TOKEN=Item Two" >"$_ravnix_secrets_file"
		ai-unlock
		claude --second; echo "status $?"'
	expect_out 'status 0'
	expect_out 'A_TOKEN B_TOKEN'
	called 'claude|--first'
	called 'claude|--second'
	claude_env_has A_TOKEN token-one
	claude_env_has B_TOKEN token-two
	[[ "$(grep -cxF 'rbw|get|--|Item One' "$calls")" == 2 ]]
	[[ "$(grep -cxF 'rbw|get|--|Item Two' "$calls")" == 1 ]]
}

# The old table of a shell is not the list: only the file counts.
claude_ignores_a_secret_table_in_the_shell() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	run 'secret_list; _ravnix_secrets=("A_TOKEN=Item One"); claude; echo "status $?"'
	expect_out 'status 0'
	never_called 'rbw\|get'
	claude_env_lacks A_TOKEN
}

# A missing list means no secrets, said on stderr, and claude starts as it
# would without them, with its own exit status.
claude_without_the_list_starts_without_secrets_and_says_so() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	echo 3 >"$scratch/claude.rc"
	run '_ravnix_secrets_file=$HOME/.config/ravnix/secret-env; claude --version; echo "status $?"'
	expect_out 'status 3'
	expect_err '.config/ravnix/secret-env'
	never_called 'rbw\|get'
	called 'claude|--version'
	claude_env_lacks A_TOKEN
}

claude_inside_claude_code_does_not_look_for_the_list() {
	setup
	fake_rbw
	fake_claude
	run '_ravnix_secrets_file=$HOME/gone; CLAUDECODE=1 claude --version; echo "status $?"'
	expect_out 'status 0'
	[[ -z "$err" ]]
	never_called 'rbw'
}

# A list that cannot be read (a directory in its place, a file without read
# permission) is no list either, and never stops claude.
claude_with_an_unreadable_list_starts_without_secrets_and_says_so() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	mkdir -p "$scratch/home/listdir"
	run '_ravnix_secrets_file=$HOME/listdir; claude --version; echo "status $?"'
	expect_out 'status 0'
	expect_err 'listdir'
	called 'claude|--version'
	never_called 'rbw\|get'
	printf 'A_TOKEN=Item One\n' >"$scratch/home/locked"
	chmod 000 "$scratch/home/locked"
	# root reads a file without permissions; the sandbox's builder is not root.
	if [[ ! -r "$scratch/home/locked" ]]; then
		run '_ravnix_secrets_file=$HOME/locked; claude --version; echo "status $?"'
		expect_out 'status 0'
		expect_err 'locked'
		never_called 'rbw\|get'
	fi
	chmod 600 "$scratch/home/locked"
}

ai_unlock_without_the_list_unlocks_and_says_so() {
	setup
	fake_rbw
	run '_ravnix_secrets_file=$HOME/gone; ai-unlock; echo "status $?"'
	expect_out 'status 0'
	called 'rbw|unlock'
	expect_err 'gone'
	never_called 'rbw\|get'
}

# A line that is not NAME=item with a shell name before the first "=" is
# skipped and named by its number; the lines around it still count. Blank
# lines and comments are skipped without a word.
claude_skips_a_malformed_line_of_the_list_and_reads_the_others() {
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run 'secret_list "" "# a comment" "A_TOKEN=Item One" "no equals sign" "=Item Two" "BAD NAME=Item Two" "1ST=Item Two" "C_TOKEN=" "B_TOKEN=Item Two"
		claude; echo "status $?"; ai-unlock'
	expect_out 'status 0'
	claude_env_has A_TOKEN token-one
	claude_env_has B_TOKEN token-two
	claude_env_lacks C_TOKEN
	# secret_list writes the two comment lines of scripts.nix first, so the
	# lines given are 3 to 11.
	local n
	for n in 6 7 8 9 10; do
		expect_err "line $n of" || return 1
	done
	for n in 1 2 3 4 5 11; do
		expect_no_err "line $n of" || return 1
	done
	[[ "$(grep -c '^rbw|get|' "$calls")" == 2 ]]
	# ai-unlock names what claude will get, the good lines only.
	expect_out 'A_TOKEN B_TOKEN'
}

# A line whose name ravnix.shell.secretEnv refuses is skipped by its number:
# a name in small letters (bin among them, which claude once held the binary
# in) and names the shell or the loader read (PATH, LD_PRELOAD, BASH_ENV).
# None reaches claude's environment, and claude still starts its binary.
claude_skips_a_name_the_option_refuses_and_starts_the_right_binary() {
	setup
	fake_rbw
	fake_claude
	fake_configured_claude
	local claude_label=configured n
	printf 'token-one' >"$scratch/rbw/items/Item One"
	printf 'token-two' >"$scratch/rbw/items/Item Two"
	run "$set_bin"'; secret_list "bin=Item Two" "PATH=Item Two" "LD_PRELOAD=Item Two" "BASH_ENV=Item Two" "a_token=Item Two" "A_TOKEN=Item One"
		claude --version; echo "status $?"'
	expect_out 'status 0'
	called 'configured|--version'
	not_called claude
	claude_env_has A_TOKEN token-one
	claude_env_lacks bin
	claude_env_lacks a_token
	claude_env_lacks LD_PRELOAD
	claude_env_lacks BASH_ENV
	if claude_env_has PATH token-two >/dev/null; then
		echo "  configured had the secret as its PATH"
		return 1
	fi
	for n in 3 4 5 6 7; do
		expect_err "line $n of" || return 1
	done
	expect_no_err "line 8 of"
	[[ "$(grep -c '^rbw|get|' "$calls")" == 1 ]]
}

# Every name the option refuses, as functions.nix reads them from the
# option's message (a family PREFIX* as PREFIXX), is skipped by its number.
claude_skips_every_name_the_option_refuses() {
	local list=() names=() r n
	read -ra list <<<"$reserved_names"
	if ((${#list[@]} < 2)); then
		echo "  no reserved names were given (the second argument)"
		return 1
	fi
	setup
	fake_rbw
	fake_claude
	printf 'token-one' >"$scratch/rbw/items/Item One"
	for r in "${list[@]}"; do
		[[ $r == *'*' ]] && r=${r%'*'}X
		names+=("$r=Item One")
	done
	run "secret_list $(printf '%q ' "${names[@]}") A_TOKEN=Item\\ One"'
		claude; echo "status $?"'
	expect_out 'status 0'
	claude_env_has A_TOKEN token-one
	for ((n = 3; n < 3 + ${#names[@]}; n++)); do
		expect_err "line $n of" || return 1
	done
	expect_no_err "line $((3 + ${#names[@]})) of"
	[[ "$(grep -c '^rbw|get|' "$calls")" == 1 ]]
}

# A name ends at the first "=": what follows is the item, "=" and all, so a
# name never holds one (and ravnix.shell.secretEnv refuses such a name).
claude_takes_the_name_up_to_the_first_equals_sign() {
	setup
	fake_rbw
	fake_claude
	printf 'token-two' >"$scratch/rbw/items/B_TOKEN=Item Two"
	run 'secret_list "A_TOKEN=B_TOKEN=Item Two"; claude'
	called 'rbw|get|--|B_TOKEN=Item Two'
	claude_env_has A_TOKEN token-two
	claude_env_lacks B_TOKEN
}

# The list holds names and item names, which the messages may show; a line is
# data, never code.
claude_never_evaluates_a_line_of_the_list() {
	setup
	fake_rbw
	fake_claude
	run 'secret_list "A_TOKEN=\$(touch '"$scratch"'/pwned)" "B_TOKEN\$(touch '"$scratch"'/pwned2)=x" "\$(touch '"$scratch"'/pwned3)"; claude; ai-unlock'
	[[ ! -e "$scratch/pwned" && ! -e "$scratch/pwned2" && ! -e "$scratch/pwned3" ]]
	called 'rbw|get|--|$(touch '"$scratch"'/pwned)'
}

tests=(
	over_prints_the_lines_wider_than_eighty_with_their_numbers
	over_takes_the_width_and_reads_stdin
	over_counts_a_tab_as_the_columns_it_occupies
	over_on_empty_input_prints_nothing
	over_counts_characters_and_not_bytes
	gr_goes_to_the_root_or_below_it
	gr_outside_a_repository_stays_and_fails
	gr_uses_the_builtin_cd_even_when_cd_is_something_else
	gmb_names_the_main_branch_from_origin_head
	gmb_keeps_a_slash_in_the_branch_name
	gmb_without_origin_head_says_what_to_do
	gmb_outside_a_repository_fails
	gbd_shows_what_the_branch_changed_and_not_what_main_gained
	gsm_switches_to_main_and_pulls
	gmm_merges_main_into_the_branch
	gho_builds_a_github_url_from_an_scp_remote_and_opens_it
	gho_builds_a_forgejo_url_from_an_ssh_remote_and_drops_the_port
	gho_uses_blob_for_a_file_and_the_path_below_the_repository
	gho_takes_a_dot_for_the_directory_it_is_in
	gho_escapes_spaces_in_the_path
	gho_names_the_commit_when_head_is_detached
	gho_takes_another_remote
	gho_without_the_remote_fails_and_opens_nothing
	gho_refuses_a_remote_url_it_cannot_read
	open_returns_at_once_and_stays_silent
	sudo_nvim_with_a_file_becomes_sudoedit
	sudo_leaves_every_other_call_to_sudo
	sff_wants_a_destination
	zd_goes_home_into_a_directory_or_asks_zoxide
	zd_reports_a_directory_zoxide_does_not_know
	zd_enters_a_directory_with_an_odd_name_without_asking_zoxide
	ob_builds_the_package_in_the_directory
	ob_names_the_output_before_or_after_the_directory
	ob_wants_one_directory_and_a_name_for_o
	ob_does_not_move_the_callers_directory
	ot_runs_the_tests_of_the_package_or_its_tests_folder
	ot_with_b_builds_first_and_tests_only_when_the_build_passed
	cat_sends_text_and_pipes_to_bat
	cat_sends_a_text_file_on_a_terminal_to_bat_too
	cat_draws_images_on_a_terminal_half_the_width
	cat_forces_the_kitty_protocol_under_herdr_and_ghostty
	cat_takes_a_size_for_the_image_as_its_first_argument
	cat_hands_a_mix_of_text_and_images_to_bat_whole
	cat_hands_a_missing_file_or_an_option_to_bat
	cat_without_arguments_reads_stdin_through_bat
	ai_unlock_unlocks_and_loads_nothing
	ai_unlock_syncs_before_it_unlocks
	ai_unlock_fails_when_the_unlock_fails
	ai_unlock_uses_the_cached_copy_when_the_sync_fails
	ai_unlock_logs_in_again_when_the_refresh_token_was_rejected
	ai_unlock_keeps_the_dead_copy_when_the_login_fails
	ai_unlock_survives_a_missing_cache_when_the_refresh_token_was_rejected
	ai_unlock_finds_the_cache_of_a_server_url_with_reserved_characters
	ai_unlock_encodes_what_is_not_ascii_the_way_rbw_does
	ai_unlock_names_the_default_server_when_the_config_has_none
	ai_unlock_honors_the_rbw_profile
	ai_unlock_cleans_up_the_dead_copies_of_its_own_cache_only_after_an_unlock
	ai_unlock_does_not_clean_up_when_there_is_no_live_cache
	ai_unlock_with_no_secrets_configured_says_so
	ai_unlock_never_prints_a_secret
	claude_gives_the_secrets_to_claude_and_to_nothing_else
	claude_passes_arguments_standard_input_and_the_exit_status_on
	claude_passes_straight_through_inside_claude_code
	claude_starts_without_the_secrets_when_the_vault_is_locked
	claude_starts_without_the_secrets_when_rbw_is_not_installed
	claude_is_the_plain_binary_when_no_secrets_are_configured
	claude_names_an_item_it_cannot_read_and_goes_on_with_the_others
	claude_passes_a_secret_on_as_it_is_and_never_evaluates_it
	claude_never_puts_a_secret_on_a_command_line_or_into_a_message
	claude_leaves_no_loader_variable_behind_even_under_allexport
	claude_never_traces_a_secret_to_stderr
	claude_never_traces_a_secret_to_the_trace_file
	claude_hides_the_secrets_from_a_debug_trap_under_functrace
	claude_gives_xtrace_back_to_the_caller
	claude_reads_every_item_before_it_exports_one
	claude_exports_the_secrets_that_could_be_read_when_one_item_is_missing
	claude_with_nothing_readable_starts_with_nothing_added_and_prints_no_environment
	claude_takes_an_item_name_that_starts_with_a_dash_as_a_name
	claude_that_is_not_installed_fails_like_any_missing_command
	claude_runs_the_binary_and_not_itself
	claude_gives_the_secrets_to_the_configured_binary_and_not_to_the_one_on_path
	claude_passes_arguments_standard_input_and_the_exit_status_to_the_configured_binary
	claude_starts_the_configured_binary_inside_claude_code
	claude_starts_the_configured_binary_when_no_secrets_are_configured
	claude_starts_the_configured_binary_without_the_secrets_when_the_vault_is_locked
	claude_starts_the_configured_binary_without_the_secrets_when_rbw_is_not_installed
	claude_returns_the_exit_status_of_the_configured_binary_on_every_fallback
	claude_needs_no_claude_on_the_path_when_a_binary_is_configured
	claude_does_not_start_another_claude_when_the_configured_binary_is_missing
	claude_does_not_start_another_claude_when_the_configured_binary_is_not_executable
	claude_takes_a_configured_path_with_spaces_and_glob_characters
	claude_with_an_empty_binary_starts_the_claude_on_the_path_with_the_secrets
	claude_with_an_empty_binary_starts_the_claude_on_the_path_on_every_fallback
	claude_leaves_no_loader_variable_behind_with_a_configured_binary_under_allexport
	claude_never_traces_a_secret_to_a_configured_binary_under_xtrace_and_functrace
	claude_starts_whatever_the_profile_holds_at_each_call
	claude_and_ai_unlock_read_the_list_at_each_call
	claude_ignores_a_secret_table_in_the_shell
	claude_without_the_list_starts_without_secrets_and_says_so
	claude_inside_claude_code_does_not_look_for_the_list
	claude_with_an_unreadable_list_starts_without_secrets_and_says_so
	ai_unlock_without_the_list_unlocks_and_says_so
	claude_skips_a_malformed_line_of_the_list_and_reads_the_others
	claude_skips_a_name_the_option_refuses_and_starts_the_right_binary
	claude_skips_every_name_the_option_refuses
	claude_takes_the_name_up_to_the_first_equals_sign
	claude_never_evaluates_a_line_of_the_list
)

run_tests "${tests[@]}"
