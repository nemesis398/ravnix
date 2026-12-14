// Step 2 to 4: the bump on its branch, the baselines and the build of each
// host, with its summary.
package ravnix_update_tests

import "core:fmt"
import "core:strings"
import "core:testing"
import ru ".."

// The fake clock's day, 1_800_000_000 in UTC.
TODAY_BRANCH :: "chore/bump-inputs-2027-01-15"
OVERRIDE :: "--override-input ravnix git+file:/src/ravnix"

@(rodata)
INPUTS := [?]string{"nixpkgs", "home-manager", "disko", "catppuccin"}

bump_env :: proc(t: ^testing.T) -> ^Env {
	e := env_make(t)
	// The inputs point at a static array: a literal's backing would be
	// this procedure's frame.
	e.r.cfg.inputs = INPUTS[:]
	e.r.state.branch = ""
	// The branch has no commit of its own, and main holds the old lock.
	context.allocator = e.a
	answer_at(e.w, RAVNIX, "git rev-list --count main.." + TODAY_BRANCH, 0, "0\n")
	answer_at(e.w, RAVNIX, "git show main:flake.lock", 0, old_lock())
	return e
}

old_lock :: proc() -> string {
	return lock_json("aaaaaaa1111111111111111111111111111111aa", "ddddddd1111111111111111111111111111111dd", "ccccccc", "eeeeeee", DAY_OLD, DAY_OLD)
}

new_lock :: proc() -> string {
	return lock_json("bbbbbbb2222222222222222222222222222222bb", "fffffff2222222222222222222222222222222ff", "ccccccc", "eeeeeee", DAY_NEW, DAY_NEW)
}

// index_of is the place of the first call in dir starting with prefix, or -1.
index_of :: proc(w: ^Fake_World, dir, prefix: string) -> int {
	for c, i in w.calls {
		if w.dirs[i] == dir && strings.has_prefix(c, prefix) {
			return i
		}
	}
	return -1
}

@(test)
bump_nothing_new_skips_to_pin :: proc(t: ^testing.T) {
	e := bump_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, RAVNIX, "git show HEAD:flake.lock", 0, old_lock())
	answer_at(e.w, RAVNIX, "git show :flake.lock", 0, old_lock())
	testing.expect(t, ru.bump(&e.r))
	testing.expect_value(t, e.r.state.step, ru.Step.Pin)
	testing.expect_value(t, e.r.state.branch, "")
	testing.expect_value(t, count_in(e.w, RAVNIX, "git checkout -b " + TODAY_BRANCH), 1)
	testing.expect_value(t, count_in(e.w, RAVNIX, "nix flake update nixpkgs home-manager disko catppuccin"), 1)
	testing.expect_value(t, count_in(e.w, RAVNIX, "git checkout main"), 1)
	testing.expect_value(t, count_in(e.w, RAVNIX, "git branch -d " + TODAY_BRANCH), 1)
	testing.expect(t, index_of(e.w, RAVNIX, "git checkout main") < index_of(e.w, RAVNIX, "git branch -d"))
	testing.expect_value(t, count(e.w, "git commit"), 0)
	testing.expect(t, strings.contains(output(e.w), "nothing new"))
}

