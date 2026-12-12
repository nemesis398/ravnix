// What keeps the boot menu whole: the limit on its entries, the roots that
// hold deleted systems until the new menu stands, and the lock of a switch.
package ravnix_generations_tests

import "base:intrinsics"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:testing"
import "core:thread"
import "core:time"
import tool ".."

SWITCH_LOCK :: "/run/nixos/switch-to-configuration.lock"
ROOTS :: "/nix/var/nix/gcroots/ravnix-generations"

// many makes 22 generations, one each half hour. 22 is the profile's and
// runs, 10 is booted and is the only one that ever worked.
many :: proc(w: ^World) {
	for n in 1 ..= 22 {
		name := fmt.aprintf("sys-%d", n)
		system(w, name, "7.3.8")
		generation(w, n, name, NOW - i64(23 - n) * 1800)
	}
	point(w, 22)
	run_links(w, "sys-22", "sys-10")
	state(w, `{"systems": {"/nix/store/sys-10": {"hours": 200}}}`)
}

@(test)
with_a_limit_the_booted_system_is_in_the_menu :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	many(&w)
	dry := run(&w, "prune", "--dry-run", "--limit", "5")
	testing.expectf(t, dry.code == 0, "exit %d: %s", dry.code, dry.err)
	testing.expect(t, strings.contains(dry.out, "booted, 200 h, the most of week 1\n"))
	testing.expect(t, strings.has_suffix(dry.out, "5 would stay, 17 would go; nothing was deleted\n"))
	r := run(&w, "prune", "--limit", "5")
	testing.expectf(t, r.code == 0, "exit %d: %s", r.code, r.err)
	// The builder shows the last five by number, which are these.
	testing.expect_value(t, numbers(&w), "10 19 20 21 22")
}

@(test)
a_system_that_worked_goes_before_the_newest :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	many(&w)
	// 22 was started too, so nothing but its hours speaks for 10.
	run_links(&w, "sys-22", "sys-22")
	testing.expect_value(t, run(&w, "prune", "--limit", "2").code, 0)
	testing.expect_value(t, numbers(&w), "10 22")
}

@(test)
without_hours_the_newest_fill_the_limit :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	many(&w)
	run_links(&w, "sys-22", "sys-22")
	state(&w, `{"systems": {}}`)
	generation(&w, 1, "sys-1", NOW - 10 * DAY) // the newest of week 2
	testing.expect_value(t, run(&w, "prune", "--limit", "4").code, 0)
	testing.expect_value(t, numbers(&w), "19 20 21 22")
}

@(test)
a_limit_below_what_always_stays_deletes_none_of_it :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	many(&w)
	point(&w, 12)
	run_links(&w, "sys-3", "sys-10")
	for limit in ([]string{"2", "1"}) {
		r := run(&w, "prune", "--limit", limit)
		testing.expectf(t, r.code == 0, "exit %d: %s", r.code, r.err)
		testing.expect_value(t, numbers(&w), "3 10 12")
	}
}

@(test)
the_limit_takes_the_recorded_ones_in_order :: proc(t: ^testing.T) {
	// 54 is the profile's, 36 booted, 20 worked longest (140 h); then the
	// newest four; then 8 with 90 h, 5 with 30 h and 37 with 21 h.
	Case :: struct {
		limit, left: string,
	}
	for c in ([]Case {
			{"3", "20 36 54"},
			{"5", "20 36 52 53 54"},
			{"7", "8 20 36 51 52 53 54"},
			{"8", "5 8 20 36 51 52 53 54"},
			{"9", "5 8 20 36 37 51 52 53 54"},
			{"50", "5 8 20 36 37 51 52 53 54"},
		}) {
		arena: virtual.Arena
		w := world_make(t, &arena)
		context.allocator = virtual.arena_allocator(&arena)
		defer world_destroy(&w)
		recorded(&w)
		r := run(&w, "prune", "--limit", c.limit)
		testing.expectf(t, r.code == 0, "exit %d: %s", r.code, r.err)
		testing.expectf(t, numbers(&w) == c.left, "limit %s leaves %s", c.limit, numbers(&w))
	}
}

