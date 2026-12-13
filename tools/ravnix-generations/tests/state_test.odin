// The state, the prune and the arguments.
package ravnix_generations_tests

import "core:mem/virtual"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:testing"
import "core:thread"
import "core:time"
import tool ".."

STATE_FILE :: tool.STATE_DIR + "/generations.json"

// The generations of a laptop after a month: number, seconds before now,
// system, hours. 32 and 37 are the same system.
RECORDED :: #load("testdata/generations.txt", string)

// recorded makes the 54 generations. 36 is booted: none of the other rules
// would keep it.
recorded :: proc(w: ^World) {
	b := strings.builder_make()
	strings.write_string(&b, `{"systems": {"/nix/store/long-gone": {"note": "x", "hours": 900}`)
	rest := RECORDED
	for line in strings.split_lines_iterator(&rest) {
		f := strings.fields(line)
		number, _ := strconv.parse_int(f[0])
		ago, _ := strconv.parse_i64(f[1])
		system(w, f[2], "7.3.8")
		generation(w, number, f[2], NOW - ago)
		if f[3] != "0" {
			strings.write_string(&b, strings.concatenate({`, "`, store(f[2]), `": {"hours": `, f[3], `}`}))
		}
	}
	strings.write_string(&b, "}}")
	state(w, strings.to_string(b))
	point(w, 54)
	run_links(w, "system-54", "system-36")
}

@(test)
prune_keeps_exactly_what_the_rule_says :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	recorded(&w)
	all := numbers(&w)
	testing.expect_value(t, len(strings.fields(all)), 54)

	before := read(&w, STATE_FILE)
	dry := run(&w, "prune", "--dry-run")
	testing.expectf(t, dry.code == 0, "exit %d: %s", dry.code, dry.err)
	testing.expect_value(t, numbers(&w), all)
	testing.expect_value(t, read(&w, STATE_FILE), before)
	testing.expect(t, strings.has_suffix(dry.out, "9 would stay, 45 would go; nothing was deleted\n"))
	testing.expect_value(t, strings.count(dry.out, "goes "), 45)
	testing.expect(t, strings.contains(dry.out, "stays    54  2026-12-12 09:52  current, running, one of the newest\n"))
	testing.expect(t, strings.contains(dry.out, "  booted\n"))
	testing.expect(t, strings.contains(dry.out, "  140 h, the most of week 2\n"))

	r := run(&w, "prune")
	testing.expectf(t, r.code == 0, "exit %d: %s", r.code, r.err)
	// The newest four; 37 with 21 h (its system's, also as 32) against 20 h
	// of 46; 36 is booted; 20 with 140 h against 139 h; 8 with 90 h against
	// 89 h; 5 with 30 h. 1 has the most of all and is too old.
	testing.expect_value(t, numbers(&w), "5 8 20 36 37 51 52 53 54")
	left := read(&w, STATE_FILE)
	testing.expect(t, strings.contains(left, `"/nix/store/system-20"`))
	testing.expect(t, strings.contains(left, `"/nix/store/system-32"`))
	for gone in ([]string{"long-gone", "system-01", "system-28", "system-46"}) {
		testing.expectf(t, !strings.contains(left, gone), "the state still has %s", gone)
	}
	// Once pruned, nothing more goes.
	r = run(&w, "prune")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, numbers(&w), "5 8 20 36 37 51 52 53 54")
}