@(test)
bump_commits_lock_on_branch :: proc(t: ^testing.T) {
	e := bump_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, RAVNIX, "git show HEAD:flake.lock", 0, old_lock())
	answer_at(e.w, RAVNIX, "git show :flake.lock", 0, new_lock())
	testing.expect(t, ru.bump(&e.r))
	testing.expect_value(t, e.r.state.branch, TODAY_BRANCH)
	testing.expect_value(t, e.r.state.step, ru.Step.Bump)
	branch := index_of(e.w, RAVNIX, "git checkout -b " + TODAY_BRANCH)
	update := index_of(e.w, RAVNIX, "nix flake update nixpkgs home-manager disko catppuccin")
	add := index_of(e.w, RAVNIX, "git add flake.lock")
	commit := index_of(e.w, RAVNIX, "git commit -m build(flake): bump disko and nixpkgs to nixpkgs bbbbbbb of 2025-12-10 -m ")
	testing.expect(t, branch >= 0 && branch < update && update < add && add < commit)
	testing.expect(t, strings.contains(e.w.calls[commit], "nixpkgs 2025-12-01 aaaaaaa -> 2025-12-10 bbbbbbb"))
	expect_asks(t, e.w, "git commit", true)
	expect_asks(t, e.w, "git checkout", false)
	testing.expect_value(t, count(e.w, "git branch -d"), 0)

	// A resume at the bump stays on the branch preflight found.
	f := bump_env(t)
	defer env_destroy(f)
	context.allocator = f.a
	f.r.state.branch = TODAY_BRANCH
	answer_at(f.w, RAVNIX, "git show HEAD:flake.lock", 0, old_lock())
	answer_at(f.w, RAVNIX, "git show :flake.lock", 0, new_lock())
	testing.expect(t, ru.bump(&f.r))
	testing.expect_value(t, count(f.w, "git checkout"), 0)
	testing.expect_value(t, count(f.w, "git commit"), 1)
}

@(test)
baselines_install_each_measure :: proc(t: ^testing.T) {
	e := bump_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, RAVNIX, "nix eval .#checks.x86_64-linux --apply builtins.attrNames --json", 0, `["energy-bench","template-bench","workbench-server","ravnix-update-bench"]`)
	for name in ([]string{"energy", "template", "ravnix-update"}) {
		answer_at(e.w, RAVNIX, fmt.aprintf("nix build --no-link --print-out-paths .#checks.x86_64-linux.%s-bench.measure", name), 0, fmt.aprintf("/nix/store/m-%s\n", name))
	}
	answer_at(e.w, RAVNIX, "git status --porcelain --untracked-files=no", 0, " M tools/energy/bench/baseline.json\n M tools/_template/bench/baseline.json\n")
	testing.expect(t, ru.record_baselines(&e.r))
	testing.expect_value(t, count(e.w, "nix build"), 3)
	testing.expect_value(t, count_in(e.w, RAVNIX, "install -m 644 /nix/store/m-energy/baseline.json tools/energy/bench/baseline.json"), 1)
	testing.expect_value(t, count_in(e.w, RAVNIX, "install -m 644 /nix/store/m-template/baseline.json tools/_template/bench/baseline.json"), 1)
	testing.expect_value(t, count_in(e.w, RAVNIX, "install -m 644 /nix/store/m-ravnix-update/baseline.json tools/ravnix-update/bench/baseline.json"), 1)
	testing.expect_value(t, count_in(e.w, RAVNIX, "git add -- tools/energy/bench/baseline.json tools/_template/bench/baseline.json"), 1)
	testing.expect_value(t, count_in(e.w, RAVNIX, "git commit -m perf(tools): record the baselines on the bumped nixpkgs"), 1)

	// No count moved: nothing to commit.
	f := bump_env(t)
	defer env_destroy(f)
	context.allocator = f.a
	answer_at(f.w, RAVNIX, "nix eval .#checks.x86_64-linux --apply builtins.attrNames --json", 0, `["energy-bench"]`)
	answer_at(f.w, RAVNIX, "nix build --no-link --print-out-paths .#checks.x86_64-linux.energy-bench.measure", 0, "/nix/store/m-energy\n")
	testing.expect(t, ru.record_baselines(&f.r))
	testing.expect_value(t, count(f.w, "git commit"), 0)

	// A measurement that fails is a stop at the baselines.
	g := bump_env(t)
	defer env_destroy(g)
	context.allocator = g.a
	answer_at(g.w, RAVNIX, "nix eval .#checks.x86_64-linux --apply builtins.attrNames --json", 0, `["energy-bench"]`)
	answer_at(g.w, RAVNIX, "nix build --no-link --print-out-paths .#checks.x86_64-linux.energy-bench.measure", 1, "", "error: build failed\n")
	testing.expect(t, !ru.record_baselines(&g.r))
	testing.expect_value(t, g.r.state.step, ru.Step.Baselines)
	testing.expect_value(t, count(g.w, "install"), 0)
}

