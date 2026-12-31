// Preflight: both checkouts are on their branch with no change to a
// tracked file, then each fetches its remote and main is fast-forwarded.
package ravnix_update

import "core:fmt"
import "core:strconv"
import "core:strings"

Checkout :: struct {
	name, path: string,
	// The branch it must be on.
	branch:     string,
	// It may be on main instead: the merge is done, and the last run
	// stopped on either side of going back.
	or_main:    bool,
	// Its main may be ahead of the remote (Claude's fix on resume).
	may_lead:   bool,
}

// preflight checks both checkouts and brings their main up to the remote.
// A refusal is a stop at Preflight; then it is false. Nothing is fetched
// before both checkouts are found clean.
preflight :: proc(r: ^Runner, resuming: bool) -> bool {
	ravnix_branch := "main"
	if resuming && r.state.branch != "" {
		ravnix_branch = r.state.branch
	}
	checkouts := [2]Checkout {
		{name = "ravnix", path = r.cfg.ravnix_checkout, branch = ravnix_branch, or_main = resuming && r.state.merged},
		{name = "private", path = r.cfg.private_checkout, branch = "main", may_lead = resuming},
	}
	for c in checkouts {
		if !check_local(r, c) {
			return false
		}
	}
	for c in checkouts {
		if !bring_up(r, c) {
			return false
		}
	}
	return true
}

git :: proc(dir: string, args: ..string) -> Cmd {
	cmd := program_in(dir, "git", ..args)
	// These reach a remote or sign: an SSH key's PIN or passphrase, an
	// unknown host.
	cmd.may_ask = len(args) > 0 && (args[0] == "fetch" || args[0] == "push" || args[0] == "commit")
	return cmd
}

// program_in is the command program args, run in dir.
program_in :: proc(dir, program: string, args: ..string) -> Cmd {
	argv := make([]string, len(args) + 1, context.temp_allocator)
	argv[0] = program
	copy(argv[1:], args)
	return {argv = argv, dir = dir}
}

// main_remote is the remote main tracks: branch.main.remote, or origin.
main_remote :: proc(r: ^Runner, dir: string) -> string {
	if res, ok := step_run(r, "find main's remote", git(dir, "config", "--get", "branch.main.remote")); ok {
		if name := strings.trim_space(string(res.stdout)); name != "" {
			return name
		}
	}
	return "origin"
}

// check_local refuses a checkout off its branch or with a change to a
// tracked file. Untracked files are fine.
check_local :: proc(r: ^Runner, c: Checkout) -> bool {
	progress_text(r, fmt.tprintf("checking %s", c.name))
	res, ok := step_run(r, "find the branch", git(c.path, "symbolic-ref", "--short", "HEAD"))
	if !ok {
		stop(r, .Preflight, fmt.tprintf("the %s checkout %s is on no branch, it must be on %s", c.name, c.path, c.branch), res)
		return false
	}
	if on := strings.trim_space(string(res.stdout)); on != c.branch && !(c.or_main && on == "main") {
		stop(r, .Preflight, fmt.tprintf("the %s checkout %s is on %s, it must be on %s", c.name, c.path, on, c.branch), res)
		return false
	}
	res, ok = step_run(r, "look for changes", git(c.path, "status", "--porcelain", "--untracked-files=no"))
	if !ok {
		stop(r, .Preflight, fmt.tprintf("git status fails in the %s checkout %s", c.name, c.path), res)
		return false
	}
	if changes := strings.trim_right(string(res.stdout), "\n"); changes != "" {
		files := make([dynamic]string, context.temp_allocator)
		rest := changes
		for line in strings.split_lines_iterator(&rest) {
			if len(line) > 3 {
				append(&files, line[3:])
			}
		}
		what := fmt.tprintf(
			"the %s checkout %s has changes to tracked files: %s; commit or stash them",
			c.name,
			c.path,
			strings.join(files[:], ", ", context.temp_allocator),
		)
		stop(r, .Preflight, what, res)
		return false
	}
	return true
}

// bring_up fetches the checkout's remote, with the key line first, and
// fast-forwards main. On a bump branch main is left alone.
bring_up :: proc(r: ^Runner, c: Checkout) -> bool {
	progress_text(r, fmt.tprintf("fetching %s", c.name))
	remote := main_remote(r, c.path)
	res, ok := step_run(r, "find the remote's URL", git(c.path, "remote", "get-url", remote))
	if !ok {
		stop(r, .Preflight, fmt.tprintf("the %s checkout %s has no remote %s", c.name, c.path, remote), res)
		return false
	}
	key_line(r, fmt.tprintf("fetch of the %s checkout", c.name), strings.trim_space(string(res.stdout)))
	res, ok = step_run(r, "fetch", git(c.path, "fetch", remote))
	if !ok {
		stop(r, .Preflight, fmt.tprintf("git fetch %s fails in the %s checkout %s", remote, c.name, c.path), res)
		return false
	}
	if c.branch != "main" {
		return true
	}
	upstream := fmt.tprintf("%s/main", remote)
	ahead, behind, cres, counted := left_right(r, c.path, "main", upstream)
	if !counted {
		stop(r, .Preflight, fmt.tprintf("cannot compare main with %s in the %s checkout %s", upstream, c.name, c.path), cres)
		return false
	}
	switch {
	case ahead > 0 && behind > 0:
		// Only the private main gets commits of its own that are pushed later.
		way_out := fmt.tprintf("rebase it onto %s", upstream) if c.name == "private" else ""
		stop(r, .Preflight, fmt.tprintf("main and %s went apart in the %s checkout %s (%d and %d commits)", upstream, c.name, c.path, ahead, behind), cres, way_out)
		return false
	case ahead > 0 && !c.may_lead:
		stop(r, .Preflight, fmt.tprintf("main is %d commits ahead of %s in the %s checkout %s; push or drop them", ahead, upstream, c.name, c.path), cres)
		return false
	case behind > 0:
		res, ok = step_run(r, "fast-forward main", git(c.path, "merge", "--ff-only", upstream))
		if !ok {
			stop(r, .Preflight, fmt.tprintf("cannot fast-forward main to %s in the %s checkout %s", upstream, c.name, c.path), res)
			return false
		}
	}
	return true
}

// left_right counts the commits that only a has and those that only b has.
left_right :: proc(r: ^Runner, dir, a, b: string) -> (ahead, behind: int, res: Run_Result, ok: bool) {
	res, ok = step_run(r, fmt.tprintf("compare %s", a), git(dir, "rev-list", "--left-right", "--count", strings.concatenate({a, "...", b}, context.temp_allocator)))
	if !ok {
		return
	}
	fields := strings.fields(string(res.stdout), context.temp_allocator)
	if len(fields) != 2 {
		return 0, 0, res, false
	}
	aok, bok: bool
	ahead, aok = strconv.parse_int(fields[0], 10)
	behind, bok = strconv.parse_int(fields[1], 10)
	return ahead, behind, res, aok && bok
}
