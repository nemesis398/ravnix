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
NO_ANSWER :: "GitHub does not say whether the bump branch is merged"

// settle finds out what became of the state's bump branch when the checkout is
// not on it; when it is, catch_up asks after the fetch. A merge on GitHub,
// whatever commit it took, counts as this run's own, as long as main holds what
// a local branch still has. A branch that was never pushed is not asked about:
// a pull request of its name is an older one's. A branch that is not merged is
// checked out again from a clean main. Everything else is a stop, and then it
// is false.
settle :: proc(r: ^Runner) -> bool {
	dir, branch := r.cfg.ravnix_checkout, r.state.branch
	if branch == "" || r.state.merged {
		return true
	}
	head, on_a_branch := head_ref(r, dir)
	on := strings.trim_prefix(head, "refs/heads/") if on_a_branch else "no branch"
	if on == branch {
		return true
	}
	progress_text(r, "looking for the bump branch")
	number: int
	fate: string
	res: Run_Result
	if r.state.pushed_sha != "" {
		answered: bool
		if number, fate, res, answered = ask_for_pr(r, dir, branch); !answered {
			return unsettled(r, NO_ANSWER, res)
		}
	}
	exists := has_branch(r, dir, branch)
	if fate == "MERGED" {
		if exists {
			// The stops here name it.
			r.state.pr = number
			key_line(r, "fetch of the merged main", remote_url(r, dir))
			if fres, ok := step_run(r, "fetch the merge", git(dir, "fetch", "origin")); !ok {
				return unsettled(r, "git fetch origin fails", fres)
			}
			if ares, ok := step_run(r, "look for the branch in main", git(dir, "merge-base", "--is-ancestor", branch_ref(branch), "origin/main")); !ok {
				return unsettled(r, fmt.tprintf("the pull request is merged, but the branch in %s has commits that origin/main lacks", dir), ares)
			}
		}
		merged_meanwhile(r, number)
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

// merged_meanwhile takes the merge of pull request number for this run's own:
// what is left is to bring main up.
merged_meanwhile :: proc(r: ^Runner, number: int) {
	say(r, fmt.tprintf("ravnix-update: pull request %d of %s was merged meanwhile; going on after the merge\n", number, r.state.branch))
	r.state.pr = number
	r.state.merged = true
	r.state.step = .Merge
	keep_state(r)
}

// unsettled is the stop of a branch whose fate is not clear: what is wrong,
// which branch and pull request it is about, and the way out. It is always
// false.
unsettled :: proc(r: ^Runner, what: string, res: Run_Result) -> bool {
	pr := fmt.tprintf("pull request %d", r.state.pr) if r.state.pr > 0 else "no known pull request"
	stop(r, .Preflight, fmt.tprintf("%s (branch %s, %s); ravnix-update --fresh starts over without it", what, r.state.branch, pr), res)
	return false
}

// view_pr asks gh for the pull request that name, a branch or a number, leads
// to; ran is false when gh failed. number is 0, and state and head are "", when
// the answer does not name one.
view_pr :: proc(r: ^Runner, dir, name: string) -> (number: int, state, head: string, res: Run_Result, ran: bool) {
	res, ran = step_run(r, "find the pull request", gh(dir, "pr", "view", name, "--json", "number,state,headRefOid", "--jq", `"\(.number) \(.state) \(.headRefOid)"`))
	// One line: number, state and head commit.
	words := strings.fields(string(res.stdout), context.temp_allocator)
	if !ran || len(words) != 3 {
		return
	}
	if n, ok := strconv.parse_int(words[0], 10); ok && n > 0 {
		number, state, head = n, words[1], words[2]
	}
	return
}

// ask_for_pr asks GitHub for the pull request of branch, by its number when
// the state has one: OPEN, CLOSED or MERGED, and "" when the branch has none.
// Without a number the name may lead to an older pull request, of a branch that
// is merged and gone: MERGED counts only when its head is the pushed commit, and
// is "" otherwise. answered is false when GitHub gave no answer, which says
// nothing.
ask_for_pr :: proc(r: ^Runner, dir, branch: string) -> (number: int, fate: string, res: Run_Result, answered: bool) {
	name := fmt.tprintf("%d", r.state.pr) if r.state.pr > 0 else branch
	head: string
	ran: bool
	number, fate, head, res, ran = view_pr(r, dir, name)
	if !ran {
		none := r.state.pr == 0 && strings.contains(output_of(res), "no pull requests found")
		return 0, "", res, none
	}
	if fate == "MERGED" && r.state.pr == 0 && head != r.state.pushed_sha {
		return 0, "", res, true
	}
	return number, fate, res, number > 0
}

// branch_ref is the full ref of the local branch.
branch_ref :: proc(branch: string) -> string {
	return strings.concatenate({"refs/heads/", branch}, context.temp_allocator)
}

// head_ref is the ref that dir has checked out; ok is false on none.
head_ref :: proc(r: ^Runner, dir: string) -> (ref: string, ok: bool) {
	res: Run_Result
	res, ok = step_run(r, "find the branch", git(dir, "symbolic-ref", "HEAD"))
	return strings.trim_space(string(res.stdout)), ok
}

// branch_tip is the commit of the local branch, "" when it cannot be read.
branch_tip :: proc(r: ^Runner, dir, branch: string) -> (tip: string, res: Run_Result) {
	ok: bool
	res, ok = step_run(r, "find the branch's tip", git(dir, "rev-parse", branch_ref(branch)))
	if ok {
		tip = strings.trim_space(string(res.stdout))
	}
	return
}

// has_branch is whether dir has a local branch of that name.
has_branch :: proc(r: ^Runner, dir, branch: string) -> bool {
	_, ok := step_run(r, "look for the branch", git(dir, "show-ref", "--verify", "--quiet", branch_ref(branch)))
	return ok
}

// gone_on_github is whether GitHub says that it has no branch of that name. No
// answer is not a yes. GitHub lists every branch whose name begins like this.
gone_on_github :: proc(r: ^Runner, dir, branch: string) -> bool {
	refs := strings.concatenate({"repos/{owner}/{repo}/git/matching-refs/heads/", branch}, context.temp_allocator)
	res, ok := step_run(r, "look for the branch on GitHub", gh(dir, "api", refs, "--jq", ".[].ref"))
	found := strings.fields(string(res.stdout), context.temp_allocator)
	return ok && !slice.contains(found, branch_ref(branch))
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
	st.merging = false
}

// undo_merge takes back the merge that is under way in dir. begun is false when
// there is none.
undo_merge :: proc(r: ^Runner, dir: string) -> (begun, undone: bool, res: Run_Result) {
	if _, begun = step_run(r, "look for the merge", git(dir, "rev-parse", "--verify", "--quiet", "MERGE_HEAD")); begun {
		res, undone = step_run(r, "take back the merge", git(dir, "merge", "--abort"))
	}
	return
}

// undo_cut_merge takes back the merge of main that a Ctrl-C, at its signature,
// left under way in the bump branch. Without the mark in the state, or on
// another branch, a merge is somebody else's and stays. The mark goes in any
// case: a later merge is not the tool's. False is a stop.
undo_cut_merge :: proc(r: ^Runner) -> bool {
	if !r.state.merging {
		return true
	}
	dir := r.cfg.ravnix_checkout
	head, _ := head_ref(r, dir)
	begun, undone: bool
	res: Run_Result
	if head == branch_ref(r.state.branch) {
		begun, undone, res = undo_merge(r, dir)
	}
	r.state.merging = false
	keep_state(r)
	if begun && !undone {
		stop(r, .Preflight, fmt.tprintf("the last run was cut off while it merged main into %s; cannot take back the merge, run git merge --abort in %s", r.state.branch, dir), res)
		return false
	}
	if begun {
		say(r, fmt.tprintf("ravnix-update: the last run was cut off while it merged main into %s; the merge was taken back\n", r.state.branch))
	}
	return true
}

// take_back_written takes back what a Ctrl-C left changed between the tool's
// write and its commit: the files that the state marks, in the checkout of the
// saved step, and in ravnix only while the bump branch is checked out. Without
// the mark, or on another branch, an edit is somebody else's and stays; the
// mark goes then too. False is a stop, which keeps it.
take_back_written :: proc(r: ^Runner) -> bool {
	if len(r.state.writing) == 0 {
		return true
	}
	dir := r.cfg.ravnix_checkout
	if r.state.step == .Pin {
		dir = r.cfg.private_checkout
	} else {
		head, _ := head_ref(r, dir)
		if head != branch_ref(r.state.branch) {
			done_writing(r)
			return true
		}
	}
	what := and_list(r.state.writing)
	look := make([dynamic]string, context.temp_allocator)
	append(&look, "status", "--porcelain", "--untracked-files=no", "--")
	append(&look, ..r.state.writing)
	res, ok := step_run(r, "look at what was being written", git(dir, ..look[:]))
	if !ok {
		stop(r, .Preflight, fmt.tprintf("the last run was cut off while it wrote %s; cannot look at it in %s", what, dir), res)
		return false
	}
	// Only what is changed: a file may not have been written yet.
	changed := make([dynamic]string, context.temp_allocator)
	rest := string(res.stdout)
	for line in strings.split_lines_iterator(&rest) {
		if len(line) > 3 {
			append(&changed, line[3:])
		}
	}
	if left := take_back(r, dir, ..changed[:]); left != "" {
		stop(r, .Preflight, fmt.tprintf("the last run was cut off while it wrote %s%s", what, left), {})
		return false
	}
	keep_state(r)
	if len(changed) > 0 {
		say(r, fmt.tprintf("ravnix-update: the last run was cut off while it wrote %s in %s; taken back\n", and_list(changed[:]), dir))
	}
	return true
}

// catch_up brings origin/main, which preflight has fetched, into the open
// bump branch that is checked out, and the local main up to it, because Bump
// and Baselines compare with the local one. A branch that was pushed and has
// nothing that main lacks may be merged: GitHub is asked, and then the run goes
// on after the merge. moved is whether main was ahead of either; then the state
// is at Bump, saved before anything is merged, so a Ctrl-C in between does not
// skip the new bump; merge_main adds the mark that the merge is the tool's. ok
// is false at a stop.
catch_up :: proc(r: ^Runner) -> (moved, ok: bool) {
	dir, branch := r.cfg.ravnix_checkout, r.state.branch
	if branch == "" || r.state.merged {
		return false, true
	}
	has, lacks, counted := against_origin(r, dir, branch)
	if !counted {
		return false, false
	}
	if has == 0 && r.state.pushed_sha != "" {
		number, fate, pres, answered := ask_for_pr(r, dir, branch)
		if !answered {
			return false, unsettled(r, NO_ANSWER, pres)
		}
		if fate == "MERGED" {
			merged_meanwhile(r, number)
			return false, true
		}
	}
	own, behind, mcounted := against_origin(r, dir, "main")
	if !mcounted {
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
		r.state.merging = false
		keep_state(r)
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

// against_origin is left_right of branch and origin/main; a count that fails is
// a stop.
against_origin :: proc(r: ^Runner, dir, branch: string) -> (ahead, behind: int, ok: bool) {
	res: Run_Result
	ahead, behind, res, ok = left_right(r, dir, branch, "origin/main")
	if !ok {
		stop(r, .Preflight, fmt.tprintf("cannot compare %s with origin/main in %s", branch, dir), res)
	}
	return
}

// merge_main merges origin/main into the checked-out bump branch. A conflict
// in nothing but files that the tool records takes them as main has them,
// because Bump and Baselines come next and write them again; the lock only when
// Bump does write again what the branch moved in it. After any other failure
// the merge is taken back, and it is a stop.
merge_main :: proc(r: ^Runner, dir, branch: string) -> bool {
	// One look covers both commits, the merge and the one after a conflict.
	// The mark comes after it: at a stop here no merge has begun.
	if !unlock_to_sign(r, .Preflight, dir) {
		return false
	}
	r.state.merging = true
	keep_state(r)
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
	switch {
	case len(files) == 0:
	case !slice.all_of_proc(files, is_recorded):
		what = fmt.tprintf("%s: conflicts in %s", what, and_list(files))
	case:
		if slice.contains(files, "flake.lock") {
			if why, lres := lock_must_stay(r, dir); why != "" {
				what = fmt.tprintf("%s: a conflict in flake.lock, and %s", what, why)
				if !succeeded(lres) {
					res = lres
				}
				break
			}
		}
		if res, ok = take_mains(r, dir, files); ok {
			// strip: git notes the conflict in the message as a comment.
			if res, ok = step_run(r, "commit the merge", git(dir, "commit", "--no-edit", "--cleanup=strip")); ok {
				return true
			}
		}
	}
	// None is under way when git refused before it began.
	if begun, undone, _ := undo_merge(r, dir); undone {
		what = fmt.tprintf("%s; the merge was taken back", what)
	} else if begun {
		what = fmt.tprintf("%s; cannot take back the merge, run git merge --abort there", what)
	}
	// Claude may begin one of its own after the stop.
	r.state.merging = false
	stop(r, .Preflight, what, res)
	return false
}

// lock_must_stay says why the lock of the checked-out bump branch cannot give
// way to main's: since the two went apart the branch moved an input that Bump
// does not update, or the locks cannot be compared, and then res is the command
// that failed. "" is no reason.
lock_must_stay :: proc(r: ^Runner, dir: string) -> (why: string, res: Run_Result) {
	ok: bool
	if res, ok = step_run(r, "find where the branch left main", git(dir, "merge-base", "HEAD", "origin/main")); !ok {
		return "git merge-base fails", res
	}
	base := strings.trim_space(string(res.stdout))
	if res, ok = step_run(r, "read the lock the branch began with", git(dir, "show", strings.concatenate({base, ":flake.lock"}, context.temp_allocator))); !ok {
		return "the lock that the branch began with cannot be read", res
	}
	old := res.stdout
	if res, ok = step_run(r, "read the branch's lock", git(dir, "show", "HEAD:flake.lock")); !ok {
		return "the branch's lock cannot be read", res
	}
	changes, err := lock_diff(old, res.stdout, context.temp_allocator)
	if err != "" {
		return fmt.tprintf("the locks cannot be compared: %s", err), res
	}
	others := make([dynamic]string, context.temp_allocator)
	for c in changes {
		if !slice.contains(r.cfg.inputs, c.name) {
			append(&others, c.name)
		}
	}
	if len(others) == 0 {
		return "", res
	}
	return fmt.tprintf("the branch moved %s, which ravnix-update does not update", and_list(others[:])), res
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

// resume_step sets where a resume goes on, once preflight went through and main
// has moved or not. An open branch goes back to Bump when main moved, or when
// its inputs were updated more than a day before this run began (a later pass
// of the same run is no reason), and else to Baselines when it stood after
// them, since a fix may move them. After a stop at the merge a green gate on the
// tip is used, however old the bump is: while main has not moved, the inputs
// stay, and the hosts are built for the summary before the merge. After a stop at
// Build it is not, since the same tip would fail there again. A resume at Ask goes back to Pin when
// the private main leads: a fix made after a failed switch. False is a stop.
resume_step :: proc(r: ^Runner, moved: bool) -> bool {
	st := &r.state
	switch {
	case st.branch != "" && !st.merged:
		old := time.to_unix_seconds(r.began) - st.bumped_at > BUMP_MAX_AGE
		stood := st.step
		if aside, waits := waiting_on(r, st.branch); waits && st.step == .Bump {
			stood = aside.state.step
		}
		if !moved && stood == .Merge && (old || st.step == .Bump) && gate_is_green(r) {
			say(r, "ravnix-update: the gate is green on what is pushed, so the inputs are not updated again\n")
			st.step = .Build
			break
		}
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
		ahead, _, counted := against_origin(r, private, "main")
		if !counted {
			return false
		}
		if ahead > 0 {
			st.step = .Pin
		}
	}
	return true
}

// gate_is_green is whether the tip of the bump branch is the pushed commit and
// the gate passed on it. No answer is not a yes.
gate_is_green :: proc(r: ^Runner) -> bool {
	dir := r.cfg.ravnix_checkout
	if r.state.pushed_sha == "" {
		return false
	}
	if tip, _ := branch_tip(r, dir, r.state.branch); tip != r.state.pushed_sha {
		return false
	}
	state, _, _ := gate_status(r, dir, r.state.pushed_sha)
	return state == "success"
}