// words joins the words of a command as the fake world records it.
words :: proc(parts: ..string) -> string {
	return strings.join(parts, " ")
}

host_ref :: proc(host, attr: string) -> string {
	return fmt.aprintf("/src/private#nixosConfigurations.%s.config.%s", host, attr)
}

// host_answers makes host evaluate and build; its old closure is in the
// store when present.
host_answers :: proc(w: ^Fake_World, host: string, present: bool) {
	old := fmt.aprintf("/nix/store/old-%s", host)
	new := fmt.aprintf("/nix/store/new-%s", host)
	answer_at(w, PRIVATE, words("nix eval --raw", host_ref(host, "system.build.toplevel")), 0, old)
	answer_at(w, PRIVATE, words("nix path-info", old), 0 if present else 1, old if present else "", "" if present else "error: path is not valid\n")
	answer_at(w, PRIVATE, words("nix eval --raw", host_ref(host, "boot.kernelPackages.kernel.version")), 0, "6.12.1")
	answer_at(w, PRIVATE, words("nix eval --raw", OVERRIDE, host_ref(host, "boot.kernelPackages.kernel.version")), 0, "6.12.9")
	answer_at(w, PRIVATE, words("nix eval --raw", host_ref(host, "hardware"), "--apply", ru.NVIDIA_VERSION), 0, "580.1")
	answer_at(w, PRIVATE, words("nix eval --raw", OVERRIDE, host_ref(host, "hardware"), "--apply", ru.NVIDIA_VERSION), 0, "580.2")
	answer_at(w, PRIVATE, words("nix build --no-link --print-out-paths", OVERRIDE, host_ref(host, "system.build.toplevel")), 0, strings.concatenate({new, "\n"}))
	answer_at(w, PRIVATE, fmt.aprintf("nix store diff-closures %s %s", old, new), 0, "firefox: 140.0 → 141.0, +2048.0 KiB\nglibc: \x1b[31;1m-1024.0 KiB\x1b[0m\n")
}

build_env :: proc(t: ^testing.T) -> ^Env {
	e := bump_env(t)
	context.allocator = e.a
	e.r.state.branch = TODAY_BRANCH
	clean_checkouts(e.w)
	answer_at(e.w, RAVNIX, "git show main:flake.lock", 0, old_lock())
	answer_at(e.w, RAVNIX, "git show HEAD:flake.lock", 0, new_lock())
	return e
}

@(test)
build_uses_override_input :: proc(t: ^testing.T) {
	e := build_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	host_answers(e.w, "huginn", true)
	host_answers(e.w, "muninn", true)
	s, ok := ru.build_hosts(&e.r)
	testing.expect(t, ok)
	for host in ([]string{"huginn", "muninn"}) {
		testing.expect_value(t, count_in(e.w, PRIVATE, words("nix build --no-link --print-out-paths", OVERRIDE, host_ref(host, "system.build.toplevel"))), 1)
		testing.expect_value(t, count_in(e.w, PRIVATE, fmt.aprintf("nix store diff-closures /nix/store/old-%s /nix/store/new-%s", host, host)), 1)
	}
	testing.expect_value(t, count(e.w, "nix build"), 2)
	testing.expect_value(t, len(s.changes), 2)
	if testing.expect_value(t, len(s.hosts), 2) {
		h := s.hosts[1]
		testing.expect_value(t, h.host, "muninn")
		testing.expect(t, h.old_on_machine)
		testing.expect_value(t, h.old_kernel, "6.12.1")
		testing.expect_value(t, h.new_kernel, "6.12.9")
		testing.expect_value(t, h.new_nvidia, "580.2")
		testing.expect_value(t, h.closure, "+1.0 MiB in 2 packages")
	}

	// A host that does not build is a stop at the build.
	f := build_env(t)
	defer env_destroy(f)
	context.allocator = f.a
	host_answers(f.w, "huginn", true)
	answer_at(f.w, PRIVATE, words("nix build --no-link --print-out-paths", OVERRIDE, host_ref("huginn", "system.build.toplevel")), 1, "", "error: linux 7.2 was removed\n")
	_, ok = ru.build_hosts(&f.r)
	testing.expect(t, !ok)
	testing.expect_value(t, f.r.state.step, ru.Step.Build)
	testing.expect(t, strings.contains(output(f.w), "linux 7.2 was removed"))
}