@(test)
prune_deletes_nothing_when_it_cannot_know :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	recorded(&w)
	all := numbers(&w)
	good := read(&w, STATE_FILE)

	expect_nothing :: proc(w: ^World, all, what: string) {
		r := run(w, "prune")
		testing.expectf(w.t, r.code == 1, "%s: exit %d", what, r.code)
		testing.expectf(w.t, strings.contains(r.err, "nothing is deleted"), "%s: %s", what, r.err)
		testing.expectf(w.t, numbers(w) == all, "%s: generations are gone", what)
	}
	state(&w, "")
	expect_nothing(&w, all, "empty state")
	state(&w, good[:100])
	expect_nothing(&w, all, "broken state")
	state(&w, good)
	os.remove(at(&w, tool.BOOTED))
	expect_nothing(&w, all, "no booted system")
	run_links(&w, "system-54", "system-36")
	os.remove(at(&w, tool.RUNNING))
	expect_nothing(&w, all, "no running system")

	run_links(&w, "system-54", "system-36")
	r := run_with(&w, refuse, "prune")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "the store is away"))
	testing.expect_value(t, read(&w, STATE_FILE), good)
}

@(test)
prune_after_a_rollback_and_in_a_specialisation :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	recorded(&w)
	// The profile points to 32 again, whose system is 37 too. A
	// specialisation of 3 is booted, and one of 40 is running.
	point(&w, 32)
	for name in ([]string{"system-03", "system-40"}) {
		dir := strings.concatenate({store(name), "/specialisation"})
		testing.expect_value(t, os.make_directory(at(&w, dir)), nil)
		link(&w, strings.concatenate({store(name), "-dark"}), strings.concatenate({dir, "/dark"}))
	}
	run_links(&w, "system-40-dark", "system-03-dark")
	testing.expect_value(t, run(&w, "worked").code, 0)
	testing.expect(t, strings.contains(read(&w, STATE_FILE), `"/nix/store/system-03"`))
	r := run(&w, "prune")
	testing.expectf(t, r.code == 0, "exit %d: %s", r.code, r.err)
	testing.expect_value(t, numbers(&w), "3 5 8 20 32 40 51 52 53 54")
}

@(test)
prune_without_hours_keeps_the_newest_of_each_week :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	recorded(&w)
	os.remove(at(&w, STATE_FILE))
	// A date in the future, from a clock that was wrong, is this week's.
	generation(&w, 54, "system-54", NOW + 400 * DAY)
	testing.expect_value(t, run(&w, "prune").code, 0)
	testing.expect_value(t, numbers(&w), "5 11 28 36 51 52 53 54")
	testing.expect(t, !os.exists(at(&w, STATE_FILE)))
}

@(test)
fewer_than_four_all_stay :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	system(&w, "only", "1")
	generation(&w, 1, "only", NOW - 900 * DAY)
	point(&w, 1)
	run_links(&w, "only", "only")
	testing.expect_value(t, run_with(&w, refuse, "prune").code, 0)
	testing.expect_value(t, numbers(&w), "1")
}

@(test)
worked_counts_the_booted_system_and_note_the_running_one :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	picture(&w)
	run_links(&w, "sys-5", "sys-2")
	os.remove(at(&w, tool.STATE_DIR))
	testing.expect_value(t, run(&w, "worked").code, 0)
	testing.expect_value(t, run(&w, "worked").code, 0)
	testing.expect_value(t, run(&w, "note", `a "new" ü`).code, 0)
	env := tool.Env {
		root = w.root,
	}
	s, found, why := tool.load_state(&env)
	testing.expect(t, found && why == nil)
	testing.expect_value(t, len(s), 2)
	testing.expect_value(t, s["/nix/store/sys-2"], tool.System{"", 2})
	testing.expect_value(t, s["/nix/store/sys-5"], tool.System{`a "new" ü`, 0})
	info, _ := os.stat(at(&w, STATE_FILE), context.allocator)
	testing.expect_value(t, info.mode, os.perm(0o644))
}

