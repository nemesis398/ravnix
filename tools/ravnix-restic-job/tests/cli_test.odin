// The tests of the command line, the config file and the checks before any
// host: each refusal exits 2 and starts no program at all.
package ravnix_restic_job_tests

import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:testing"

expect_refused :: proc(t: ^testing.T, f: ^Fixture, r: Ran, want: string, loc := #caller_location) {
	testing.expectf(t, r.code == 2, "exit %d, want 2; stderr: %s", r.code, r.err, loc = loc)
	testing.expectf(t, strings.contains(r.err, want), "stderr lacks %q: %s", want, r.err, loc = loc)
	testing.expectf(t, len(calls(f)) == 0, "a program ran: %v", calls(f), loc = loc)
}

@(test)
refuses_bad_usage :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	write_config(f)
	cases := []struct {
		args: []string,
		want: string,
	} {
		{{}, "give a command"},
		{{"prune"}, "unknown command prune"},
		{{"run"}, "--config"},
		{{"run", "--config"}, "--config needs a value"},
		{{"run", "--config", f.config, "--config", f.config}, "given twice"},
		{{"check", "--config", f.config, "extra"}, "unexpected argument"},
		{{"run", "--verbose", "--config", f.config}, "unknown option --verbose"},
	}
	for c in cases {
		r := run_args(f, c.args)
		testing.expectf(t, r.code == 2, "exit %d for %v, want 2", r.code, c.args)
		testing.expectf(t, strings.contains(r.err, c.want), "stderr for %v lacks %q: %s", c.args, c.want, r.err)
		testing.expectf(t, r.out == "", "stdout for %v: %q", c.args, r.out)
	}
	testing.expect_value(t, len(calls(f)), 0)
}

@(test)
prints_its_usage :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	for args in ([][]string{{"--help"}, {"-h"}, {"run", "--help"}}) {
		r := run_args(f, args)
		testing.expectf(t, r.code == 0, "exit %d for %v", r.code, args)
		testing.expectf(t, strings.contains(r.out, "ravnix-restic-job run --config FILE"), "usage for %v: %q", args, r.out)
	}
}

@(test)
refuses_a_config_it_cannot_read :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	r := run_args(f, {"run", "--config", pj(f, f.dir, "missing.json")})
	expect_refused(t, f, r, "missing.json")
	write(f, f.config, "{not json")
	r = run_args(f, {"run", "--config", f.config})
	expect_refused(t, f, r, "not JSON")
	write(f, f.config, "[1, 2]")
	r = run_args(f, {"check", "--config", f.config})
	expect_refused(t, f, r, "not a JSON object")
}

// config_with writes the fixture's config with one key's value replaced,
// or the key left out when value is "".
config_with :: proc(f: ^Fixture, key, value: string) {
	write_config(f)
	data, _ := os.read_entire_file(f.config, f.a)
	text := string(data)
	start := strings.index(text, strings.concatenate({`"`, key, `"`}, f.a))
	if start < 0 {
		testing.fail_now(f.t, "no such key in the config")
	}
	// A value ends at the next `, "` at the top level or at the closing brace.
	end := start
	depth := 0
	for i := start; i < len(text); i += 1 {
		switch text[i] {
		case '[', '{':
			depth += 1
		case ']':
			depth -= 1
		case '}':
			if depth == 0 {
				end = i
				break
			}
			depth -= 1
		case ',':
			if depth == 0 {
				end = i
			}
		}
		if end != start {
			break
		}
	}
	replaced := "" if value == "" else strings.concatenate({`"`, key, `": `, value}, f.a)
	out := strings.concatenate({text[:start], replaced, text[end:]}, f.a)
	if value == "" {
		// Drop the comma the removed pair leaves behind.
		out, _ = strings.replace(out, ", ,", ",", 1, f.a)
		out, _ = strings.replace(out, ", }", "}", 1, f.a)
		out, _ = strings.replace(out, "{, ", "{", 1, f.a)
	}
	write(f, f.config, out)
}

