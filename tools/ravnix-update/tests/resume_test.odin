// The whole run: the steps in order from the state, the resume after a
// stop, --fresh, and the state gone once a run is done.
package ravnix_update_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import ru ".."

TIP_SHA :: "f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1f1"
SAVED_SUMMARY :: "Inputs:\n  nixpkgs aaaaaaa (2025-12-01) -> bbbbbbb (2025-12-10)\nhuginn: kernel 6.1 -> 6.2, nvidia none -> none, closure +1.0 MiB in 2 packages\n"

// expect_in_order checks that each text comes in the trace after the one
// before it.
expect_in_order :: proc(t: ^testing.T, w: ^Fake_World, texts: ..string, loc := #caller_location) {
	at := 0
	for text in texts {
		i := trace_index(w, text, at)
		testing.expectf(t, i >= 0, "%q does not come after trace entry %d", text, at - 1, loc = loc)
		if i < 0 {
			return
		}
		at = i + 1
	}
}

// run_env is a world in which every step goes through: both checkouts
// clean and level with their remotes, the key's last touch still held, a
// lock that moves, one bench, the gate green at once and a private lock
// that moves on the pin. ravnix is on ravnix_branch.
run_env :: proc(t: ^testing.T, ravnix_branch: string) -> ^Env {
	e := env_make(t)
	// The locks are made with the context's allocator: the test's arena.
	context.allocator = e.a
	e.r.cfg.inputs = INPUTS[:]
	e.r.cfg.apply_commands = APPLY[:]
	e.r.cfg.gate_timeout_minutes = 90
	w := e.w
	w.answers["nix"] = answer(w, 0, "/nix/store/aaaa-host\n", "")
	w.answers["gh"] = answer(w, 0, "success\n", "")
	answer_at(w, RAVNIX, "git symbolic-ref --short HEAD", 0, strings.concatenate({ravnix_branch, "\n"}, e.a))
	answer_at(w, RAVNIX, "git symbolic-ref HEAD", 0, strings.concatenate({"refs/heads/", ravnix_branch, "\n"}, e.a))
	answer_at(w, RAVNIX, "git rev-list --left-right --count " + BUMP + "...origin/main", 0, "2\t0\n")
	answer_at(w, PRIVATE, "git symbolic-ref --short HEAD", 0, "main\n")
	answer_at(w, RAVNIX, "git remote get-url origin", 0, "git@github.com:o/ravnix.git\n")
	answer_at(w, PRIVATE, "git remote get-url origin", 0, "ssh://git@forge.example:2222/o/private.git\n")
	answer_at(w, "", "ssh -O check git@github.com", 0, "")
	answer_at(w, "", "ssh -O check -p 2222 git@forge.example", 0, "")
	answer_at(w, RAVNIX, "git rev-list --left-right --count main...origin/main", 0, "0\t0\n")
	answer_at(w, PRIVATE, "git rev-list --left-right --count main...origin/main", 0, "0\t0\n")
	answer_at(w, RAVNIX, "git show main:flake.lock", 0, old_lock())
	answer_at(w, RAVNIX, "git show HEAD:flake.lock", 0, new_lock())
	answer_at(w, RAVNIX, "git show :flake.lock", 0, new_lock())
	answer_at(w, RAVNIX, "nix eval .#checks.x86_64-linux --apply builtins.attrNames --json", 0, `["ravnix-update-bench","ravnix-update-tests"]`)
	answer_at(w, RAVNIX, "git rev-parse refs/heads/" + BUMP, 0, TIP_SHA + "\n")
	answer_at(w, RAVNIX, "git rev-parse refs/heads/" + TODAY_BRANCH, 0, TIP_SHA + "\n")
	answer_at(w, RAVNIX, "gh pr create --base main --head " + BUMP + " --fill-first", 0, "https://github.com/o/ravnix/pull/12\n")
	answer_at(w, RAVNIX, "gh pr create --base main --head " + TODAY_BRANCH + " --fill-first", 0, "https://github.com/o/ravnix/pull/12\n")
	answer_at(w, PRIVATE, "git rev-parse origin/main", 0, BASE + "\n")
	answer_at(w, PRIVATE, "git rev-parse refs/heads/main", 0, PRIVATE_TIP + "\n")
	answer_at(w, PRIVATE, "git status --porcelain --untracked-files=no -- flake.lock", 0, " M flake.lock\n")
	answer_at(w, RAVNIX, "git rev-list --count main.." + BUMP, 0, "0\n")
	answer_at(w, RAVNIX, "git rev-list --count main.." + TODAY_BRANCH, 0, "0\n")
	answer_at(w, PRIVATE, "git show :flake.lock", 0, fmt.aprintf(`{{"nodes":{{"root":{{"inputs":{{"ravnix":"ravnix"}}}},"ravnix":{{"locked":{{"lastModified":1765324800,"rev":"%s","type":"github"}}}}}},"root":"root","version":7}}`, PIN_REV, allocator = e.a))
	return e
}

