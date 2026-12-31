// A resume whose bump branch is not where the last run left it: somebody
// merged it, closed its pull request, deleted it or checked main out, or
// main moved on meanwhile.
package ravnix_update

import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

BUMP_MAX_AGE :: i64(24 * 60 * 60)

// settle finds out what became of the state's bump branch when the checkout
// is not on it. A merge on GitHub, whatever commit it took, counts as this
// run's own, as long as main holds what a local branch still has. A branch
// that is not merged is checked out again from a clean main. Everything else
// is a stop, and then it is false.
settle :: proc(r: ^Runner) -> bool {
	dir, branch := r.cfg.ravnix_checkout, r.state.branch
	if branch == "" || r.state.merged {
		return true
	}
	head, on_a_branch := step_run(r, "find the branch", git(dir, "symbolic-ref", "HEAD"))
	on := strings.trim_prefix(strings.trim_space(string(head.stdout)), "refs/heads/") if on_a_branch else "no branch"
	if on == branch {
		return true
	}
	progress_text(r, "looking for the bump branch")
	number, fate, res, answered := ask_for_pr(r, dir, branch)
	if !answered {
		return unsettled(r, "GitHub does not say whether the bump branch is merged", res)
	}
	exists := has_branch(r, dir, branch)
	if fate == "MERGED" {
		r.state.pr = number
		if exists {
			key_line(r, "fetch of the merged main", remote_url(r, dir))
			if fres, ok := step_run(r, "fetch the merge", git(dir, "fetch", "origin")); !ok {
				return unsettled(r, "git fetch origin fails", fres)
			}
			if ares, ok := step_run(r, "look for the branch in main", git(dir, "merge-base", "--is-ancestor", strings.concatenate({"refs/heads/", branch}, context.temp_allocator), "origin/main")); !ok {
				return unsettled(r, fmt.tprintf("the pull request is merged, but the branch in %s has commits that origin/main lacks", dir), ares)
			}
		}
		say(r, fmt.tprintf("ravnix-update: pull request %d of %s was merged meanwhile; going on after the merge\n", number, branch))
		r.state.merged = true
		r.state.step = .Merge
		keep_state(r)
		return true
	}
	place := fmt.tprintf("the ravnix checkout %s is on %s, it must be on %s", dir, on, branch)
	if !exists {
		return unsettled(r, fmt.tprintf("%s, which is gone there and not merged", place), res)
	}
	if on != "main" {
		return unsettled(r, place, res)
	}
	if sres, ok := step_run(r, "look for changes", git(dir, "status", "--porcelain", "--untracked-files=no")); !ok || len(sres.stdout) > 0 {
		return unsettled(r, fmt.tprintf("%s, and it has changes to tracked files", place), sres)
	}
	if cres, ok := step_run(r, "back to the bump branch", git(dir, "checkout", branch)); !ok {
		return unsettled(r, fmt.tprintf("cannot check out %s in %s", branch, dir), cres)
	}
	return true
}

// unsettled is the stop of settle: what is wrong, which branch and pull
// request it is about, and the way out. It is always false.
unsettled :: proc(r: ^Runner, what: string, res: Run_Result) -> bool {
	pr := fmt.tprintf("pull request %d", r.state.pr) if r.state.pr > 0 else "no known pull request"
	stop(r, .Preflight, fmt.tprintf("%s (branch %s, %s); ravnix-update --fresh starts over without it", what, r.state.branch, pr), res)
	return false
}

// ask_for_pr asks GitHub for the pull request of branch, by its number when
// the state has one: OPEN, CLOSED or MERGED, and "" when the branch has none.
// answered is false when GitHub gave no answer, which says nothing.
ask_for_pr :: proc(r: ^Runner, dir, branch: string) -> (number: int, fate: string, res: Run_Result, answered: bool) {
	name := fmt.tprintf("%d", r.state.pr) if r.state.pr > 0 else branch
	ok: bool
	res, ok = step_run(r, "find the pull request", gh(dir, "pr", "view", name, "--json", "number,state", "--jq", `"\(.number) \(.state)"`))
	if !ok {
		none := r.state.pr == 0 && strings.contains(output_of(res), "no pull requests found")
		return 0, "", res, none
	}
	words := strings.fields(string(res.stdout), context.temp_allocator)
	if len(words) != 2 {
		return 0, "", res, false
	}
	number, ok = strconv.parse_int(words[0], 10)
	return number, words[1], res, ok && number > 0
}

