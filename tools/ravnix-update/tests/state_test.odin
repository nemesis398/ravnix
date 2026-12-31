// The state file, the stop and the lock.
package ravnix_update_tests

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:slice"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"
import ru ".."

Env :: struct {
	arena: virtual.Arena,
	a:     runtime.Allocator,
	dir:   string,
	w:     ^Fake_World,
	log:   strings.Builder,
	r:     ru.Runner,
}

// The hosts of the test's config, static: a slice literal in env_make would
// point into its frame, which is gone once it returns.
@(rodata)
HOSTS := [?]string{"huginn", "muninn"}

env_make :: proc(t: ^testing.T) -> ^Env {
	e := new(Env)
	if virtual.arena_init_growing(&e.arena) != nil {
		testing.fail_now(t, "no memory for the arena")
	}
	e.a = virtual.arena_allocator(&e.arena)
	e.dir = scratch(t, e.a)
	e.w = fake_world(e.a)
	e.log = strings.builder_make(e.a)
	e.r = {
		cfg   = {ravnix_checkout = "/src/ravnix", private_checkout = "/src/private", hosts = HOSTS[:]},
		hooks = world_hooks(e.w),
		state = {step = .Bump, branch = "chore/bump-inputs-2026-12-11", log = filepath.join({e.dir, "run.log"}, e.a) or_else ""},
		dir   = e.dir,
		log   = &e.log,
		progress = {last_answer = e.w.clock},
	}
	return e
}

env_destroy :: proc(e: ^Env) {
	_ = os.remove_all(e.dir)
	virtual.arena_destroy(&e.arena)
	free(e)
}

@(test)
state_round_trips :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	_, found, _ := ru.load_state(e.dir)
	testing.expect(t, !found)
	want := ru.State{step = .Pin, branch = "chore/bump-inputs-2026-12-11", pr = 7, pushed_sha = "abc123", pushed_at = 1_800_000_000, log = "/x/run.log"}
	want.writing = slice.clone([]string{"flake.lock"})
	testing.expect(t, ru.save_state(e.dir, want))
	got, ok, err := ru.load_state(e.dir)
	testing.expect_value(t, err, "")
	testing.expect(t, ok)
	// A State with a slice has no ==, so the two are compared as printed.
	testing.expect_value(t, fmt.tprintf("%v", got), fmt.tprintf("%v", want))
}

@(test)
state_write_is_atomic :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	testing.expect(t, ru.save_state(e.dir, {step = .Build, pr = 1}))
	// The temporary file's place is taken, so the new state cannot be written.
	tmp := filepath.join({e.dir, "state.json.tmp"}) or_else ""
	testing.expect(t, os.make_directory(tmp) == nil)
	testing.expect(t, !ru.save_state(e.dir, {step = .Ask, pr = 2}))
	got, _, _ := ru.load_state(e.dir)
	testing.expect_value(t, got.step, ru.Step.Build)
	testing.expect_value(t, got.pr, 1)
}

lines_of :: proc(from, to: int) -> string {
	b := strings.builder_make()
	for i in from ..= to {
		fmt.sbprintfln(&b, "line %d", i)
	}
	return strings.to_string(b)
}

@(test)
stop_prints_last_30_lines :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	res := answer(e.w, 1, lines_of(1, 50), "")
	status := ru.stop(&e.r, .Build, "nix build", res)
	out := output(e.w)
	testing.expect_value(t, status, 1)
	testing.expect(t, contains(out, "line 21\n"))
	testing.expect(t, contains(out, "line 50\n"))
	testing.expect(t, !contains(out, "line 20\n"))
	testing.expect(t, contains(out, "Build"))
	testing.expect(t, contains(out, "run.log"))
	testing.expect(t, contains(out, "Start Claude Code to fix this? [Y/n]"))
	st, _, _ := ru.load_state(e.dir)
	testing.expect_value(t, st.step, ru.Step.Build)
}

@(test)
stop_hands_to_claude_on_enter :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "")
	status := ru.stop(&e.r, .Build, "nix build", answer(e.w, 1, "", "boom"))
	testing.expect_value(t, status, 1)
	testing.expect_value(t, count(e.w, "claude "), 1)
	for c, i in e.w.calls {
		if strings.has_prefix(c, "claude ") {
			testing.expect(t, contains(c, "--add-dir /src/private"))
			testing.expect(t, contains(c, "Build"))
			testing.expect(t, contains(c, "chore/bump-inputs-2026-12-11"))
			testing.expect(t, contains(c, "run.log"))
			testing.expect_value(t, e.w.dirs[i], "/src/ravnix")
		}
	}
}

@(test)
stop_without_claude_on_n :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "n")
	status := ru.stop(&e.r, .Build, "nix build", answer(e.w, 1, "", "boom"))
	testing.expect_value(t, status, 1)
	testing.expect_value(t, count(e.w, "claude"), 0)
}

@(test)
step_run_logs_and_reports :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.answers["git"] = answer(e.w, 0, "fine\n", "")
	e.w.answers["nix"] = answer(e.w, 2, "", "broken\n")
	res, ok := ru.step_run(&e.r, "status", {argv = {"git", "status"}})
	testing.expect(t, ok)
	testing.expect_value(t, string(res.stdout), "fine\n")
	_, ok = ru.step_run(&e.r, "build", {argv = {"nix", "build"}})
	testing.expect(t, !ok)
	logged := strings.to_string(e.log)
	testing.expect(t, contains(logged, "git status"))
	testing.expect(t, contains(logged, "broken"))
	data, _ := os.read_entire_file(e.r.state.log, e.a)
	testing.expect(t, contains(string(data), "broken"))
}

@(test)
second_run_is_locked :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	first, status := ru.take_run_lock(e.dir)
	testing.expect(t, first != nil)
	testing.expect_value(t, status, 0)
	second, status2 := ru.take_run_lock(e.dir)
	testing.expect(t, second == nil)
	testing.expect_value(t, status2, 75)
	os.close(first)
	// A child that another test starts holds a copy of the closed file until
	// its exec, so the lock can look held for a moment (0.4 ms measured).
	third, status3 := ru.take_run_lock(e.dir)
	for tries := 0; third == nil && status3 == 75 && tries < 2000; tries += 1 {
		time.sleep(time.Millisecond)
		third, status3 = ru.take_run_lock(e.dir)
	}
	testing.expect(t, third != nil)
	testing.expect_value(t, status3, 0)
	os.close(third)
}