run_of :: proc(e: ^Env, fresh := false) -> int {
	return ru.run_in(e.r.cfg, e.r.hooks, fresh, e.dir)
}

save_of :: proc(t: ^testing.T, e: ^Env, st: ru.State) {
	if !ru.save_state(e.dir, st) {
		testing.fail_now(t, "cannot save the state")
	}
}

@(test)
full_run_against_fakes :: proc(t: ^testing.T) {
	e := run_env(t, "main")
	defer env_destroy(e)
	context.allocator = e.a
	// Before the bump HEAD holds the old lock, after its commit the new one.
	answer_seq(e.w, RAVNIX, "git show HEAD:flake.lock", answer(e.w, 0, old_lock(), ""), answer(e.w, 0, new_lock(), ""))
	append(&e.w.lines, "y", "", "")
	testing.expect_value(t, run_of(e), 0)
	expect_in_order(
		t,
		e.w,
		"$ git symbolic-ref --short HEAD",
		"$ git fetch origin",
		"$ git fetch origin",
		"$ git checkout -b " + TODAY_BRANCH,
		"$ nix flake update nixpkgs home-manager disko catppuccin",
		"$ git commit -m build(flake): bump",
		"$ nix eval .#checks.x86_64-linux --apply builtins.attrNames --json",
		"$ nix build --no-link --print-out-paths .#checks.x86_64-linux.ravnix-update-bench.measure",
		"$ install -m 644 /nix/store/aaaa-host/baseline.json tools/ravnix-update/bench/baseline.json",
		"$ nix build --no-link --print-out-paths " + OVERRIDE + " /src/private#nixosConfigurations.huginn",
		"$ nix build --no-link --print-out-paths " + OVERRIDE + " /src/private#nixosConfigurations.muninn",
		"huginn: kernel",
		"$ git push -u origin " + TODAY_BRANCH,
		"$ gh pr create",
		"$ gh pr merge 12 --merge --match-head-commit " + TIP_SHA,
		"$ git checkout main",
		"$ git merge --ff-only origin/main",
		"$ nix flake update ravnix",
		"$ nix build --no-link .#nixosConfigurations.huginn",
		"$ git commit -m " + PIN_SUBJECT,
		"$ " + PIN_PUSH,
		"huginn: kernel",
		"Update the systems now? [y/N]",
		"$ update-huginn",
		"$ update-muninn --verbose",
	)
	testing.expect_value(t, count(e.w, "nix build --no-link --print-out-paths .#checks.x86_64-linux.ravnix-update-tests"), 0)
	testing.expect(t, !strings.contains(output(e.w), "stopped"), output(e.w))
	testing.expect_value(t, len(e.w.lines), 0)
	_, found, _ := ru.load_state(e.dir)
	testing.expect(t, !found)
}

