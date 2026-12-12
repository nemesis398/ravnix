// The tests of the free-space guard: rclone about before rclone serve, the
// two limits, and every way the answer can be missing.
package ravnix_restic_job_tests

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"

// guard sets both limits and what rclone about says is free, in GiB.
guard :: proc(f: ^Fixture, min_gib, warn_gib: int, free_gib: int) {
	f.min_free, f.warn_free = min_gib, warn_gib
	put(f, "about-json", fmt.aprintf(`{{"total": %d, "used": 1, "trashed": 0, "other": 0, "free": %d}`, (free_gib + 1) * GIB, free_gib * GIB, allocator = f.a))
}

about_calls :: proc(f: ^Fixture) -> int {
	return count_calls(f, "about")
}

no_host_ran :: proc(t: ^testing.T, f: ^Fixture, loc := #caller_location) {
	testing.expectf(t, count_calls(f, "restic") == 0 && count_calls(f, "serve") == 0, "a host or rclone serve ran: %v", calls(f), loc = loc)
}

pushed :: proc(f: ^Fixture) -> string {
	text, _ := got(f, "curl-stdin")
	return text
}

@(test)
without_the_keys_rclone_about_is_never_called :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	r := run(f)
	expect_code(t, r, 0)
	testing.expect_value(t, about_calls(f), 0)
	r = run(f, "check")
	expect_code(t, r, 0)
	testing.expect_value(t, about_calls(f), 0)
	// 0 is no limit either.
	f.min_free, f.warn_free = 0, 0
	write_config(f)
	config_with(f, "stale_hours", `48, "min_free_gib": 0, "warn_free_gib": 0`)
	r = run_args(f, {"run", "--config", f.config})
	expect_code(t, r, 0)
	testing.expect_value(t, about_calls(f), 0)
}

@(test)
plenty_of_space_runs_as_today_after_about_has_ended :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	guard(f, 100, 300, 500)
	r := run(f)
	expect_code(t, r, 0)
	testing.expect_value(t, about_calls(f), 1)
	about := find_call(f, "about")
	serve := find_call(f, "serve")
	testing.expectf(t, about >= 0 && serve > about, "about %d, serve %d", about, serve)
	c := calls(f)[about]
	testing.expect_value(t, c[1], "about")
	testing.expect_value(t, c[2], "offsite:")
	testing.expect(t, has_word(c, "--json"), "about without --json")
	testing.expect(t, !has_word(c, REMOTE), "about was given the path, not the remote")
	_, overlapped := got(f, "overlap")
	testing.expect(t, !overlapped, "rclone serve started while rclone about still ran")
	testing.expect(t, find_restic(f, "copy", "alpha", true) >= 0, "no copy ran")
	testing.expectf(t, strings.contains(pushed(f), "status=up&msg=alpha%20ok&"), "push %q", pushed(f))
	testing.expectf(t, !strings.contains(r.out, "low"), "stdout: %s", r.out)
}

@(test)
below_the_warning_line_the_hosts_run_and_the_push_is_down :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	guard(f, 100, 300, 200)
	r := run(f)
	expect_code(t, r, 0)
	testing.expect(t, find_restic(f, "copy", "alpha", true) >= 0, "no copy ran")
	testing.expectf(t, strings.contains(r.out, "alpha ok, internxt low: 200 GiB free"), "stdout: %s", r.out)
	testing.expectf(t, strings.contains(r.err, "200 GiB"), "stderr says nothing: %s", r.err)
	testing.expect_value(t, pushed(f), `url = "` + PUSH_URL + `?status=down&msg=alpha%20ok%2C%20internxt%20low%3A%20200%20GiB%20free&ping="` + "\n")
	// The exit is what the hosts make it.
	set_nas(f, "alpha", {id = id("alpha", "1"), hostname = "alpha", time = "2027-01-10T03:00:00Z"})
	r = run(f)
	expect_code(t, r, 1)
	testing.expectf(t, strings.contains(r.out, "alpha stale 125h, internxt low: 200 GiB free"), "stdout: %s", r.out)
}

