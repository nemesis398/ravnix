// A bump that is set aside: its new inputs failed, so the run goes on without
// them, with what is merged already. The branch and its pull request stay, and
// a later run takes the bump up again. aside.json in the state directory says
// which bump waits, since when and why.
package ravnix_update

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

CHOICE_ASIDE :: "1  Keep the current package versions today, and update only what is already merged"
CHOICE_CLAUDE :: "2  Start Claude Code to fix this"
CHOICE_STOP :: "3  Stop here"

ASIDE_FILE :: "aside.json"

Aside :: struct {
	// The state at the stop: the branch, its pull request and what was pushed.
	state: State,
	// The text of the stop.
	what:  string,
	// When it stopped, in seconds since 1970.
	at:    i64,
	// The commit of the branch at the stop, "" when the branch was gone.
	tip:   string,
}

// load_aside reads the bump that waits in dir; found is false when there is
// none. The error is "" when it is fine. A file that names no branch says
// nothing that a run could take up, so it is an error too.
load_aside :: proc(dir: string, allocator := context.allocator) -> (aside: Aside, found: bool, err: string) {
	path, _ := filepath.join({dir, ASIDE_FILE}, context.temp_allocator)
	data, rerr := os.read_entire_file(path, context.temp_allocator)
	if rerr != nil {
		if rerr == os.General_Error.Not_Exist {
			return {}, false, ""
		}
		return {}, false, fmt.aprintf("cannot read %s: %s", path, os.error_string(rerr), allocator = allocator)
	}
	if uerr := json.unmarshal(data, &aside, allocator = allocator); uerr != nil {
		return {}, false, fmt.aprintf("%s: bad JSON: %v", path, uerr, allocator = allocator)
	}
	if aside.state.branch == "" {
		return {}, false, fmt.aprintf("%s names no branch", path, allocator = allocator)
	}
	return aside, true, ""
}

// save_aside writes the bump that waits, as save_state does: never half of it.
save_aside :: proc(dir: string, aside: Aside) -> bool {
	data, err := json.marshal(aside, {pretty = true, use_enum_names = true}, context.temp_allocator)
	return err == nil && write_whole(dir, ASIDE_FILE, data)
}

// clear_aside removes the file of the bump that waits; none is fine.
clear_aside :: proc(dir: string) -> bool {
	path, _ := filepath.join({dir, ASIDE_FILE}, context.temp_allocator)
	err := os.remove(path)
	return err == nil || err == os.General_Error.Not_Exist
}

// waiting is the bump that waits, if there is one. A damaged file does not
// come this far: run_in stops at it.
waiting :: proc(r: ^Runner) -> (aside: Aside, waits: bool) {
	aside, waits, _ = load_aside(r.dir)
	return
}

// waiting_on is waiting for the bump of branch.
waiting_on :: proc(r: ^Runner, branch: string) -> (aside: Aside, waits: bool) {
	aside, waits = waiting(r)
	return aside, waits && aside.state.branch == branch
}

// end_aside removes the file once the bump of branch no longer waits: it is
// merged, or it was empty. The bump of another branch stays.
end_aside :: proc(r: ^Runner, branch: string) {
	if _, waits := waiting_on(r, branch); waits && !clear_aside(r.dir) {
		say(r, fmt.tprintf("ravnix-update: %s no longer waits, but %s in %s cannot be removed; remove it before the next run\n", branch, ASIDE_FILE, r.dir))
	}
}

// end_merged_aside ends the waiting of a bump that somebody merged: origin/main,
// which preflight has fetched, contains the commit it stopped at. A branch that
// never got a commit is in main too, but nothing of it was merged. The branch
// itself stays, unless this run is about it and goes on after the merge.
end_merged_aside :: proc(r: ^Runner) {
	dir := r.cfg.ravnix_checkout
	aside, waits := waiting(r)
	if !waits || aside.tip == "" || (aside.state.bumped_at == 0 && aside.state.pushed_sha == "") {
		return
	}
	if _, merged := step_run(r, "look for the waiting bump in main", git(dir, "merge-base", "--is-ancestor", aside.tip, "origin/main")); !merged {
		return
	}
	branch := aside.state.branch
	left := ""
	if branch != r.state.branch && has_branch(r, dir, branch) {
		left = fmt.tprintf("; the branch stays in %s, delete it by hand", dir)
	}
	say(r, fmt.tprintf("ravnix-update: main has the new inputs of %s now, so they no longer wait%s\n", branch, left))
	end_aside(r, branch)
}

