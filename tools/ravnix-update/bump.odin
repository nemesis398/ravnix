// Step 2 and 3: bump the moving inputs on a branch of their own, then record
// every bench's baseline again on the bumped nixpkgs. Each commits on the
// branch, so the tree is clean between the steps.
package ravnix_update

import "core:encoding/json"
import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

BUMP_BRANCH_PREFIX :: "chore/bump-inputs-"
BASELINES_SUBJECT :: "perf(tools): record the baselines on the bumped nixpkgs"
BASELINES_SUBJECT_MOVED :: "perf(tools): record the moved baselines"

// bump makes the branch (unless a resume is already on it), updates the
// configured inputs and commits flake.lock. What is new is measured against
// main, since on a resume the branch may hold a lock that Claude committed;
// then nothing may be left to commit, and the run goes on. When the lock is
// main's and the branch has no commit of its own, it goes back to main,
// drops the branch and sets the state to Pin: there is nothing to merge, but
// the private flake may still be behind ravnix. False is a stop.
bump :: proc(r: ^Runner) -> bool {
	dir := r.cfg.ravnix_checkout
	branch := r.state.branch
	if branch == "" {
		y, m, d := date_now(r)
		branch = free_branch(r, dir, fmt.tprintf("%s%04d-%02d-%02d", BUMP_BRANCH_PREFIX, y, m, d))
		if res, ok := step_run(r, "make the bump branch", git(dir, "checkout", "-b", branch)); !ok {
			stop(r, .Bump, fmt.tprintf("cannot make the branch %s in %s", branch, dir), res)
			return false
		}
		r.state.branch = branch
		// The update takes minutes; a Ctrl-C in it must not lose the branch.
		keep_state(r)
	}
	main_res, mok := step_run(r, "read main's lock", git(dir, "show", "main:flake.lock"))
	if !mok {
		stop(r, .Bump, fmt.tprintf("cannot read main's flake.lock in %s", dir), main_res)
		return false
	}
	old_res, ok := step_run(r, "read the lock before", git(dir, "show", "HEAD:flake.lock"))
	if !ok {
		stop(r, .Bump, fmt.tprintf("cannot read flake.lock in %s", dir), old_res)
		return false
	}
	own, own_res, counted := count_commits(r, dir, strings.concatenate({"main..", branch}, context.temp_allocator))
	if !counted {
		stop(r, .Bump, fmt.tprintf("cannot compare %s with main in %s", branch, dir), own_res)
		return false
	}
	update := make([dynamic]string, context.temp_allocator)
	append(&update, "nix", "flake", "update")
	append(&update, ..r.cfg.inputs)
	mark_writing(r, "flake.lock")
	if res, uok := step_run(r, "update the inputs", {argv = update[:], dir = dir}); !uok {
		stop_taking_back(r, .Bump, fmt.tprintf("nix flake update %s fails", strings.join(r.cfg.inputs, " ", context.temp_allocator)), res, dir, "flake.lock")
		return false
	}
	if res, aok := step_run(r, "stage the lock", git(dir, "add", "flake.lock")); !aok {
		stop_taking_back(r, .Bump, "cannot stage flake.lock", res, dir, "flake.lock")
		return false
	}
	new_res, nok := step_run(r, "read the lock after", git(dir, "show", ":flake.lock"))
	if !nok {
		stop_taking_back(r, .Bump, "cannot read the updated flake.lock", new_res, dir, "flake.lock")
		return false
	}
	if string(main_res.stdout) == string(new_res.stdout) && own == 0 {
		done_writing(r)
		progress_end(r, "nothing new")
		say(r, fmt.tprintf("ravnix-update: nothing new in %s; the private flake is pinned next\n", strings.join(r.cfg.inputs, " ", context.temp_allocator)))
		if res, cok := step_run(r, "back to main", git(dir, "checkout", "main")); !cok {
			stop(r, .Bump, "cannot go back to main", res)
			return false
		}
		end_aside(r, branch)
		forget_branch(&r.state)
		r.state.step = .Pin
		// An empty branch left behind is untidy, not wrong.
		if _, dok := step_run(r, "drop the bump branch", git(dir, "branch", "-d", branch)); !dok {
			say(r, fmt.tprintf("ravnix-update: the empty branch %s stays in %s; delete it by hand\n", branch, dir))
		}
		return true
	}
	if string(old_res.stdout) == string(new_res.stdout) {
		done_writing(r)
		r.state.bumped_at = time.to_unix_seconds(hnow(r.hooks))
		progress_end(r, "no newer lock")
		say(r, fmt.tprintf("ravnix-update: no newer lock to commit; going on with the commits of %s\n", branch))
		return true
	}
	changes, derr := lock_diff(old_res.stdout, new_res.stdout)
	if derr != "" {
		stop_taking_back(r, .Bump, fmt.tprintf("cannot compare the locks: %s", derr), new_res, dir, "flake.lock")
		return false
	}
	inputs, _ := read_lock(new_res.stdout)
	nixpkgs, has_nixpkgs := find_input(inputs, "nixpkgs")
	if !has_nixpkgs {
		nixpkgs = {rev = "unknown"}
	}
	names := make([]string, len(changes), context.temp_allocator)
	body := strings.builder_make(context.temp_allocator)
	for c, i in changes {
		names[i] = c.name
		fmt.sbprintln(&body, format_change(c))
	}
	// Only a move of nixpkgs says which nixpkgs the baselines come from.
	subject := fmt.tprintf("build(flake): bump %s", and_list(names))
	if slice.contains(names, "nixpkgs") {
		subject = fmt.tprintf("%s to nixpkgs %s of %s", subject, short_rev(nixpkgs.rev), day_of(nixpkgs.date))
	}
	if !unlock_to_sign(r, .Bump, dir, "flake.lock") {
		return false
	}
	if res, cok := step_run(r, "commit the lock", git(dir, "commit", "-m", subject, "-m", strings.trim_right(strings.to_string(body), "\n"), "--", "flake.lock")); !cok {
		stop_taking_back(r, .Bump, "cannot commit flake.lock", res, dir, "flake.lock")
		return false
	}
	done_writing(r)
	r.state.bumped_at = time.to_unix_seconds(hnow(r.hooks))
	progress_end(r, moved_text(changes))
	return true
}

