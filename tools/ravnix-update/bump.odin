// Step 2 and 3: bump the moving inputs on a branch of their own, then record
// every bench's baseline again on the bumped nixpkgs. Each commits on the
// branch, so the tree is clean between the steps.
package ravnix_update

import "core:encoding/json"
import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:time"

BUMP_BRANCH_PREFIX :: "chore/bump-inputs-"
BASELINES_SUBJECT :: "perf(tools): record the baselines on the bumped nixpkgs"

// bump makes the branch (unless a resume is already on it), updates the
// configured inputs and commits flake.lock. When the lock does not move it
// goes back to main, drops the branch and sets the state to Pin: there is
// nothing to merge, but the private flake may still be behind ravnix.
// False is a stop.
bump :: proc(r: ^Runner) -> bool {
	dir := r.cfg.ravnix_checkout
	branch := r.state.branch
	if branch == "" {
		y, m, d := date_now(r)
		branch = fmt.aprintf("%s%04d-%02d-%02d", BUMP_BRANCH_PREFIX, y, m, d)
		if res, ok := step_run(r, "make the bump branch", git(dir, "checkout", "-b", branch)); !ok {
			stop(r, .Bump, fmt.tprintf("cannot make the branch %s in %s", branch, dir), res)
			return false
		}
		r.state.branch = branch
	}
	old_res, ok := step_run(r, "read the lock before", git(dir, "show", "HEAD:flake.lock"))
	if !ok {
		stop(r, .Bump, fmt.tprintf("cannot read flake.lock in %s", dir), old_res)
		return false
	}
	update := make([dynamic]string, context.temp_allocator)
	append(&update, "nix", "flake", "update")
	append(&update, ..r.cfg.inputs)
	if res, uok := step_run(r, "update the inputs", {argv = update[:], dir = dir}); !uok {
		stop(r, .Bump, fmt.tprintf("nix flake update %s fails", strings.join(r.cfg.inputs, " ", context.temp_allocator)), res)
		return false
	}
	if res, aok := step_run(r, "stage the lock", git(dir, "add", "flake.lock")); !aok {
		stop(r, .Bump, "cannot stage flake.lock", res)
		return false
	}
	new_res, nok := step_run(r, "read the lock after", git(dir, "show", ":flake.lock"))
	if !nok {
		stop(r, .Bump, "cannot read the updated flake.lock", new_res)
		return false
	}
	if string(old_res.stdout) == string(new_res.stdout) {
		hwrite(r.hooks, fmt.tprintf("ravnix-update: nothing new in %s; the private flake is pinned next\n", strings.join(r.cfg.inputs, " ", context.temp_allocator)))
		if res, cok := step_run(r, "back to main", git(dir, "checkout", "main")); !cok {
			stop(r, .Bump, "cannot go back to main", res)
			return false
		}
		if res, dok := step_run(r, "drop the bump branch", git(dir, "branch", "-d", branch)); !dok {
			stop(r, .Bump, fmt.tprintf("cannot delete the branch %s", branch), res)
			return false
		}
		r.state.branch = ""
		r.state.step = .Pin
		return true
	}
	changes, derr := lock_diff(old_res.stdout, new_res.stdout)
	if derr != "" {
		stop(r, .Bump, fmt.tprintf("cannot compare the locks: %s", derr), new_res)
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
	subject := fmt.tprintf("build(flake): bump %s to nixpkgs %s of %s", and_list(names), short_rev(nixpkgs.rev), day_of(nixpkgs.date))
	if res, cok := step_run(r, "commit the lock", git(dir, "commit", "-m", subject, "-m", strings.trim_right(strings.to_string(body), "\n"))); !cok {
		stop(r, .Bump, "cannot commit flake.lock", res)
		return false
	}
	return true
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
	installed := make([dynamic]string, context.temp_allocator)
	for name in names {
		if !strings.has_suffix(name, "-bench") {
			continue
		}
		attr := fmt.tprintf(".#checks.x86_64-linux.%s.measure", name)
		mres, mok := step_run(r, fmt.tprintf("measure %s", name), {argv = {"nix", "build", "--no-link", "--print-out-paths", attr}, dir = dir})
		out := strings.trim_space(string(mres.stdout))
		if !mok || out == "" {
			stop(r, .Baselines, fmt.tprintf("the measurement of %s fails", name), mres)
			return false
		}
		target := fmt.tprintf("tools/%s/bench/baseline.json", bench_dir(name))
		if ires, iok := step_run(r, "install the baseline", {argv = {"install", "-m", "644", fmt.tprintf("%s/baseline.json", out), target}, dir = dir}); !iok {
			stop(r, .Baselines, fmt.tprintf("cannot install %s", target), ires)
			return false
		}
		append(&installed, target)
	}
	sres, sok := step_run(r, "look for moved counts", git(dir, "status", "--porcelain", "--untracked-files=no"))
	if !sok {
		stop(r, .Baselines, "git status fails", sres)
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
		return true
	}
	add := make([dynamic]string, context.temp_allocator)
	append(&add, "add", "--")
	append(&add, ..moved[:])
	if ares, aok := step_run(r, "stage the baselines", git(dir, ..add[:])); !aok {
		stop(r, .Baselines, "cannot stage the baselines", ares)
		return false
	}
	body := fmt.tprintf("The bumped nixpkgs moved the callgrind counts of %s; measured with the .measure of each bench check.", and_list(tools[:]))
	if cres, cok := step_run(r, "commit the baselines", git(dir, "commit", "-m", BASELINES_SUBJECT, "-m", body)); !cok {
		stop(r, .Baselines, "cannot commit the baselines", cres)
		return false
	}
	return true
}