@(test)
below_the_minimum_no_host_runs :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	guard(f, 100, 300, 99)
	r := run(f)
	expect_code(t, r, 1)
	no_host_ran(t, f)
	testing.expectf(t, strings.contains(r.out, "alpha internxt below 100 GiB free, bravo internxt below 100 GiB free"), "stdout: %s", r.out)
	testing.expectf(t, strings.contains(r.err, "99 GiB"), "stderr: %s", r.err)
	testing.expectf(t, strings.contains(pushed(f), "status=down&msg=alpha%20internxt%20below%20100%20GiB%20free%2C%20bravo"), "push %q", pushed(f))
	testing.expect(t, !strings.contains(r.out, "low:"), "the low item comes with the minimum")
}

@(test)
exactly_on_the_limits :: proc(t: ^testing.T) {
	// On the minimum is enough to run, and below the warning line.
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	guard(f, 100, 300, 100)
	r := run(f)
	expect_code(t, r, 0)
	testing.expect(t, find_restic(f, "copy", "alpha", true) >= 0, "no copy ran")
	testing.expectf(t, strings.contains(r.out, "internxt low: 100 GiB free"), "stdout: %s", r.out)
	// On the warning line is not low.
	g := fixture(t, "alpha")
	defer fixture_destroy(g)
	guard(g, 100, 300, 300)
	r = run(g)
	expect_code(t, r, 0)
	testing.expectf(t, !strings.contains(r.out, "low"), "stdout: %s", r.out)
	// A byte short of the minimum is below it.
	h := fixture(t, "alpha")
	defer fixture_destroy(h)
	guard(h, 100, 300, 100)
	put(h, "about-json", fmt.aprintf(`{{"free": %d}`, 100 * GIB - 1, allocator = h.a))
	r = run(h)
	expect_code(t, r, 1)
	no_host_ran(t, h)
	testing.expectf(t, strings.contains(r.out, "internxt below 100 GiB free"), "stdout: %s", r.out)
}

@(test)
one_key_alone_is_enough :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	guard(f, 100, 0, 50)
	r := run(f)
	expect_code(t, r, 1)
	no_host_ran(t, f)
	g := fixture(t, "alpha")
	defer fixture_destroy(g)
	guard(g, 0, 300, 50)
	r = run(g)
	expect_code(t, r, 0)
	testing.expectf(t, strings.contains(r.out, "internxt low: 50 GiB free"), "stdout: %s", r.out)
	testing.expect(t, find_restic(g, "copy", "alpha", true) >= 0, "no copy ran")
}

@(test)
free_space_that_cannot_be_read_stops_the_run :: proc(t: ^testing.T) {
	answers := []struct {
		name, json: string,
		exit:       string,
	} {
		{"about fails", "", "1"},
		{"no output", "", ""},
		{"not JSON", "Failed to about: quota", ""},
		{"a list", `[]`, ""},
		{"no free", `{"total": 5}`, ""},
		{"free null", `{"free": null}`, ""},
		{"free a string", `{"free": "500"}`, ""},
		{"free fractional", `{"free": 1.5}`, ""},
		{"free negative", `{"free": -4}`, ""},
		{"free in exponent form", `{"free": 5e11}`, ""},
	}
	for a in answers {
		f := fixture(t, "alpha")
		write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
		guard(f, 100, 300, 500)
		put(f, "about-json", a.json)
		if a.exit != "" {
			put(f, "about-exit", a.exit)
		}
		r := run(f)
		testing.expectf(t, r.code == 1, "%s: exit %d; stderr: %s", a.name, r.code, r.err)
		testing.expectf(t, count_calls(f, "restic") == 0 && count_calls(f, "serve") == 0, "%s: a host ran: %v", a.name, calls(f))
		testing.expectf(t, strings.contains(r.out, "alpha internxt free space unreadable"), "%s: stdout: %s", a.name, r.out)
		testing.expectf(t, strings.contains(pushed(f), "status=down&msg=alpha%20internxt%20free%20space%20unreadable"), "%s: push %q", a.name, pushed(f))
		if a.exit != "" {
			testing.expectf(t, strings.contains(r.err, "the fake login was refused"), "%s: stderr lacks rclone's words: %s", a.name, r.err)
		}
		fixture_destroy(f)
	}
}