// has_branch is whether dir has a local branch of that name.
has_branch :: proc(r: ^Runner, dir, branch: string) -> bool {
	_, ok := step_run(r, "look for the branch", git(dir, "show-ref", "--verify", "--quiet", strings.concatenate({"refs/heads/", branch}, context.temp_allocator)))
	return ok
}

// drop_remote_branch deletes branch on GitHub. One that stays is said, as
// kind; one that is gone already is fine.
drop_remote_branch :: proc(r: ^Runner, dir, branch, kind: string) {
	ref := strings.concatenate({"repos/{owner}/{repo}/git/refs/heads/", branch}, context.temp_allocator)
	res, ok := step_run(r, "drop the remote bump branch", gh(dir, "api", "-X", "DELETE", ref))
	if !ok && !strings.contains(output_of(res), "Reference does not exist") {
		say(r, fmt.tprintf("ravnix-update: the %s %s stays on GitHub; delete it by hand\n", kind, branch))
	}
}

// forget_branch takes the bump branch and all that belongs to it out of the
// state.
forget_branch :: proc(st: ^State) {
	st.branch = ""
	st.pr = 0
	st.pushed_sha = ""
	st.pushed_at = 0
	st.bumped_at = 0
	st.merged = false
}

// catch_up brings origin/main, which preflight has fetched, into the open
// bump branch that is checked out, and the local main up to it, because Bump
// and Baselines compare with the local one. moved is whether main was ahead of
// either; then the state is at Bump, saved before anything is merged, so a
// Ctrl-C in between does not skip the new bump. ok is false at a stop.
catch_up :: proc(r: ^Runner) -> (moved, ok: bool) {
	dir, branch := r.cfg.ravnix_checkout, r.state.branch
	if branch == "" || r.state.merged {
		return false, true
	}
	_, lacks, res, counted := left_right(r, dir, branch, "origin/main")
	if !counted {
		stop(r, .Preflight, fmt.tprintf("cannot compare %s with origin/main in %s", branch, dir), res)
		return false, false
	}
	own, behind, mres, mcounted := left_right(r, dir, "main", "origin/main")
	if !mcounted {
		stop(r, .Preflight, fmt.tprintf("cannot compare main with origin/main in %s", dir), mres)
		return false, false
	}
	// A local main with commits of its own is not an ancestor: it stays.
	stale := behind > 0 && own == 0
	if lacks == 0 && !stale {
		return false, true
	}
	r.state.step = .Bump
	keep_state(r)
	if lacks > 0 {
		progress_text(r, "merging main into the bump branch")
		if !merge_main(r, dir, branch) {
			return true, false
		}
	}
	if stale {
		if bres, bok := step_run(r, "bring main up", git(dir, "branch", "-f", "main", "origin/main")); !bok {
			stop(r, .Preflight, fmt.tprintf("cannot bring main up to origin/main in %s", dir), bres)
			return true, false
		}
	}
	say(r, fmt.tprintf("ravnix-update: main moved since the bump; %s has it now, and the inputs are updated again\n", branch))
	return true, true
}

