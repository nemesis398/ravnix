// The command line, the state directory default, and the vault check.
package ravnix_wiki_tests

import "core:os"
import "core:strings"
import "core:testing"
import wiki ".."

@(test)
unknown_steps_options_and_missing_values_exit_64 :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	steps := []wiki.Step{index_step()}
	cases := [][]string {
		{},
		{"--vault"},
		{"--vault", f.vault, "--state"},
		{"--vault", f.vault, "--commit"},
		{"--vault", f.vault, "--digest"},
		{"--vault", f.vault, "--digest", "a", "--digest", "a", "run"},
		{"--vault", f.vault, "--leftovers"},
		{"--vault", f.vault, "--leftovers", "a", "--leftovers", "a", "run"},
		{"--vault", f.vault, "--vault", f.vault, "run"},
		{"--vault", f.vault, "--state", f.state, "--state", f.state, "run"},
		{"--vault", f.vault, "--commit", f.commit, "--commit", f.commit, "run"},
		{"--vault", f.vault, "--wat", "run"},
		{"--vault", f.vault, "run", "--wat"},
		{"--vault", f.vault, "run", "nope"},
		{"--vault", f.vault, "run", "--dry-run", "--dry-run"},
		{"--vault", f.vault},
		{"--vault", f.vault, "frobnicate"},
		{"--vault", f.vault, "steps", "extra"},
	}
	for c in cases {
		r := run_full(f, env(f), steps, ..c)
		testing.expectf(t, r.code == wiki.EX_USAGE, "%v exits %d, not %d: %s", c, r.code, wiki.EX_USAGE, r.err)
		testing.expectf(t, strings.has_prefix(r.err, "ravnix-wiki: "), "%v names the tool on stderr: %q", c, r.err)
		testing.expect_value(t, len(lines(f, r.err)), 1)
	}
	testing.expect_value(t, len(commit_calls(f)), 0)
	testing.expect(t, !os.exists(log_abs(f)))
}

@(test)
steps_lists_names_and_help_prints_usage :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	steps := []wiki.Step {
		{name = "alpha", run = step_noop},
		{name = "beta", run = step_noop},
	}
	r := run_full(f, env(f), steps, "--vault", f.vault, "steps")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "alpha\nbeta\n")
	testing.expect_value(t, r.err, "")
	r = run_full(f, env(f), nil, "--vault", f.vault, "steps")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "")
	r = run_full(f, env(f), wiki.STEPS, "--vault", f.vault, "steps")
	testing.expect_value(t, r.out, "index\nhubs\ntopics\ncheck\nleftovers\ndigest\ndigest-waiting\n")
	r = run_full(f, env(f), steps, "--help")
	testing.expect_value(t, r.code, 0)
	testing.expect(t, strings.contains(r.out, "usage"))
	testing.expect_value(t, r.err, "")
}

@(test)
state_directory_defaults_to_xdg_then_home :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	e := env(f)
	e.state_home = join(f, "xdg")
	e.home = join(f, "home")
	r := run_full(f, e, nil, "--vault", f.vault, "run", "--dry-run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect(t, os.exists(join(f, "xdg", "ravnix-wiki", "lock")))
	testing.expect_value(t, len(commit_calls(f)), 1)

	// A relative XDG_STATE_HOME is ignored; the home default is used, and
	// --commit wins over the environment's commit program.
	e.state_home = "relative"
	e.commit = "/no/such/commit"
	r = run_full(f, e, nil, "--vault", f.vault, "--commit", f.commit, "run", "--dry-run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect(t, os.exists(join(f, "home", ".local", "state", "ravnix-wiki", "lock")))
	testing.expect_value(t, len(commit_calls(f)), 2)
}

@(test)
a_vault_without_obsidian_gives_78 :: proc(t: ^testing.T) {
	f := fixture(t, with_obsidian = false)
	defer fixture_destroy(f)
	write_file(f, join(f, "vault", "Note.md"), "keep\n")
	before := snapshot_tree(f, f.vault)
	steps := []wiki.Step{index_step()}
	t_index_text = "new\n"
	r := run(f, steps, "run", "index")
	testing.expect_value(t, r.code, wiki.EX_CONFIG)
	testing.expect(t, strings.has_prefix(r.err, "ravnix-wiki: "))
	testing.expect_value(t, len(lines(f, r.err)), 1)
	testing.expect_value(t, len(commit_calls(f)), 0)
	testing.expect(t, !os.exists(f.state))
	expect_snapshots_equal(t, before, snapshot_tree(f, f.vault))

	// A plain file named .obsidian is no vault either.
	write_file(f, join(f, "vault", ".obsidian"), "not a directory\n")
	r = run(f, steps, "run", "index")
	testing.expect_value(t, r.code, wiki.EX_CONFIG)
}
