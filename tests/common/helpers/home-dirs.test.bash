#!/usr/bin/env bash
# Tests for ravnix-home-dirs, which the home-manager activation runs when
# ravnix.nextcloud.homeDirs is set: it turns ~/Documents and the other home
# folders into links into the Nextcloud copy. It must never lose or move a
# file, never fail the activation over what it finds, and change nothing it
# was not asked to. Run it with ravnix-home-dirs on PATH:
#
#   bash tests/common/helpers/home-dirs.test.bash
#
# It prints PASS or FAIL per test and exits non-zero if any test failed.

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/tests/lib.sh
. "$here/../../../scripts/tests/lib.sh"

# A fresh home and Nextcloud copy for each test, under $scratch.
fresh() {
	find "$scratch" -mindepth 1 -maxdepth 1 ! -name '.*' -exec chmod -R u+rwX {} + \
		-exec rm -r -- {} +
	home="$scratch/home"
	nc="$home/Nextcloud"
	mkdir -p "$home" "$nc"
	cd "$scratch"
}

# The link's target as written, empty when it is no link.
link_of() {
	readlink -- "$1" || true
}

it_links_a_folder_that_is_not_there() {
	fresh
	mkdir "$nc/Documents"
	capture ravnix-home-dirs "$home/Documents" "$nc/Documents"
	expect_status 0
	[[ "$(link_of "$home/Documents")" == "$nc/Documents" ]]
}

it_replaces_an_empty_folder_with_the_link() {
	fresh
	mkdir "$home/Downloads" "$nc/Downloads"
	capture ravnix-home-dirs "$home/Downloads" "$nc/Downloads"
	expect_status 0
	[[ "$(link_of "$home/Downloads")" == "$nc/Downloads" ]]
}

it_makes_the_target_when_the_sync_has_not_brought_it_yet() {
	fresh
	capture ravnix-home-dirs "$home/Pictures" "$nc/Photos"
	expect_status 0
	[[ -d "$nc/Photos" && ! -L "$nc/Photos" ]]
	[[ "$(link_of "$home/Pictures")" == "$nc/Photos" ]]
}

it_leaves_a_folder_with_files_alone_and_says_so() {
	fresh
	mkdir -p "$home/Pictures" "$nc/Photos"
	echo shot >"$home/Pictures/shot.png"
	capture ravnix-home-dirs "$home/Pictures" "$nc/Photos"
	expect_status 0
	expect_err "WARNING"
	expect_err "$home/Pictures"
	[[ -d "$home/Pictures" && ! -L "$home/Pictures" ]]
	[[ "$(cat "$home/Pictures/shot.png")" == shot ]]
	[[ -z "$(ls -A "$nc/Photos")" ]]
}

it_counts_a_hidden_file_as_content() {
	fresh
	mkdir -p "$home/Documents" "$nc/Documents"
	echo x >"$home/Documents/.hidden"
	capture ravnix-home-dirs "$home/Documents" "$nc/Documents"
	expect_status 0
	expect_err "WARNING"
	[[ -f "$home/Documents/.hidden" && ! -L "$home/Documents" ]]
}

it_leaves_a_link_that_points_elsewhere_alone_and_says_so() {
	fresh
	mkdir -p "$scratch/elsewhere" "$nc/Music"
	ln -s "$scratch/elsewhere" "$home/Music"
	capture ravnix-home-dirs "$home/Music" "$nc/Music"
	expect_status 0
	expect_err "WARNING"
	expect_err "$scratch/elsewhere"
	[[ "$(link_of "$home/Music")" == "$scratch/elsewhere" ]]
}

it_leaves_a_dangling_link_that_points_elsewhere_alone() {
	fresh
	ln -s "$scratch/gone" "$home/Videos"
	capture ravnix-home-dirs "$home/Videos" "$nc/Videos"
	expect_status 0
	expect_err "WARNING"
	[[ "$(link_of "$home/Videos")" == "$scratch/gone" ]]
}

it_leaves_a_file_in_place_of_the_folder_alone() {
	fresh
	echo keep >"$home/Templates"
	capture ravnix-home-dirs "$home/Templates" "$nc/Templates"
	expect_status 0
	expect_err "WARNING"
	[[ "$(cat "$home/Templates")" == keep ]]
}

it_does_not_link_to_a_target_that_is_a_file() {
	fresh
	echo x >"$nc/Desktop"
	capture ravnix-home-dirs "$home/Desktop" "$nc/Desktop"
	expect_status 0
	expect_err "WARNING"
	[[ ! -e "$home/Desktop" && ! -L "$home/Desktop" ]]
	[[ "$(cat "$nc/Desktop")" == x ]]
}