@(test)
summary_marks_missing_old_closure :: proc(t: ^testing.T) {
	e := build_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	host_answers(e.w, "huginn", false)
	host_answers(e.w, "muninn", true)
	s, ok := ru.build_hosts(&e.r)
	testing.expect(t, ok)
	testing.expect_value(t, count(e.w, "nix store diff-closures /nix/store/old-huginn"), 0)
	testing.expect_value(t, count(e.w, "nix store diff-closures /nix/store/old-muninn"), 1)
	if !testing.expect_value(t, len(s.hosts), 2) {
		return
	}
	testing.expect(t, !s.hosts[0].old_on_machine)
	clear(&e.w.out)
	out := ru.summary_text(s)
	testing.expect(t, strings.contains(out, "nixpkgs 2025-12-01 aaaaaaa -> 2025-12-10 bbbbbbb"))
	testing.expect(t, strings.contains(out, "huginn: kernel 6.12.1 -> 6.12.9, nvidia 580.1 -> 580.2, old closure not on this machine"))
	testing.expect(t, strings.contains(out, "muninn: kernel 6.12.1 -> 6.12.9, nvidia 580.1 -> 580.2, closure +1.0 MiB in 2 packages"))
}

@(test)
build_announces_private_host_key :: proc(t: ^testing.T) {
	e := build_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	host_answers(e.w, "huginn", true)
	host_answers(e.w, "muninn", true)
	e.w.answers["ssh"] = answer(e.w, 255, "", "Control socket connect: No such file or directory\n")
	append(&e.w.lines, "")
	_, ok := ru.build_hosts(&e.r)
	testing.expect(t, ok)
	testing.expect(t, strings.contains(output(e.w), "Next: build of the hosts in the private flake on forge.example. Press Enter, then touch the key when it blinks: "))
	testing.expect_value(t, len(e.w.lines), 0)
	// Only the first eval of the private flake may fetch an input over SSH.
	expect_asks(t, e.w, "nix eval --raw /src/private#nixosConfigurations.huginn.config.system.build.toplevel", true)
	expect_asks(t, e.w, "nix eval --raw /src/private#nixosConfigurations.huginn.config.boot", false)
	expect_asks(t, e.w, "nix build", false)
	ssh := index_of(e.w, "", "ssh -O check -p 2222 git@forge.example")
	first_nix := index_of(e.w, PRIVATE, "nix ")
	testing.expect(t, ssh >= 0 && ssh < first_nix)
	testing.expect_value(t, count(e.w, "ssh"), 1)
}

@(test)
bump_subject_names_nixpkgs_only_when_it_moved :: proc(t: ^testing.T) {
	e := bump_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, RAVNIX, "git show HEAD:flake.lock", 0, old_lock())
	answer_at(e.w, RAVNIX, "git show :flake.lock", 0, disko_only_lock())
	testing.expect(t, ru.bump(&e.r))
	testing.expect_value(t, count_in(e.w, RAVNIX, "git commit -m build(flake): bump disko -m "), 1)
	testing.expect_value(t, count(e.w, "nixpkgs bbbbbbb"), 0)
}

// disko_only_lock is old_lock with disko moved and nothing else.
disko_only_lock :: proc() -> string {
	return lock_json("aaaaaaa1111111111111111111111111111111aa", "fffffff2222222222222222222222222222222ff", "ccccccc", "eeeeeee", DAY_OLD, DAY_NEW)
}