// merge_main merges origin/main into the checked-out bump branch. A conflict
// in nothing but files that the tool records takes them as main has them,
// because Bump and Baselines come next and write them again. After any other
// failure the merge is taken back, and it is a stop.
merge_main :: proc(r: ^Runner, dir, branch: string) -> bool {
	merge := git(dir, "merge", "--no-edit", "origin/main")
	// A merge commit is signed.
	merge.may_ask = true
	res, ok := step_run(r, "merge main into the bump branch", merge)
	if ok {
		return true
	}
	what := fmt.tprintf("cannot merge origin/main into %s in %s", branch, dir)
	cres, _ := step_run(r, "list the conflicts", git(dir, "diff", "--name-only", "--diff-filter=U"))
	files := strings.fields(string(cres.stdout), context.temp_allocator)
	if len(files) > 0 && slice.all_of_proc(files, is_recorded) {
		if res, ok = take_mains(r, dir, files); ok {
			// strip: git notes the conflict in the message as a comment.
			if res, ok = step_run(r, "commit the merge", git(dir, "commit", "--no-edit", "--cleanup=strip")); ok {
				return true
			}
		}
	} else if len(files) > 0 {
		what = fmt.tprintf("%s: conflicts in %s", what, and_list(files))
	}
	// None is under way when git refused before it began.
	if _, begun := step_run(r, "look for the merge", git(dir, "rev-parse", "--verify", "--quiet", "MERGE_HEAD")); begun {
		if _, undone := step_run(r, "take back the merge", git(dir, "merge", "--abort")); undone {
			what = fmt.tprintf("%s; the merge was taken back", what)
		} else {
			what = fmt.tprintf("%s; cannot take back the merge, run git merge --abort there", what)
		}
	}
	stop(r, .Preflight, what, res)
	return false
}

// is_recorded is whether the tool itself writes file: the lock (Bump), or the
// baseline of a tool's bench (Baselines).
is_recorded :: proc(file: string) -> bool {
	parts := strings.split(file, "/", context.temp_allocator)
	return file == "flake.lock" || (len(parts) == 4 && parts[0] == "tools" && parts[2] == "bench" && parts[3] == "baseline.json")
}

// take_mains settles the conflicts in files as origin/main has them: a file
// that main no longer has goes. res is the answer of the last command.
take_mains :: proc(r: ^Runner, dir: string, files: []string) -> (res: Run_Result, ok: bool) {
	list := make([dynamic]string, context.temp_allocator)
	append(&list, "ls-tree", "-r", "--name-only", "origin/main", "--")
	append(&list, ..files)
	if res, ok = step_run(r, "look for the files in main", git(dir, ..list[:])); !ok {
		return
	}
	kept := strings.fields(string(res.stdout), context.temp_allocator)
	take := make([dynamic]string, context.temp_allocator)
	append(&take, "checkout", "origin/main", "--")
	drop := make([dynamic]string, context.temp_allocator)
	append(&drop, "rm", "--quiet", "--")
	for file in files {
		append(&take if slice.contains(kept, file) else &drop, file)
	}
	if len(take) > 3 {
		if res, ok = step_run(r, "take main's files", git(dir, ..take[:])); !ok {
			return
		}
	}
	if len(drop) > 3 {
		if res, ok = step_run(r, "drop what main dropped", git(dir, ..drop[:])); !ok {
			return
		}
	}
	return res, true
}

// resume_step sets where a resume goes on, once preflight went through and
// main has moved or not. An open branch goes back to Bump when main moved, or
// when its inputs were updated more than a day before this run began (a later
// pass of the same run is no reason), and else to Baselines when it stood
// after them, since a fix may move them. A resume at Ask goes back to Pin
// when the private main leads: a fix made after a failed switch. False is a
// stop.
resume_step :: proc(r: ^Runner, moved: bool) -> bool {
	st := &r.state
	switch {
	case st.branch != "" && !st.merged:
		old := time.to_unix_seconds(r.began) - st.bumped_at > BUMP_MAX_AGE
		if old && !moved && st.step != .Bump {
			say(r, "ravnix-update: the bump is older than a day; the inputs are updated again\n")
		}
		if moved || old {
			st.step = .Bump
		} else if st.step == .Build || st.step == .Merge {
			st.step = .Baselines
		}
	case st.step == .Ask:
		private := r.cfg.private_checkout
		ahead, _, res, counted := left_right(r, private, "main", "origin/main")
		if !counted {
			stop(r, .Preflight, fmt.tprintf("cannot compare main with origin/main in %s", private), res)
			return false
		}
		if ahead > 0 {
			st.step = .Pin
		}
	}
	return true
}