it_can_run_twice_and_stays_quiet_the_second_time() {
	fresh
	capture ravnix-home-dirs "$home/Documents" "$nc/Documents"
	expect_status 0
	capture ravnix-home-dirs "$home/Documents" "$nc/Documents"
	expect_status 0
	[[ -z "$out$err" ]]
	[[ "$(link_of "$home/Documents")" == "$nc/Documents" ]]
	# No link to itself inside the target, as a second ln -s into a link to
	# a directory would make.
	[[ ! -e "$nc/Documents/Documents" && ! -L "$nc/Documents/Documents" ]]
}

it_takes_a_link_that_reaches_the_target_another_way_as_done() {
	fresh
	mkdir "$nc/Documents"
	ln -s "$scratch/home/./Nextcloud/Documents" "$home/Documents"
	capture ravnix-home-dirs "$home/Documents" "$nc/Documents"
	expect_status 0
	[[ -z "$err" ]]
	[[ "$(link_of "$home/Documents")" == "$scratch/home/./Nextcloud/Documents" ]]
}

it_handles_several_pairs_and_goes_on_after_a_problem() {
	fresh
	mkdir -p "$home/Pictures"
	echo shot >"$home/Pictures/shot.png"
	capture ravnix-home-dirs \
		"$home/Pictures" "$nc/Photos" \
		"$home/Documents" "$nc/Documents" \
		"$home/Downloads" "$nc/Downloads"
	expect_status 0
	expect_err "$home/Pictures"
	[[ ! -L "$home/Pictures" ]]
	[[ "$(link_of "$home/Documents")" == "$nc/Documents" ]]
	[[ "$(link_of "$home/Downloads")" == "$nc/Downloads" ]]
}

it_copes_with_spaces_quotes_and_glob_characters() {
	fresh
	local name="My 'Docs' [*]"
	capture ravnix-home-dirs "$home/$name" "$nc/$name"
	expect_status 0
	[[ "$(link_of "$home/$name")" == "$nc/$name" ]]
	[[ -d "$nc/$name" ]]
}

it_says_so_and_still_succeeds_when_the_target_cannot_be_made() {
	fresh
	chmod a-w "$nc"
	capture ravnix-home-dirs "$home/Documents" "$nc/Documents"
	chmod u+w "$nc"
	expect_status 0
	expect_err "WARNING"
	[[ ! -e "$home/Documents" && ! -L "$home/Documents" ]]
}

it_says_so_and_still_succeeds_when_the_home_cannot_be_written() {
	fresh
	mkdir "$home/Documents"
	chmod a-w "$home"
	capture ravnix-home-dirs "$home/Documents" "$nc/Documents"
	chmod u+w "$home"
	expect_status 0
	expect_err "WARNING"
	[[ -d "$home/Documents" && ! -L "$home/Documents" ]]
}

it_refuses_wrong_usage() {
	fresh
	capture ravnix-home-dirs
	expect_status 2
	expect_err "usage"
	capture ravnix-home-dirs "$home/Documents"
	expect_status 2
	capture ravnix-home-dirs "$home/Documents" "$nc/Documents" "$home/Music"
	expect_status 2
	capture ravnix-home-dirs Documents "$nc/Documents"
	expect_status 2
	capture ravnix-home-dirs "$home/Documents" Nextcloud/Documents
	expect_status 2
	capture ravnix-home-dirs --help "$nc/Documents"
	expect_status 2
	# Nothing was touched by a refused call.
	[[ ! -e "$home/Documents" && ! -L "$home/Documents" && ! -e "$nc/Documents" ]]
}

tests=(
	it_links_a_folder_that_is_not_there
	it_replaces_an_empty_folder_with_the_link
	it_makes_the_target_when_the_sync_has_not_brought_it_yet
	it_leaves_a_folder_with_files_alone_and_says_so
	it_counts_a_hidden_file_as_content
	it_leaves_a_link_that_points_elsewhere_alone_and_says_so
	it_leaves_a_dangling_link_that_points_elsewhere_alone
	it_leaves_a_file_in_place_of_the_folder_alone
	it_does_not_link_to_a_target_that_is_a_file
	it_can_run_twice_and_stays_quiet_the_second_time
	it_takes_a_link_that_reaches_the_target_another_way_as_done
	it_handles_several_pairs_and_goes_on_after_a_problem
	it_copes_with_spaces_quotes_and_glob_characters
	it_says_so_and_still_succeeds_when_the_target_cannot_be_made
	it_says_so_and_still_succeeds_when_the_home_cannot_be_written
	it_refuses_wrong_usage
)

run_tests "${tests[@]}"