// roots lists what the roots hold, in order of their names.
roots :: proc(w: ^World) -> string {
	files, _ := os.read_all_directory_by_path(at(w, ROOTS), context.allocator)
	b := strings.builder_make()
	for n in 1 ..= 99 {
		for file in files {
			if file.name == fmt.aprintf("sys-%d", n) {
				target, _ := os.read_link(strings.concatenate({at(w, ROOTS), "/", file.name}), context.allocator)
				testing.expect_value(w.t, target, store(file.name))
				fmt.sbprintf(&b, "%s%d", " " if strings.builder_len(b) > 0 else "", n)
			}
		}
	}
	testing.expect_value(w.t, len(strings.fields(strings.to_string(b))), len(files))
	return strings.to_string(b)
}

// remove_rooted deletes like nix-env, but only systems that have a root.
remove_rooted :: proc(profile: string, numbers: []int) -> tool.Why {
	root := strings.trim_suffix(profile, tool.PROFILES + "/system")
	for n in numbers {
		target, _ := os.read_link(fmt.aprintf("%s-%d-link", profile, n), context.allocator)
		name := target[strings.last_index_byte(target, '/') + 1:]
		held, _ := os.read_link(strings.concatenate({root, ROOTS, "/", name}), context.allocator)
		if target == "" || held != target {
			return fmt.aprintf("%d has no root", n)
		}
	}
	return remove_links(profile, numbers)
}

@(test)
deleted_systems_have_a_root_until_the_release :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	many(&w)
	// Nothing to release yet, not even the directory.
	testing.expect_value(t, run(&w, "release").code, 0)
	testing.expect_value(t, run(&w, "prune", "--dry-run").code, 0)
	testing.expect_value(t, roots(&w), "")

	r := run_with(&w, remove_rooted, "prune")
	testing.expectf(t, r.code == 0, "exit %d: %s", r.code, r.err)
	testing.expect_value(t, numbers(&w), "10 19 20 21 22")
	testing.expect_value(t, roots(&w), "1 2 3 4 5 6 7 8 9 11 12 13 14 15 16 17 18")

	// The menu was not written, and the next prune has more to delete: the
	// roots of the first one stay.
	r = run_with(&w, remove_rooted, "prune", "--limit", "3")
	testing.expectf(t, r.code == 0, "exit %d: %s", r.code, r.err)
	testing.expect_value(t, numbers(&w), "10 21 22")
	testing.expect_value(t, roots(&w), "1 2 3 4 5 6 7 8 9 11 12 13 14 15 16 17 18 19 20")

	r = run(&w, "release")
	testing.expectf(t, r.code == 0, "exit %d: %s", r.code, r.err)
	testing.expect_value(t, roots(&w), "")
	testing.expect_value(t, numbers(&w), "10 21 22")
}

@(test)
a_root_that_is_there_is_made_right :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	many(&w)
	testing.expect_value(t, os.make_directory_all(at(&w, ROOTS)), nil)
	link(&w, store("sys-1"), ROOTS + "/sys-1")
	link(&w, store("other"), ROOTS + "/sys-2")
	r := run_with(&w, remove_rooted, "prune")
	testing.expectf(t, r.code == 0, "exit %d: %s", r.code, r.err)
}

@(test)
without_a_root_nothing_is_deleted :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	many(&w)
	all := numbers(&w)
	testing.expect_value(t, os.make_directory_all(at(&w, "/nix/var/nix/gcroots")), nil)
	write(&w, ROOTS, "a file in the way")
	r := run(&w, "prune")
	testing.expect_value(t, r.code, 1)
	testing.expectf(t, strings.contains(r.err, "nothing is deleted"), "stderr: %s", r.err)
	testing.expect_value(t, numbers(&w), all)
	testing.expect_value(t, run(&w, "release").code, 1)
}

// lock_is_free says whether nobody holds the lock of a switch.
lock_is_free :: proc(w: ^World) -> bool {
	fd, e := linux.open(strings.clone_to_cstring(at(w, SWITCH_LOCK)), {.RDWR, .CREAT, .CLOEXEC}, {.IRUSR, .IWUSR})
	testing.expect_value(w.t, e, linux.Errno.NONE)
	defer linux.close(fd)
	return linux.flock(fd, {.EX, .NB}) == .NONE
}