// waiting_hint is the hint of a host that does not build at the pin while a
// bump waits, "" when none does: a fix for the new inputs may break without
// them.
waiting_hint :: proc(r: ^Runner) -> string {
	aside, waits := waiting(r)
	if !waits {
		return ""
	}
	return fmt.tprintf("a commit in the private flake may need the new inputs that wait on %s: start ravnix-update again and try them, or revert that commit", aside.state.branch)
}

// can_set_aside is whether a stop at step may set the bump aside: there is a
// branch, nothing is merged, and the stop is about the bump. In preflight only
// a stop of settle or catch_up is (r.settling), and in the merge one about a
// green tip that main left behind is not. The checkout must be clean and
// on the branch or on main, since main is checked out next, and another bump
// that waits must not lose its file.
can_set_aside :: proc(r: ^Runner, step: Step) -> bool {
	dir, branch := r.cfg.ravnix_checkout, r.state.branch
	if branch == "" || r.state.merged {
		return false
	}
	switch step {
	case .Bump, .Baselines, .Build:
	case .Merge:
		if r.overtaken != "" && r.overtaken == r.state.pushed_sha {
			return false
		}
	case .Preflight:
		if !r.settling {
			return false
		}
	case .Pin, .Ask:
		return false
	}
	if aside, waits := waiting(r); waits && aside.state.branch != branch {
		return false
	}
	on, on_a_branch := head_ref(r, dir)
	if !on_a_branch || (on != "refs/heads/main" && on != branch_ref(branch)) {
		return false
	}
	res, ok := step_run(r, "look for changes", git(dir, "status", "--porcelain", "--untracked-files=no"))
	return ok && len(res.stdout) == 0
}

// ask_choice asks what to do at a stop that may set the bump aside, with note
// in its notification: 1, 2 or 3. Enter is 1 and the end of input is 3, since
// nobody chose. Anything else asks again.
ask_choice :: proc(r: ^Runner, note: string) -> int {
	say(r, CHOICE_ASIDE + "\n" + CHOICE_CLAUDE + "\n" + CHOICE_STOP + "\n")
	for {
		answer, got := prompt(r, "Your choice [1]: ", note)
		if !got {
			return 3
		}
		switch strings.trim_space(answer) {
		case "", "1":
			return 1
		case "2":
			return 2
		case "3":
			return 3
		}
	}
}

// set_aside lets the bump wait, for what stopped it, and makes the run go on at
// the pin from a clean main. The branch and its pull request are not touched.
// The state gives up the branch last: a Ctrl-C before that leaves a run that
// resumes the bump as if nobody had chosen. False is a failure, which keeps
// the state too.
set_aside :: proc(r: ^Runner, what: string) -> bool {
	dir, branch := r.cfg.ravnix_checkout, r.state.branch
	tip, _ := branch_tip(r, dir, branch)
	aside := Aside{state = r.state, what = what, at = time.to_unix_seconds(hnow(r.hooks)), tip = tip}
	if !save_aside(r.dir, aside) {
		say(r, fmt.tprintf("ravnix-update: cannot write %s in %s, so nothing is set aside\n", ASIDE_FILE, r.dir))
		return false
	}
	if res, ok := step_run(r, "back to main", git(dir, "checkout", "main")); !ok {
		say(r, fmt.tprintf("ravnix-update: cannot go back to main in %s, so nothing is set aside: %s\n", dir, strings.trim_space(output_of(res))))
		return false
	}
	leave_branch(r)
	keep_state(r)
	say(r, fmt.tprintf("ravnix-update: the new inputs wait on %s; going on with what is merged\n", branch))
	r.again = true
	return true
}

// leave_branch takes the bump out of the state, which then stands at the pin.
// The summary goes too: it is about inputs that are not merged. The pins stay
// known, as they are commits of the private main.
leave_branch :: proc(r: ^Runner) {
	r.state = {step = .Pin, pins = r.state.pins, log = r.state.log}
}

// take_up_aside asks a run without a state, or with one at the pin, whether it
// tries the bump that waits again. On a yes the state is that bump's, at Bump,
// so the run is a resume; what a Ctrl-C at the pin left written is taken back
// first, since only the old state knows it. On a no the run goes to the pin
// without a bump. False is the end of input, which changes nothing, or a stop.
take_up_aside :: proc(r: ^Runner) -> bool {
	aside, waits := waiting(r)
	if !waits {
		return true
	}
	question := fmt.tprintf("New inputs wait since %s (%s). Try them again now? [Y/n] ", day_of(aside.at), aside.what)
	yes, answered := ask_unless_no(r, question, "answer whether to try the new inputs again")
	if !answered {
		say(r, "ravnix-update: no answer, so nothing changed; the new inputs still wait\n")
		return false
	}
	if !yes {
		r.skip_bump = true
		return true
	}
	if !take_back_written(r) {
		return false
	}
	log, own := r.state.log, r.state.pins
	r.state = aside.state
	r.state.step = .Bump
	r.state.pins = own
	r.state.log = log
	keep_state(r)
	return true
}