@(test)
resume_redoes_baselines_and_keeps_fix_commits :: proc(t: ^testing.T) {
	// The run stopped at Build after its push of OLD_SHA; Claude committed a
	// fix on the branch, so its tip is TIP_SHA now.
	e := run_env(t, BUMP)
	defer env_destroy(e)
	context.allocator = e.a
	save_of(t, e, {step = .Build, branch = BUMP, pushed_sha = OLD_SHA, pushed_at = 1_799_999_000, bumped_at = 1_799_999_000, log = "old.log"})
	append(&e.w.lines, "")
	testing.expect_value(t, run_of(e), 0)
	testing.expect_value(t, count(e.w, "git checkout -b"), 0)
	testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 0)
	expect_in_order(
		t,
		e.w,
		"$ git fetch origin",
		"$ nix eval .#checks.x86_64-linux --apply builtins.attrNames --json",
		"$ nix build --no-link --print-out-paths .#checks.x86_64-linux.ravnix-update-bench.measure",
		"$ nix build --no-link --print-out-paths " + OVERRIDE,
		"$ git push -u origin " + BUMP,
		"$ gh pr merge 12 --merge --match-head-commit " + TIP_SHA,
		"$ nix flake update ravnix",
	)
	testing.expect(t, !strings.contains(output(e.w), "stopped"), output(e.w))
}

@(test)
resume_keeps_its_step_when_preflight_refuses :: proc(t: ^testing.T) {
	e := run_env(t, BUMP)
	defer env_destroy(e)
	context.allocator = e.a
	save_of(t, e, {step = .Build, branch = BUMP})
	answer_at(e.w, RAVNIX, "git status --porcelain --untracked-files=no", 0, " M flake.nix\n")
	append(&e.w.lines, "n")
	testing.expect_value(t, run_of(e), 1)
	testing.expect_value(t, count(e.w, "git fetch"), 0)
	st, found, _ := ru.load_state(e.dir)
	testing.expect(t, found)
	testing.expect_value(t, st.step, ru.Step.Build)
	testing.expect_value(t, st.branch, BUMP)
}

@(test)
fresh_asks_then_drops_branch :: proc(t: ^testing.T) {
	e := run_env(t, "main")
	defer env_destroy(e)
	context.allocator = e.a
	save_of(t, e, {step = .Merge, branch = BUMP, pr = 12, pushed_sha = OLD_SHA})
	// Preflight refuses after the drop, so the test ends there.
	answer_at(e.w, RAVNIX, "git status --porcelain --untracked-files=no", 0, " M README.md\n")
	append(&e.w.lines, "y", "n")
	testing.expect_value(t, run_of(e, true), 1)
	expect_in_order(
		t,
		e.w,
		"Throw away the branch " + BUMP,
		"$ git checkout main",
		"$ git branch -D " + BUMP,
		"$ gh api -X DELETE repos/{owner}/{repo}/git/refs/heads/" + BUMP,
		"$ git symbolic-ref --short HEAD",
		"stopped at Preflight",
	)
	st, found, _ := ru.load_state(e.dir)
	testing.expect(t, found)
	testing.expect_value(t, st.step, ru.Step.Preflight)
	testing.expect_value(t, st.branch, "")
	testing.expect_value(t, st.pr, 0)
	testing.expect_value(t, st.pushed_sha, "")
}

@(test)
fresh_declined_keeps_everything :: proc(t: ^testing.T) {
	e := run_env(t, BUMP)
	defer env_destroy(e)
	context.allocator = e.a
	save_of(t, e, {step = .Merge, branch = BUMP})
	append(&e.w.lines, "")
	testing.expect_value(t, run_of(e, true), 0)
	testing.expect_value(t, len(e.w.calls), 0)
	st, found, _ := ru.load_state(e.dir)
	testing.expect(t, found)
	testing.expect_value(t, st.step, ru.Step.Merge)
	testing.expect_value(t, st.branch, BUMP)
}