// hold_lock starts a process that holds the lock of a switch, as
// switch-to-configuration does, until it is killed or the time is over.
hold_lock :: proc(w: ^World, duration: time.Duration) -> linux.Pid {
	testing.expect_value(w.t, os.make_directory_all(at(w, "/run/nixos")), nil)
	path := strings.clone_to_cstring(at(w, SWITCH_LOCK))
	span := linux.Time_Spec {
		time_sec  = uint(duration / time.Second),
		time_nsec = uint(duration % time.Second),
	}
	pid, e := linux.fork()
	if e == .NONE && pid == 0 {
		// The files of the tests that run beside this one, their locks
		// among them, are not this process's to hold.
		intrinsics.syscall(linux.SYS_close_range, 3, uintptr(max(u32)), 0)
		fd, _ := linux.open(path, {.WRONLY, .APPEND, .CREAT}, {.IRUSR, .IWUSR})
		linux.flock(fd, {.EX})
		linux.nanosleep(&span, nil)
		linux.exit_group(0)
	}
	testing.expect_value(w.t, e, linux.Errno.NONE)
	start := time.tick_now()
	for lock_is_free(w) && time.tick_since(start) < duration {
		time.sleep(time.Millisecond)
	}
	return pid
}

end_process :: proc(pid: linux.Pid) {
	linux.kill(pid, .SIGKILL)
	linux.waitpid(pid, nil, {}, nil)
}

@(test)
during_a_switch_the_entries_are_the_builders :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)
	holder := hold_lock(&w, 5 * time.Minute)
	defer end_process(holder)

	w.patience = 200 * time.Millisecond
	for args in ([][]string{{"note", "kept"}, {"titles"}}) {
		start := time.tick_now()
		r := run(&w, ..args)
		testing.expectf(t, r.code == 1, "%s: exit %d", args[0], r.code)
		testing.expectf(t, strings.contains(r.err, "titles of the boot menu are not set"), "%s: %s", args[0], r.err)
		testing.expectf(t, strings.contains(r.err, "switch-to-configuration.lock"), "%s: %s", args[0], r.err)
		testing.expectf(t, time.tick_since(start) >= w.patience, "%s did not wait", args[0])
	}
	testing.expect(t, strings.contains(read(&w, STATE_FILE), `"kept"`))
	for path, i in paths {
		testing.expect_value(t, title(&w, path), plain_title(i + 1))
	}

	// The builder runs inside the switch that holds the lock. A sync on a
	// busy disk may take seconds, so the two are far apart.
	w.patience = 2 * time.Minute
	start := time.tick_now()
	r := run(&w, "titles", "--in-builder")
	testing.expectf(t, r.code == 0 && r.err == "", "exit %d: %s", r.code, r.err)
	testing.expect(t, time.tick_since(start) < time.Minute)
	testing.expect(t, strings.contains(title(&w, paths[4]), "  kept  "))
}

@(test)
after_a_switch_the_titles_follow :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)
	holder := hold_lock(&w, 300 * time.Millisecond)
	defer end_process(holder)
	w.patience = 30 * time.Second
	r := run(&w, "note", "late")
	testing.expectf(t, r.code == 0 && r.err == "", "exit %d: %s", r.code, r.err)
	testing.expect(t, strings.contains(title(&w, paths[4]), "  late  "))
	testing.expect(t, lock_is_free(&w))
}

@(test)
no_switch_starts_while_titles_are_written :: proc(t: ^testing.T) {
	arena: virtual.Arena
	w := world_make(t, &arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer world_destroy(&w)
	paths := picture(&w)
	state(&w, PICTURE_STATE)
	testing.expect_value(t, os.make_directory_all(at(&w, "/run/nixos")), nil)

	// With the state's lock held, `titles` stops right before the entries.
	env := tool.Env {
		root = w.root,
	}
	lock, why := tool.lock_state(&env)
	testing.expect_value(t, why, nil)
	Job :: struct {
		root: string,
		code: int,
	}
	job := Job{w.root, -1}
	th := thread.create_and_start_with_poly_data(&job, proc(job: ^Job) {
		job.code = tool.run(
			{"titles"},
			{root = job.root, host = "alpha", now = NOW, patience = time.Minute, out = os.stderr, errf = os.stderr},
		)
	})
	start := time.tick_now()
	held := false
	for !held && time.tick_since(start) < 30 * time.Second {
		time.sleep(time.Millisecond)
		held = !lock_is_free(&w)
	}
	testing.expect(t, held, "a switch could start")
	linux.close(lock)
	thread.join(th)
	thread.destroy(th)
	testing.expect_value(t, job.code, 0)
	testing.expect(t, strings.has_prefix(title(&w, paths[4]), "alpha "))
	testing.expect(t, lock_is_free(&w))
}