// leave_overtaken ends a bump that main has overtaken: after Bump both hold the
// same files, so there is nothing to build or merge, whatever commits the branch
// has of its own. That is the main on GitHub: a local one may hold the same
// without a push. It no longer waits either. The branch stays, since only its
// commits are not in main, and its open pull request is named. False is a stop.
leave_overtaken :: proc(r: ^Runner) -> bool {
	dir, branch := r.cfg.ravnix_checkout, r.state.branch
	if branch == "" {
		return true
	}
	branch_tree := strings.concatenate({branch_ref(branch), "^{tree}"}, context.temp_allocator)
	tres, _ := step_run(r, "compare the branch with main", git(dir, "rev-parse", "refs/remotes/origin/main^{tree}", branch_tree))
	trees := strings.fields(string(tres.stdout), context.temp_allocator)
	if len(trees) != 2 || trees[0] != trees[1] {
		return true
	}
	if res, ok := step_run(r, "back to main", git(dir, "checkout", "main")); !ok {
		stop(r, .Bump, fmt.tprintf("cannot go back to main in %s", dir), res)
		return false
	}
	left := ""
	if r.state.pushed_sha != "" {
		known := r.state.pr
		number, state, _, _, ran := view_pr(r, dir, fmt.tprintf("%d", known) if known > 0 else branch)
		if state == "OPEN" {
			left = fmt.tprintf("; its pull request %d is still open, close it by hand", number)
		} else if !ran && known > 0 {
			left = fmt.tprintf("; its pull request %d may still be open, close it by hand then", known)
		}
	}
	say(r, fmt.tprintf("ravnix-update: nothing new: main has all that %s holds. The branch stays in %s%s\n", branch, dir, left))
	end_aside(r, branch)
	leave_branch(r)
	return true
}

// leave_unchanged asks whether the bump is tried again when neither main nor the
// inputs brought anything new to it: what failed would fail again, unless it was
// chance, or the fix is in the private flake. Only a yes goes on with it. Else
// it is set aside again, and the file stays as it is, with its day and its
// reason. False is a stop.
leave_unchanged :: proc(r: ^Runner) -> bool {
	dir, branch := r.cfg.ravnix_checkout, r.state.branch
	if branch == "" {
		return true
	}
	aside, waits := waiting_on(r, branch)
	if !waits || aside.tip == "" {
		return true
	}
	if tip, _ := branch_tip(r, dir, branch); tip != aside.tip {
		return true
	}
	question := fmt.tprintf("Nothing is newer than what failed on %s. Try it again all the same? [y/N] ", day_of(aside.at))
	if yes, _ := ask_yes(r, question, "nothing is newer than what failed, answer whether to try it again"); yes {
		return true
	}
	if res, ok := step_run(r, "back to main", git(dir, "checkout", "main")); !ok {
		stop(r, .Bump, fmt.tprintf("cannot go back to main in %s", dir), res)
		return false
	}
	leave_branch(r)
	say(r, fmt.tprintf("ravnix-update: %s has nothing new since it was set aside, so it waits on; going on with what is merged\n", branch))
	return true
}

// inputs_note says before the last question how old the nixpkgs of ravnix's
// main is, and which bump waits. A lock that cannot be read says nothing.
inputs_note :: proc(r: ^Runner) -> string {
	b := strings.builder_make(context.temp_allocator)
	if res, ok := step_run(r, "read main's lock", git(r.cfg.ravnix_checkout, "show", "main:flake.lock")); ok {
		inputs, _ := read_lock(res.stdout, context.temp_allocator)
		if nixpkgs, found := find_input(inputs, "nixpkgs"); found && nixpkgs.date > 0 {
			fmt.sbprintf(&b, "nixpkgs is %s old.", age_text(time.to_unix_seconds(hnow(r.hooks)) - nixpkgs.date))
		}
	}
	if aside, waits := waiting(r); waits {
		fmt.sbprintf(&b, "%sThe new inputs wait on %s since %s: %s", " " if strings.builder_len(b) > 0 else "", aside.state.branch, day_of(aside.at), aside.what)
	}
	if strings.builder_len(b) > 0 {
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

// age_text is that many seconds as whole days.
age_text :: proc(seconds: i64) -> string {
	days := seconds / (24 * 60 * 60)
	switch {
	case days < 1:
		return "less than a day"
	case days == 1:
		return "1 day"
	}
	return fmt.tprintf("%d days", days)
}
