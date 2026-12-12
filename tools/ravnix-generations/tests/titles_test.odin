// The titles: what they say, and that nothing but a title line ever changes.
package ravnix_generations_tests

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:testing"
import "core:unicode/utf8"
import tool ".."

// Five systems, as the spec draws them: the new one, two from today, two
// that worked.
picture :: proc(w: ^World) -> (paths: [5]string) {
	dates := [5]i64{NOW - 9 * DAY, NOW - 6 * DAY, NOW - 5000, NOW - 3000, NOW - 600}
	for date, i in dates {
		name := fmt.aprintf("sys-%d", i + 1)
		system(w, name, "7.2.9" if i < 2 else "7.3.8")
		generation(w, i + 1, name, date)
		paths[i] = entry(w, i + 1, name)
	}
	point(w, 5)
	run_links(w, "sys-5", "sys-5")
	return
}

PICTURE_STATE :: `{"systems": {
	"/nix/store/sys-1": {"note": "sound after sleep", "hours": 95},
	"/nix/store/sys-2": {"note": "NAS folders in Thunar", "hours": 24},
	"/nix/store/sys-3": {"note": "Allow window asks again", "hours": 23},
	"/nix/store/sys-4": {"hours": 0},
	"/nix/store/sys-5": {"note": "Bluetooth fix", "hours": 0}
}}`

@(test)
titles_say_when_what_and_how_long :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)
	state(&w, PICTURE_STATE)

	r := run(&w, "titles")
	testing.expectf(t, r.code == 0 && r.err == "", "exit %d: %s", r.code, r.err)
	want := [5]string {
		"alpha, worked 3 days  2026-12-03 14:56  sound after sleep        Linux 7.2.9",
		"alpha, worked 1 day   2026-12-06 14:56  NAS folders in Thunar    Linux 7.2.9",
		"alpha, before         2026-12-12 13:33  Allow window asks again  Linux 7.3.8",
		"alpha, before         2026-12-12 14:06                           Linux 7.3.8",
		"alpha                 2026-12-12 14:46  Bluetooth fix            Linux 7.3.8",
	}
	for path, i in paths {
		testing.expect_value(t, title(&w, path), want[i])
		// Everything after the title line is what the builder wrote, and
		// there is still no line break at the end.
		testing.expect(t, strings.has_suffix(read(&w, path), after_title(i + 1, fmt.aprintf("sys-%d", i + 1))))
	}
}

@(test)
a_missing_empty_or_broken_state_leaves_plain_titles :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)

	r := run(&w, "titles")
	testing.expectf(t, r.code == 0 && r.err == "", "missing: exit %d: %s", r.code, r.err)
	broken := []string {
		"",
		"\x00\x00\x00\x00",
		"{",
		"[]",
		"null",
		"{}",
		`{"systems": []}`,
		`{"systems": {"/nix/store/sys-1": 3}}`,
		`{"systems": {"/nix/store/sys-1": {"hours": "9"}}}`,
		`{"systems": {"/nix/store/sys-1": {"hours": -1}}}`,
		`{"systems": {"/nix/store/sys-1": {"note": 5}}}`,
		PICTURE_STATE + "x",
		PICTURE_STATE[:len(PICTURE_STATE) - 9],
	}
	for text in broken {
		state(&w, text)
		r = run(&w, "titles")
		testing.expectf(t, r.code == 1, "exit %d for %q", r.code, text)
		testing.expectf(t, strings.contains(r.err, "generations.json is "), "stderr for %q: %s", text, r.err)
		testing.expect_value(t, read(&w, tool.STATE_DIR + "/generations.json"), text)
	}
	for path, i in paths {
		testing.expect_value(t, title(&w, path), plain_title(i + 1))
	}
}

@(test)
umlauts_count_as_one_and_long_subjects_are_cut :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)

	run_links(&w, "sys-4", "sys-5")
	testing.expect_value(t, run(&w, "note", "Töne für Geräte 🎧").code, 0)
	run_links(&w, "sys-5", "sys-5")
	testing.expect_value(t, run(&w, "note", strings.repeat("ü", 200)).code, 0)

	cut := strings.concatenate({strings.repeat("ü", 39), "…"})
	testing.expect_value(t, title(&w, paths[4]), strings.concatenate({"alpha          2026-12-12 14:46  ", cut, "  Linux 7.3.8"}))
	a, b := title(&w, paths[3]), title(&w, paths[4])
	testing.expect(t, strings.contains(a, "  Töne für Geräte 🎧  "))
	testing.expect_value(t, utf8.rune_count(a), utf8.rune_count(b))
}

@(test)
a_note_never_adds_a_line :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)

	testing.expect_value(t, run(&w, "note", "a\noptions init=/bin/sh\r\x1b b\x7f\xff\n").code, 0)
	testing.expect(t, strings.contains(title(&w, paths[4]), "  a options init=/bin/sh   b �  Linux"))
	// The same from a state that somebody wrote by hand.
	state(&w, `{"systems": {"/nix/store/sys-5": {"note": "a\noptions init=/bin/sh"}}}`)
	testing.expect_value(t, run(&w, "titles").code, 0)
	testing.expect_value(t, strings.count(read(&w, paths[4]), "\n"), 6)
}