@(test)
an_about_that_hangs_is_ended_at_the_short_timeout :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	guard(f, 100, 300, 500)
	put(f, "about-hang", "")
	f.opts.short_timeout = 300 * time.Millisecond
	start := time.tick_now()
	r := run(f)
	took := time.tick_since(start)
	expect_code(t, r, 1)
	testing.expectf(t, took < 15 * time.Second, "waited %v", took)
	no_host_ran(t, f)
	testing.expectf(t, strings.contains(r.out, "alpha internxt free space unreadable"), "stdout: %s", r.out)
	testing.expectf(t, strings.contains(r.err, "did not finish within"), "stderr: %s", r.err)
	testing.expectf(t, strings.contains(pushed(f), "status=down"), "push %q", pushed(f))
}

@(test)
a_stop_during_about_runs_nothing :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	guard(f, 100, 300, 500)
	put(f, "about-hang", "")
	stop_on_hang(f)
	r := run(f)
	expect_code(t, r, 1)
	no_host_ran(t, f)
	testing.expectf(t, strings.contains(r.out, "stopped: alpha not run (stopped), bravo not run (stopped)"), "stdout: %s", r.out)
	testing.expectf(t, strings.contains(pushed(f), "status=down"), "push %q", pushed(f))
}

@(test)
check_asks_too_and_pushes_nothing :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	guard(f, 100, 300, 99)
	r := run(f, "check")
	expect_code(t, r, 1)
	testing.expect_value(t, about_calls(f), 1)
	no_host_ran(t, f)
	testing.expectf(t, strings.contains(r.out, "check: alpha internxt below 100 GiB free"), "stdout: %s", r.out)
	testing.expect_value(t, count_calls(f, "curl"), 0)

	g := fixture(t, "alpha")
	defer fixture_destroy(g)
	guard(g, 100, 300, 250)
	r = run(g, "check")
	expect_code(t, r, 0)
	testing.expect_value(t, about_calls(g), 1)
	testing.expect(t, find_call(g, "about") < find_call(g, "serve"), "about did not come before serve")
	testing.expectf(t, strings.contains(r.out, "check: alpha ok, internxt low: 250 GiB free"), "stdout: %s", r.out)
	testing.expect_value(t, count_calls(g, "copy"), 0)
}

@(test)
refuses_a_bad_limit_naming_the_key :: proc(t: ^testing.T) {
	for key in ([]string{"min_free_gib", "warn_free_gib"}) {
		for value in ([]string{`-1`, `1048577`, `1.5`, `"100"`, `null`, `true`, `[]`}) {
			f := fixture(t, "alpha")
			f.min_free, f.warn_free = 100, 300
			write_config(f)
			config_with(f, key, value)
			r := run_args(f, {"run", "--config", f.config})
			expect_refused(t, f, r, key)
			fixture_destroy(f)
		}
	}
}

@(test)
a_warning_line_below_the_minimum_is_refused :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	f.min_free, f.warn_free = 100, 50
	expect_refused(t, f, run(f), "warn_free_gib")
	expect_refused(t, f, run(f, "check"), "min_free_gib")
	// 0 is no warning line, and the limits may be the same, or the largest.
	for pair in ([][2]int{{100, 0}, {100, 100}, {1048576, 1048576}}) {
		g := fixture(t, "alpha")
		g.min_free, g.warn_free = pair[0], pair[1]
		put(g, "about-json", `{"free": 1125899906842624}`)
		r := run(g)
		testing.expectf(t, r.code == 0, "%v: exit %d; stderr: %s", pair, r.code, r.err)
		fixture_destroy(g)
	}
}