@(test)
baselines_text_without_a_nixpkgs_move :: proc(t: ^testing.T) {
	// The branch moved disko only.
	e := bump_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, RAVNIX, "git show HEAD:flake.lock", 0, disko_only_lock())
	answer_at(e.w, RAVNIX, "nix eval .#checks.x86_64-linux --apply builtins.attrNames --json", 0, `["energy-bench"]`)
	answer_at(e.w, RAVNIX, "nix build --no-link --print-out-paths .#checks.x86_64-linux.energy-bench.measure", 0, "/nix/store/m-energy\n")
	answer_at(e.w, RAVNIX, "git status --porcelain --untracked-files=no", 0, " M tools/energy/bench/baseline.json\n")
	testing.expect(t, ru.record_baselines(&e.r))
	testing.expect_value(t, count_in(e.w, RAVNIX, "git commit -m perf(tools): record the moved baselines -m "), 1)
	testing.expect_value(t, count(e.w, "nixpkgs"), 0)

	// With nixpkgs moved both stay as they are.
	f := bump_env(t)
	defer env_destroy(f)
	context.allocator = f.a
	answer_at(f.w, RAVNIX, "git show HEAD:flake.lock", 0, new_lock())
	answer_at(f.w, RAVNIX, "nix eval .#checks.x86_64-linux --apply builtins.attrNames --json", 0, `["energy-bench"]`)
	answer_at(f.w, RAVNIX, "nix build --no-link --print-out-paths .#checks.x86_64-linux.energy-bench.measure", 0, "/nix/store/m-energy\n")
	answer_at(f.w, RAVNIX, "git status --porcelain --untracked-files=no", 0, " M tools/energy/bench/baseline.json\n")
	testing.expect(t, ru.record_baselines(&f.r))
	testing.expect_value(t, count_in(f.w, RAVNIX, "git commit -m perf(tools): record the baselines on the bumped nixpkgs -m The bumped nixpkgs moved the callgrind counts of energy"), 1)
}

@(test)
baselines_text_when_the_locks_do_not_differ_or_cannot_be_read :: proc(t: ^testing.T) {
	// No change at all is no nixpkgs move: the "moved" text, not the bump's.
	e := bump_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, RAVNIX, "git show HEAD:flake.lock", 0, old_lock())
	answer_at(e.w, RAVNIX, "nix eval .#checks.x86_64-linux --apply builtins.attrNames --json", 0, `["energy-bench"]`)
	answer_at(e.w, RAVNIX, "nix build --no-link --print-out-paths .#checks.x86_64-linux.energy-bench.measure", 0, "/nix/store/m-energy\n")
	answer_at(e.w, RAVNIX, "git status --porcelain --untracked-files=no", 0, " M tools/energy/bench/baseline.json\n")
	testing.expect(t, ru.record_baselines(&e.r))
	testing.expect_value(t, count_in(e.w, RAVNIX, "git commit -m perf(tools): record the moved baselines -m "), 1)

	// A lock that cannot be read counts as moved: the text says what it always said.
	f := bump_env(t)
	defer env_destroy(f)
	context.allocator = f.a
	answer_at(f.w, RAVNIX, "git show HEAD:flake.lock", 128, "", "fatal: bad object\n")
	answer_at(f.w, RAVNIX, "nix eval .#checks.x86_64-linux --apply builtins.attrNames --json", 0, `["energy-bench"]`)
	answer_at(f.w, RAVNIX, "nix build --no-link --print-out-paths .#checks.x86_64-linux.energy-bench.measure", 0, "/nix/store/m-energy\n")
	answer_at(f.w, RAVNIX, "git status --porcelain --untracked-files=no", 0, " M tools/energy/bench/baseline.json\n")
	testing.expect(t, ru.record_baselines(&f.r))
	testing.expect_value(t, count_in(f.w, RAVNIX, "git commit -m perf(tools): record the baselines on the bumped nixpkgs -m "), 1)
}