@(test)
entries_of_others_stay_byte_for_byte :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	picture(&w)
	state(&w, PICTURE_STATE)

	mine := strings.concatenate({"title x", after_title(5, "sys-5")})
	others := []string {
		// a specialisation: the generation's version, another init
		strings.concatenate({"title NixOS (dark)", after_title(5, "sys-5-dark")}),
		// a generation that is gone, and numbers that are none
		strings.concatenate({"title x", after_title(77, "sys-5")}),
		"title x\nversion 05\noptions init=/nix/store/sys-5/init",
		"title x\nversion 99999999999999999999\noptions init=/nix/store/sys-5/init",
		// two titles, two versions, two inits, none of them
		strings.concatenate({"title a\n", mine}),
		strings.concatenate({mine, "\nversion 5"}),
		strings.concatenate({mine, "\noptions init=/nix/store/sys-5/init"}),
		"version 5\noptions init=/nix/store/sys-5/init",
		"title x\nversion 5\noptions quiet",
		"",
		"\x00\xff\n\n",
	}
	paths := make([]string, len(others))
	for text, i in others {
		paths[i] = raw_entry(&w, text)
	}
	named := []string{"fedora.conf", "nixos.conf", "nixos-x.conf.tmp", "memtest86.conf"}
	for name in named {
		write(&w, strings.concatenate({"/boot/loader/entries/", name}), mine)
	}

	r := run(&w, "titles")
	testing.expectf(t, r.code == 0, "exit %d: %s", r.code, r.err)
	for text, i in others {
		testing.expect_value(t, read(&w, paths[i]), text)
	}
	for name in named {
		testing.expect_value(t, read(&w, strings.concatenate({"/boot/loader/entries/", name})), mine)
	}
}

@(test)
a_second_run_writes_nothing :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)
	state(&w, PICTURE_STATE)
	testing.expect_value(t, run(&w, "titles").code, 0)

	inode :: proc(w: ^World, path: string) -> u128 {
		info, _ := os.stat(at(w, path), context.allocator)
		return info.inode
	}
	before: [5]u128
	for path, i in paths {
		before[i] = inode(&w, path)
	}
	testing.expect_value(t, run(&w, "titles").code, 0)
	for path, i in paths {
		testing.expect_value(t, inode(&w, path), before[i])
	}
}

@(test)
a_run_that_was_cut_off_is_finished_by_the_next :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)
	state(&w, PICTURE_STATE)
	// The power went after the first title and in the middle of the second
	// file: the first has its title, the rest are plain, the temporary file
	// is half there.
	write(&w, paths[0], strings.concatenate({"title alpha, before", after_title(1, "sys-1")}))
	tmp := "/boot/loader/entries/" + tool.ENTRY_TMP
	write(&w, tmp, "title alp")

	testing.expect_value(t, run(&w, "titles").code, 0)
	for path, i in paths {
		testing.expect(t, strings.has_prefix(title(&w, path), "alpha"))
		testing.expect(t, strings.has_suffix(read(&w, path), after_title(i + 1, fmt.aprintf("sys-%d", i + 1))))
	}
	testing.expect(t, !os.exists(at(&w, tmp)))
}

@(test)
a_menu_that_cannot_be_written_stays_whole :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)
	state(&w, PICTURE_STATE)

	dir := at(&w, "/boot/loader/entries")
	testing.expect_value(t, os.chmod(dir, os.perm(0o555)), nil)
	r := run(&w, "titles")
	os.chmod(dir, os.perm(0o755))
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "the titles of the boot menu are not set: cannot write"))
	for path, i in paths {
		testing.expect_value(t, title(&w, path), plain_title(i + 1))
	}

	r = run(&w, "titles", "--esp", at(&w, "/efi"))
	testing.expect_value(t, r.code, 1)
	// The note is kept even when the menu is not there.
	r = run(&w, "note", "kept", "--esp", at(&w, "/efi"))
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(read(&w, tool.STATE_DIR + "/generations.json"), `"kept"`))
}

@(test)
a_system_without_a_kernel_label_has_no_kernel :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	labels := []string{"", "{", "[]", `{"org.nixos.bootspec.v1": {"label": "NixOS"}}`, `{"org.nixos.bootspec.v1": {"label": "(Linux "}}`}
	paths := make([]string, len(labels))
	for text, i in labels {
		name := fmt.aprintf("sys-%d", i + 1)
		system(&w, name, "1")
		write(&w, fmt.aprintf("%s/boot.json", store(name)), text)
		generation(&w, i + 1, name, NOW)
		paths[i] = entry(&w, i + 1, name)
	}
	point(&w, len(labels))
	state(&w, `{"systems": {}}`)
	testing.expect_value(t, run(&w, "titles").code, 0)
	testing.expect_value(t, title(&w, paths[0]), "alpha, before  2026-12-12 14:56")
	testing.expect_value(t, title(&w, paths[4]), "alpha          2026-12-12 14:56")
}

@(test)
after_a_rollback_the_profile_names_the_host :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)
	state(&w, `{"systems": {}}`)
	point(&w, 4)
	testing.expect_value(t, run(&w, "titles").code, 0)
	testing.expect(t, strings.has_prefix(title(&w, paths[3]), "alpha  "))
	testing.expect(t, strings.has_prefix(title(&w, paths[4]), "alpha, before  "))
}