@(test)
refuses_a_wrong_config_naming_the_key :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	cases := []struct {
		key, value, want: string,
	} {
		{"hosts", "", "hosts is missing"},
		{"hosts", `"alpha"`, "hosts must be"},
		{"hosts", `["alpha", 3]`, "hosts must be"},
		{"estate_names", `{}`, "estate_names must be"},
		{"data_dir", "", "data_dir is missing"},
		{"data_dir", `""`, "data_dir"},
		{"data_dir", `[]`, "data_dir must be"},
		{"state_dir", `7`, "state_dir"},
		{"secrets_dir", "", "secrets_dir is missing"},
		{"internxt_remote", `""`, "internxt_remote"},
		{"retention", "", "retention is missing"},
		{"stale_hours", `0`, "stale_hours"},
		{"stale_hours", `-3`, "stale_hours"},
		{"stale_hours", `1.5`, "stale_hours"},
		{"stale_hours", `"48"`, "stale_hours"},
		{"hosts", `["../alpha"]`, "../alpha"},
		{"hosts", `["-alpha"]`, "-alpha"},
		{"hosts", `[""]`, "empty"},
		{"hosts", `[".alpha"]`, ".alpha"},
		{"hosts", `["al pha"]`, "al pha"},
	}
	for c in cases {
		config_with(f, c.key, c.value)
		r := run_args(f, {"run", "--config", f.config})
		testing.expectf(t, r.code == 2, "exit %d for %s=%s, want 2; stderr: %s", r.code, c.key, c.value, r.err)
		testing.expectf(t, strings.contains(r.err, c.want), "stderr for %s=%s lacks %q: %s", c.key, c.value, c.want, r.err)
	}
	testing.expect_value(t, len(calls(f)), 0)

	// An unknown key is a typo, not something to ignore.
	write_config(f)
	data, _ := os.read_entire_file(f.config, f.a)
	text, _ := strings.replace(string(data), `"stale_hours"`, `"stale_houres": 4, "stale_hours"`, 1, f.a)
	write(f, f.config, text)
	r := run_args(f, {"run", "--config", f.config})
	expect_refused(t, f, r, "stale_houres")
}

@(test)
stale_hours_defaults_to_48 :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	config_with(f, "stale_hours", "")
	set_nas(f, "alpha", {id = id("alpha", "1"), hostname = "alpha", time = "2027-01-13T07:59:59Z"})
	r := run_args(f, {"run", "--config", f.config})
	testing.expectf(t, r.code == 1, "exit %d, want 1; stderr: %s", r.code, r.err)
	testing.expectf(t, strings.contains(r.out, "alpha stale 48h"), "stdout: %s", r.out)
}

@(test)
refuses_a_duplicate_host_before_any_host :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	f.hosts = {"alpha", "bravo", "alpha"}
	expect_refused(t, f, run(f), "alpha is listed twice")
	expect_refused(t, f, run(f, "check"), "alpha is listed twice")
}

@(test)
refuses_the_host_name_internxt :: proc(t: ^testing.T) {
	// Its password file would be secrets_dir/internxt.pass, the Internxt
	// repository's.
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	f.hosts = {"alpha", "internxt"}
	expect_refused(t, f, run(f), "internxt.pass")
	expect_refused(t, f, run(f, "check"), "internxt.pass")
}

@(test)
refuses_an_estate_name_before_any_host :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	f.hosts = {"alpha", "estate-box"}
	expect_refused(t, f, run(f), "estate-box is one of the estate's own names")
	expect_refused(t, f, run(f, "check"), "estate-box")
}

@(test)
a_held_lock_exits_2 :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	lock, err := os.open(pj(f, f.state, "lock"), {.Read, .Write, .Create})
	testing.expect_value(t, err, nil)
	defer os.close(lock)
	testing.expect_value(t, linux.flock(linux.Fd(os.fd(lock)), {.EX, .NB}), linux.Errno.NONE)
	expect_refused(t, f, run(f), "another run holds")
	expect_refused(t, f, run(f, "check"), "another run holds")
	// Let go, and the next run goes ahead.
	testing.expect_value(t, linux.flock(linux.Fd(os.fd(lock)), {.UN}), linux.Errno.NONE)
	r := run(f)
	testing.expectf(t, r.code == 0, "exit %d after the lock was let go; stderr: %s", r.code, r.err)
}

@(test)
refuses_a_missing_state_dir_or_program :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	_ = os.remove_all(f.state)
	expect_refused(t, f, run(f), "state_dir")
	_ = os.make_directory(f.state)

	_ = os.remove(pj(f, f.secrets, "internxt.pass"))
	expect_refused(t, f, run(f), "internxt.pass")
	write(f, pj(f, f.secrets, "internxt.pass"), "pw-internxt-s3cret\n")

	_ = os.remove(pj(f, f.bin, "restic"))
	expect_refused(t, f, run(f), "restic")
}

@(test)
no_hosts_is_nothing_to_do :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	// Not even rclone is needed then: the image's own check runs so.
	_ = os.remove(pj(f, f.bin, "rclone"))
	_ = os.remove(pj(f, f.bin, "restic"))
	r := run(f, "check")
	testing.expectf(t, r.code == 0, "exit %d; stderr: %s", r.code, r.err)
	testing.expect_value(t, len(calls(f)), 0)
}