@(test)
a_broken_state_is_moved_aside :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	picture(&w)
	state(&w, "{broken")
	r := run(&w, "worked")
	testing.expect_value(t, r.code, 0)
	testing.expect(t, strings.contains(r.err, "generations.json.broken"))
	testing.expect_value(t, read(&w, STATE_FILE + ".broken"), "{broken")
	testing.expect_value(t, run(&w, "titles").code, 0)
	state(&w, "")
	testing.expect_value(t, run(&w, "note", "new").code, 0)
	testing.expect_value(t, read(&w, STATE_FILE + ".broken"), "")
	testing.expect(t, strings.contains(read(&w, STATE_FILE), `"new"`))

	// What cannot be read at all is not broken, and stays where it is.
	os.remove(at(&w, STATE_FILE))
	testing.expect_value(t, os.make_directory(at(&w, STATE_FILE)), nil)
	testing.expect_value(t, run(&w, "worked").code, 1)
	testing.expect_value(t, run(&w, "titles").code, 1)
	testing.expect(t, os.is_directory(at(&w, STATE_FILE)))
}

@(test)
runs_at_the_same_time_lose_nothing :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)

	Job :: struct {
		root:  string,
		out:   ^os.File,
		codes: [10]int,
	}
	out, _ := os.create(at(&w, "/jobs"))
	defer os.close(out)
	jobs: [6]Job
	threads: [6]^thread.Thread
	for &job, i in jobs {
		job.root, job.out = w.root, out
		threads[i] = thread.create_and_start_with_poly_data2(&job, i, proc(job: ^Job, i: int) {
			env := tool.Env {
				root     = job.root,
				host     = "alpha",
				now      = NOW,
				out      = job.out,
				errf     = job.out,
				patience = 60 * time.Second,
			}
			for &code in job.codes {
				code = tool.run({"worked"} if i % 2 == 0 else {"note", "x"}, env)
			}
		})
	}
	for th, i in threads {
		thread.join(th)
		thread.destroy(th)
		testing.expect_value(t, jobs[i].codes, [10]int{})
	}
	env := tool.Env {
		root = w.root,
	}
	s, _, _ := tool.load_state(&env)
	testing.expect_value(t, s["/nix/store/sys-5"], tool.System{"x", 30})
	testing.expect(t, strings.has_prefix(title(&w, paths[4]), "alpha"))
}

@(test)
wrong_arguments_are_refused :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	picture(&w)
	wrong := [][]string {
		{},
		{"note"},
		{"note", ""},
		{"note", " \n"},
		{"note", "two", "words"},
		{"worked", "2"},
		{"titles", "--esp"},
		{"titles", "--esp", ""},
		{"titles", "--dry-run"},
		{"prune", "--dryrun"},
		{"prune", "--limit"},
		{"prune", "--limit", "0"},
		{"prune", "--limit", "-1"},
		{"prune", "--limit", "five"},
		{"prune", "--in-builder"},
		{"titles", "--limit", "5"},
		{"note", "--in-builder", "x"},
		{"release", "x"},
		{"release", "--dry-run"},
		{"frobnicate"},
	}
	for args in wrong {
		r := run(&w, ..args)
		testing.expectf(t, r.code == 2 && strings.contains(r.err, "usage:"), "exit %d for %v: %s", r.code, args, r.err)
	}
	testing.expect(t, !os.exists(at(&w, STATE_FILE)))
	r := run(&w, "--help")
	testing.expect(t, r.code == 0 && strings.has_prefix(r.out, "usage:"))
}

@(test)
after_two_dashes_note_takes_any_text :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)
	for text in ([]string{"--text", "--", "--help", "--esp", "--limit 5", "-x", "worked"}) {
		r := run(&w, "note", "--", text)
		testing.expectf(t, r.code == 0, "exit %d for %q: %s", r.code, text, r.err)
		want := strings.concatenate({"  ", text, "  Linux 7.3.8"})
		testing.expectf(t, strings.has_suffix(title(&w, paths[4]), want), "%q gives %q", text, title(&w, paths[4]))
	}
	// Options still go before the dashes.
	testing.expect_value(t, run(&w, "note", "--host", "beta", "--", "--x").code, 0)
	testing.expect(t, strings.has_prefix(title(&w, paths[4]), "beta "))
}