@(test)
done_clears_state :: proc(t: ^testing.T) {
	e := run_env(t, "main")
	defer env_destroy(e)
	context.allocator = e.a
	save_of(t, e, {step = .Ask, summary = SAVED_SUMMARY})
	append(&e.w.lines, "")
	testing.expect_value(t, run_of(e), 0)
	_, found, _ := ru.load_state(e.dir)
	testing.expect(t, !found)
}

@(test)
resume_at_ask_prints_saved_summary :: proc(t: ^testing.T) {
	e := run_env(t, "main")
	defer env_destroy(e)
	context.allocator = e.a
	save_of(t, e, {step = .Ask, summary = SAVED_SUMMARY})
	append(&e.w.lines, "")
	testing.expect_value(t, run_of(e), 0)
	expect_in_order(t, e.w, "$ git fetch origin", SAVED_SUMMARY, "Update the systems now? [y/N]")
	testing.expect_value(t, count(e.w, "nix"), 0)
}

@(test)
run_is_locked :: proc(t: ^testing.T) {
	e := run_env(t, "main")
	defer env_destroy(e)
	context.allocator = e.a
	held, status := ru.take_run_lock(e.dir)
	testing.expect_value(t, status, 0)
	defer os.close(held)
	testing.expect_value(t, run_of(e), 75)
	testing.expect_value(t, len(e.w.calls), 0)
	testing.expect(t, strings.contains(output(e.w), "another ravnix-update runs"))
}

// expect_text_order checks that each text comes in the output after the one
// before it.
expect_text_order :: proc(t: ^testing.T, out: string, texts: ..string, loc := #caller_location) {
	at := 0
	for text in texts {
		i := strings.index(out[at:], text)
		testing.expectf(t, i >= 0, "%q does not come after offset %d in %q", text, at, out, loc = loc)
		if i < 0 {
			return
		}
		at += i + len(text)
	}
}

@(test)
steps_say_what_they_do :: proc(t: ^testing.T) {
	e := run_env(t, "main")
	defer env_destroy(e)
	context.allocator = e.a
	e.w.columns = 80
	e.w.ticks = 1
	answer_seq(e.w, RAVNIX, "git show HEAD:flake.lock", answer(e.w, 0, old_lock(), ""), answer(e.w, 0, new_lock(), ""))
	append(&e.w.lines, "y", "", "")
	testing.expect_value(t, run_of(e), 0)
	expect_text_order(
		t,
		output(e.w),
		"checking ravnix",
		"checking private",
		"fetching ravnix",
		"fetching private",
		"updating nixpkgs",
		"0 of 1 measured, now ravnix-update",
		"huginn: reading the old version",
		"huginn: comparing versions",
		"huginn: building",
		"huginn: comparing the closures",
		"muninn: reading the old version",
		"muninn: comparing versions",
		"muninn: building",
		"pushing the branch",
		"updating the ravnix pin",
		"building huginn on the pinned ravnix",
		"pushing",
	)
}

@(test)
steps_leave_their_results :: proc(t: ^testing.T) {
	e := run_env(t, "main")
	defer env_destroy(e)
	context.allocator = e.a
	answer_seq(e.w, RAVNIX, "git show HEAD:flake.lock", answer(e.w, 0, old_lock(), ""), answer(e.w, 0, new_lock(), ""))
	append(&e.w.lines, "y", "", "")
	testing.expect_value(t, run_of(e), 0)
	out := output(e.w)
	testing.expect(t, !strings.contains(out, "\x1b"), out)
	results := []string {
		"[1/7] Preflight   both checkouts clean, main up to date",
		"[2/7] Bump        disko 2025-12-01 -> 2025-12-10, nixpkgs 2025-12-01 -> 2025-12-10",
		"[3/7] Baselines   1 measured, ",
		"[4/7] Build       huginn and muninn build",
		"[5/7] Merge       pull request 12 merged",
		"[6/7] Pin         ravnix 1234567 pinned and pushed",
	}
	for r in results {
		testing.expect_value(t, strings.count(out, r), 1)
	}
	expect_text_order(t, out, ..results)
}