// free_branch is name, or name with the first number from 2 on that no local
// branch has: one of the same day may still wait, or have been left behind.
free_branch :: proc(r: ^Runner, dir, name: string) -> string {
	res, _ := step_run(r, "look for branches of that name", git(dir, "for-each-ref", "--format=%(refname)", strings.concatenate({"refs/heads/", name, "*"}, context.temp_allocator)))
	taken := strings.fields(string(res.stdout), context.temp_allocator)
	free := name
	for n := 2; slice.contains(taken, strings.concatenate({"refs/heads/", free}, context.temp_allocator)); n += 1 {
		free = fmt.tprintf("%s-%d", name, n)
	}
	return strings.clone(free)
}

// moved_text is the moved inputs for the line of the step: each as name,
// old day and new day.
moved_text :: proc(changes: []Input_Change) -> string {
	parts := make([]string, len(changes), context.temp_allocator)
	for c, i in changes {
		old, new := "none", "none"
		if c.old_rev != "" {
			old = day_of(c.old_date)
		}
		if c.new_rev != "" {
			new = day_of(c.new_date)
		}
		parts[i] = fmt.tprintf("%s %s -> %s", c.name, old, new)
	}
	return strings.join(parts, ", ", context.temp_allocator)
}

// count_commits counts the commits of range (a..b) in dir.
count_commits :: proc(r: ^Runner, dir, range: string) -> (n: int, res: Run_Result, ok: bool) {
	res, ok = step_run(r, "count the commits", git(dir, "rev-list", "--count", range))
	if ok {
		n, ok = strconv.parse_int(strings.trim_space(string(res.stdout)), 10)
	}
	return
}

date_now :: proc(r: ^Runner) -> (y, m, d: int) {
	yy, mm, dd := time.date(hnow(r.hooks))
	return yy, int(mm), dd
}

// and_list joins words as a sentence does: "a", "a and b", "a, b and c".
and_list :: proc(words: []string) -> string {
	switch len(words) {
	case 0:
		return ""
	case 1:
		return words[0]
	}
	return fmt.tprintf("%s and %s", strings.join(words[:len(words) - 1], ", ", context.temp_allocator), words[len(words) - 1])
}

// bench_dir is the tool directory a bench check belongs to: NAME-bench is
// tools/NAME, the template's (template-bench) tools/_template.
bench_dir :: proc(check: string) -> string {
	name := strings.trim_suffix(check, "-bench")
	return "_template" if name == "template" else name
}