@(test)
a_resume_starts_at_its_step :: proc(t: ^testing.T) {
	e := run_env(t, "main")
	defer env_destroy(e)
	context.allocator = e.a
	e.w.columns = 80
	e.w.ticks = 1
	save_of(t, e, {step = .Pin, log = "old.log"})
	append(&e.w.lines, "", "", "")
	testing.expect_value(t, run_of(e), 0)
	out := output(e.w)
	for n in 2 ..= 5 {
		testing.expect(t, !strings.contains(out, fmt.tprintf("[%d/7]", n)), out)
	}
	testing.expect(t, strings.contains(out, "[1/7] Preflight"), out)
	testing.expect(t, strings.contains(out, "[6/7] Pin"), out)
}

GO_ON :: "Go on with the update? [Y/n] "

// stop_env is a run that stands at Build and stops there once.
stop_env :: proc(t: ^testing.T) -> ^Env {
	e := run_env(t, BUMP)
	context.allocator = e.a
	save_of(t, e, {step = .Build, branch = BUMP})
	answer_at(e.w, PRIVATE, HUGINN_BUILD, 1, "", "it failed\n")
	return e
}

HUGINN_BUILD :: "nix build --no-link --print-out-paths " + OVERRIDE + " /src/private#nixosConfigurations.huginn.config.system.build.toplevel"

// expect_stopped_at_build runs the tool once and wants the state to stand at
// Build, after one preflight and the Claude sessions given.
expect_stopped_at_build :: proc(t: ^testing.T, e: ^Env, claudes: int, loc := #caller_location) {
	testing.expect_value(t, run_of(e), 1, loc)
	testing.expect_value(t, count(e.w, "claude"), claudes, loc)
	testing.expect_value(t, count_in(e.w, RAVNIX, "git symbolic-ref --short HEAD"), 1, loc)
	st, found, _ := ru.load_state(e.dir)
	testing.expect(t, found, loc = loc)
	testing.expect_value(t, st.step, ru.Step.Build, loc)
	testing.expect_value(t, st.branch, BUMP, loc)
}

@(test)
no_ends_the_run_and_keeps_the_state :: proc(t: ^testing.T) {
	e := stop_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "2", "n")
	expect_stopped_at_build(t, e, 1)
	expect_in_order(t, e.w, "stopped at Build", "$ claude ", GO_ON)
}

@(test)
end_of_input_after_claude_keeps_the_state :: proc(t: ^testing.T) {
	e := stop_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "2")
	expect_stopped_at_build(t, e, 1)
	expect_in_order(t, e.w, "$ claude ", GO_ON)
}

@(test)
without_claude_nothing_more_is_asked :: proc(t: ^testing.T) {
	e := stop_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "3", "y")
	expect_stopped_at_build(t, e, 0)
	testing.expect_value(t, len(e.w.lines), 1)
	testing.expect(t, !strings.contains(output(e.w), GO_ON), output(e.w))
}

@(test)
goes_on_after_a_failed_apply :: proc(t: ^testing.T) {
	e := run_env(t, "main")
	defer env_destroy(e)
	context.allocator = e.a
	save_of(t, e, {step = .Ask, summary = SAVED_SUMMARY})
	answer_seq(e.w, "", "update-huginn", answer(e.w, 2, "", ""), answer(e.w, 0, "", ""))
	// Update, Enter, Claude, go on, update, Enter, Enter.
	append(&e.w.lines, "y", "", "y", "", "y", "", "")
	testing.expect_value(t, run_of(e), 0)
	expect_in_order(t, e.w, "$ update-huginn", "$ claude ", GO_ON, "Update the systems now? [y/N]", "$ update-huginn", "$ update-muninn --verbose")
	testing.expect_value(t, len(e.w.lines), 0)
	_, found, _ := ru.load_state(e.dir)
	testing.expect(t, !found)
}