// record_baselines measures every bench of the flake and installs each
// baseline as tools/README.md prescribes; a moved count is committed on the
// branch. A measurement whose derivation did not change comes from the
// store, so a resume pays little for doing this again. False is a stop.
record_baselines :: proc(r: ^Runner) -> bool {
	dir := r.cfg.ravnix_checkout
	res, ok := step_run(r, "list the checks", {argv = {"nix", "eval", ".#checks.x86_64-linux", "--apply", "builtins.attrNames", "--json"}, dir = dir})
	if !ok {
		stop(r, .Baselines, "cannot list the flake's checks", res)
		return false
	}
	names: []string
	if err := json.unmarshal(res.stdout, &names, allocator = context.temp_allocator); err != nil {
		stop(r, .Baselines, fmt.tprintf("the list of checks is not a JSON list: %v", err), res)
		return false
	}
	total := 0
	for name in names {
		if strings.has_suffix(name, "-bench") {
			total += 1
		}
	}
	installed := make([dynamic]string, context.temp_allocator)
	for name in names {
		if !strings.has_suffix(name, "-bench") {
			continue
		}
		progress_text(r, fmt.tprintf("%d of %d measured, now %s", len(installed), total, bench_dir(name)))
		attr := fmt.tprintf(".#checks.x86_64-linux.%s.measure", name)
		mres, mok := step_run(r, fmt.tprintf("measure %s", name), {argv = {"nix", "build", "--no-link", "--print-out-paths", attr}, dir = dir})
		out := strings.trim_space(string(mres.stdout))
		if !mok || out == "" {
			stop_taking_back(r, .Baselines, fmt.tprintf("the measurement of %s fails", name), mres, dir, ..installed[:])
			return false
		}
		target := fmt.tprintf("tools/%s/bench/baseline.json", bench_dir(name))
		// Before the install: one that fails may have written half of it.
		append(&installed, target)
		mark_writing(r, target)
		if ires, iok := step_run(r, "install the baseline", {argv = {"install", "-m", "644", fmt.tprintf("%s/baseline.json", out), target}, dir = dir}); !iok {
			stop_taking_back(r, .Baselines, fmt.tprintf("cannot install %s", target), ires, dir, ..installed[:])
			return false
		}
	}
	sres, sok := step_run(r, "look for moved counts", git(dir, "status", "--porcelain", "--untracked-files=no"))
	if !sok {
		stop_taking_back(r, .Baselines, "git status fails", sres, dir, ..installed[:])
		return false
	}
	moved := make([dynamic]string, context.temp_allocator)
	tools := make([dynamic]string, context.temp_allocator)
	rest := string(sres.stdout)
	for line in strings.split_lines_iterator(&rest) {
		if len(line) <= 3 {
			continue
		}
		path := line[3:]
		for target in installed {
			if path == target {
				append(&moved, path)
				append(&tools, strings.split(path, "/", context.temp_allocator)[1])
			}
		}
	}
	if len(moved) == 0 {
		done_writing(r)
		progress_end(r, fmt.tprintf("%d measured, 0 moved", total))
		return true
	}
	add := make([dynamic]string, context.temp_allocator)
	append(&add, "add", "--")
	append(&add, ..moved[:])
	if ares, aok := step_run(r, "stage the baselines", git(dir, ..add[:])); !aok {
		stop_taking_back(r, .Baselines, "cannot stage the baselines", ares, dir, ..installed[:])
		return false
	}
	subject, cause := BASELINES_SUBJECT, "bumped nixpkgs"
	if !nixpkgs_moved(r) {
		subject, cause = BASELINES_SUBJECT_MOVED, "bump"
	}
	body := fmt.tprintf("The %s moved the callgrind counts of %s; measured with the .measure of each bench check.", cause, and_list(tools[:]))
	commit := make([dynamic]string, context.temp_allocator)
	append(&commit, "commit", "-m", subject, "-m", body, "--")
	append(&commit, ..moved[:])
	if !unlock_to_sign(r, .Baselines, dir, ..installed[:]) {
		return false
	}
	if cres, cok := step_run(r, "commit the baselines", git(dir, ..commit[:])); !cok {
		stop_taking_back(r, .Baselines, "cannot commit the baselines", cres, dir, ..installed[:])
		return false
	}
	done_writing(r)
	progress_end(r, fmt.tprintf("%d measured, %d moved", total, len(moved)))
	return true
}

// nixpkgs_moved is whether the branch moved nixpkgs against main. A lock
// that cannot be read counts as moved: the commit then says what it always
// said.
nixpkgs_moved :: proc(r: ^Runner) -> bool {
	changes, readable := moved_inputs(r)
	if !readable {
		return true
	}
	for c in changes {
		if c.name == "nixpkgs" {
			return true
		}
	}
	return false
}
