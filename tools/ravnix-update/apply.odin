// Step 7 and the whole run: the steps in order from the state, the resume
// after a stop, --fresh, and the question before anything is switched.
package ravnix_update

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sys/linux"
import "core:time"

// run is the whole run with the state in $XDG_STATE_HOME/ravnix/update.
run :: proc(cfg: Config, hooks: Hooks, fresh: bool) -> int {
	return run_in(cfg, hooks, fresh, state_dir(context.temp_allocator))
}

// run_in is the run with the state and the lock in dir, which it keeps to the
// end. A state past Preflight found there is a resume (a first run that
// preflight refused is not one). Fresh asks before it throws that state and
// its branch away. The run is one pass, and another one each time a stop sets
// again: that one goes on from the state the stop saved. When it was fresh that
// stopped, its question comes again, because Claude may have committed on the
// branch since; a no resumes that branch, and the end of input ends the run with
// the state kept. Each pass has a log of its own. The status is the exit status,
// that of the last pass. A run without a state, or with one at the pin, asks
// first about a bump that waits (aside.odin); a damaged file of one ends the
// run, and stays.
run_in :: proc(cfg: Config, hooks: Hooks, fresh: bool, dir: string) -> int {
	lock, status := take_run_lock(dir)
	if lock == nil {
		if status == EXIT_LOCKED {
			hwrite(hooks, fmt.tprintf("ravnix-update: another ravnix-update runs (it holds %s/%s)\n", dir, LOCK_FILE))
		} else {
			hwrite(hooks, fmt.tprintf("ravnix-update: cannot open the lock in %s\n", dir))
		}
		return status
	}
	// Unlocked by name: a program started meanwhile may still hold a copy of
	// the file, and closing ours alone would leave the lock with it.
	defer {
		_ = linux.flock(linux.Fd(os.fd(lock)), {.UN})
		_ = os.close(lock)
	}
	st, found, err := load_state(dir)
	if err != "" {
		hwrite(hooks, fmt.tprintf("ravnix-update: %s; move it away to start over\n", err))
		return EXIT_STOP
	}
	_, waits, aerr := load_aside(dir)
	if aerr != "" {
		hwrite(hooks, fmt.tprintf("ravnix-update: %s; it says which new inputs wait. Repair it, or move it away to go on without them; their branch stays\n", aerr))
		return EXIT_STOP
	}
	log := strings.builder_make()
	defer strings.builder_destroy(&log)
	r := Runner {
		cfg   = cfg,
		hooks = hooks,
		state = st,
		dir   = dir,
		log   = &log,
		began = hnow(hooks),
		// The start counts as an answer: whoever started it still looks.
		progress = {last_answer = hnow(hooks)},
	}
	drop := fresh && (found || waits)
	if drop {
		if yes, _ := ask_fresh(&r); !yes {
			say(&r, "ravnix-update: nothing changed; run it without --fresh to resume\n")
			return EXIT_OK
		}
	}
	resuming := found && st.step != .Preflight
	if !resuming && !drop {
		r.state = {}
	}
	// Only the state that the run began with: one that reaches the pin in this
	// run has just been asked about, or set aside.
	at_pin := resuming && st.step == .Pin
	for {
		r.state.log = new_log(&r)
		status = EXIT_STOP
		if !drop || drop_last_run(&r) {
			if drop {
				// Answered and done: a later pass resumes what starts here.
				drop, resuming = false, false
				r.state = {log = r.state.log}
			}
			asked := true
			if (!resuming || at_pin) && !r.skip_bump {
				asked = take_up_aside(&r)
				resuming = r.state.step != .Preflight
			}
			if asked {
				at_pin = false
				status = run_pass(&r, resuming)
			}
		}
		if !r.again {
			return status
		}
		r.again = false
		if drop {
			answered: bool
			if drop, answered = ask_fresh(&r); !answered {
				say(&r, "ravnix-update: no answer, so the state is kept; run it without --fresh to resume\n")
				return status
			}
		}
		// As in a new run: what preflight refused before any step is no resume,
		// so a private main that leads is refused again, not pushed.
		resuming = r.state.step != .Preflight
		strings.builder_reset(&log)
	}
}

// run_pass runs the steps from preflight on, until the run is done or a step
// stops. When resuming, files that were cut off while written and a merge of
// main that was cut off are taken back, the bump branch is settled and takes
// main in, preflight lets the private main lead, and the run goes on where
// resume_step says. The status is the exit status.
run_pass :: proc(r: ^Runner, resuming: bool) -> int {
	if resuming {
		say(r, fmt.tprintf("ravnix-update: resuming at %v%s\n", r.state.step, fmt.tprintf(" on %s", r.state.branch) if r.state.branch != "" else ""))
	}
	progress_begin(r, .Preflight, "checking ravnix")
	if resuming {
		if !take_back_written(r) || !undo_cut_merge(r) {
			return EXIT_STOP
		}
		r.settling = true
		settled := settle(r)
		r.settling = false
		if !settled {
			return EXIT_STOP
		}
	}
	if !preflight(r, resuming) {
		return EXIT_STOP
	}
	end_merged_aside(r)
	if resuming {
		r.settling = true
		moved, ok := catch_up(r)
		r.settling = false
		if !ok || !resume_step(r, moved) {
			return EXIT_STOP
		}
	}
	progress_end(r, "both checkouts clean, main up to date")
	if r.state.step == .Preflight {
		r.state.step = .Pin if r.skip_bump else .Bump
	}
	keep_state(r)
	for {
		cur := r.state.step
		ok := false
		begin_step(r, cur)
		switch cur {
		case .Preflight:
			ok = true
		case .Bump:
			ok = bump(r) && leave_overtaken(r) && leave_unchanged(r)
		case .Baselines:
			ok = record_baselines(r)
		case .Build:
			s: Summary
			s, ok = build_hosts(r)
			if ok {
				text := summary_text(s)
				r.state.summary = strings.clone(text)
				say(r, text)
			}
		case .Merge:
			ok = merge(r)
		case .Pin:
			ok = pin(r)
		case .Ask:
			if ask_and_apply(r, strings.concatenate({r.state.summary, inputs_note(r)}, context.temp_allocator)) != EXIT_OK {
				return EXIT_STOP
			}
			if !clear_state(r.dir) {
				say(r, fmt.tprintf("ravnix-update: done, but cannot remove the state in %s; remove it before the next run\n", r.dir))
			}
			return EXIT_OK
		}
		if !ok {
			return EXIT_STOP
		}
		// A step that moved the state itself (a bump with nothing new goes
		// to Pin) keeps where it went.
		if r.state.step == cur {
			r.state.step = Step(int(cur) + 1)
		}
		keep_state(r)
	}
}

// begin_step starts the line of step with what it does first. The question
// has none.
begin_step :: proc(r: ^Runner, step: Step) {
	switch step {
	case .Preflight, .Ask:
	case .Bump:
		progress_begin(r, step, fmt.tprintf("updating %s", and_list(r.cfg.inputs)))
	case .Baselines:
		progress_begin(r, step, "listing the benches")
	case .Build:
		progress_begin(r, step, "comparing versions")
	case .Merge:
		progress_begin(r, step, merge_begins(r.state))
	case .Pin:
		progress_begin(r, step, "updating the ravnix pin")
	}
}

// new_log makes the log of a pass in the state directory, named by the UTC
// time, and returns its path. A name that is taken, by a pass that began in
// the same second, gets a number.
new_log :: proc(r: ^Runner) -> string {
	now := hnow(r.hooks)
	y, m, d := time.date(now)
	hh, mm, ss := time.clock(now)
	stem := fmt.tprintf("run-%04d%02d%02dT%02d%02d%02dZ", y, int(m), d, hh, mm, ss)
	for n := 1; ; n += 1 {
		name := fmt.tprintf("%s.log", stem) if n == 1 else fmt.tprintf("%s-%d.log", stem, n)
		path, _ := filepath.join({r.dir, name})
		f, err := os.open(path, {.Write, .Create, .Excl}, {.Read_User, .Write_User})
		if err == os.General_Error.Exist {
			delete(path)
			continue
		}
		if err == nil {
			_ = os.close(f)
		}
		// One that cannot be made is no reason to stop (log_line).
		return path
	}
}

// ask_fresh asks whether the last run is thrown away. Not answered is the end
// of input, which is no yes either.
ask_fresh :: proc(r: ^Runner) -> (yes, answered: bool) {
	aside, waits := waiting(r)
	return ask_yes(r, fresh_question(r.state, aside, waits), "answer whether to start over")
}

// fresh_question names all that a yes throws away: the bump that waits too,
// when the last run is not on its branch.
fresh_question :: proc(st: State, aside: Aside, waits: bool) -> string {
	if waits && aside.state.branch != st.branch {
		b := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&b, "Throw away the branch %s, which waits since %s (%s), and ", aside.state.branch, day_of(aside.at), aside.what)
		if st.branch != "" {
			fmt.sbprintf(&b, "the branch %s and ", st.branch)
		}
		if st.branch != "" || st.step != .Preflight {
			fmt.sbprintf(&b, "the state of the last run (at %v), and ", st.step)
		}
		strings.write_string(&b, "start over? [y/N] ")
		return strings.to_string(b)
	}
	if st.branch != "" {
		return fmt.tprintf("Throw away the branch %s and the state of the last run (at %v), and start over? [y/N] ", st.branch, st.step)
	}
	return fmt.tprintf("Throw away the state of the last run (at %v), and start over? [y/N] ", st.step)
}

// ask_yes asks question, with note in its notification; only y or yes is a
// yes. Not answered is the end of input.
ask_yes :: proc(r: ^Runner, question, note: string) -> (yes, answered: bool) {
	answer, got := prompt(r, question, note)
	a := strings.to_lower(strings.trim_space(answer), context.temp_allocator)
	return got && (a == "y" || a == "yes"), got
}

// drop_last_run deletes the last run's bump branch and the one that waits, here
// and on GitHub where they were pushed, with the state and the file of the bump
// that waits. One that is gone already is fine. A failure here is a stop that
// keeps what names the branch. False is a stop.
drop_last_run :: proc(r: ^Runner) -> bool {
	// The pin's lock too, which has no branch in ravnix. And nobody leaves a
	// branch in the middle of a merge.
	if !take_back_written(r) || !undo_cut_merge(r) {
		return false
	}
	st := r.state
	if st.branch != "" && !drop_branch(r, st.branch, st.pushed_sha != "") {
		return false
	}
	if aside, waits := waiting(r); waits {
		if aside.state.branch != st.branch && !drop_branch(r, aside.state.branch, aside.state.pushed_sha != "") {
			return false
		}
		if !clear_aside(r.dir) {
			say(r, fmt.tprintf("ravnix-update: cannot remove %s in %s\n", ASIDE_FILE, r.dir))
			return false
		}
	}
	if !clear_state(r.dir) {
		say(r, fmt.tprintf("ravnix-update: cannot remove the state in %s\n", r.dir))
		return false
	}
	return true
}

// drop_branch deletes a bump branch from main, here and, when it was pushed, on
// GitHub. False is a stop.
drop_branch :: proc(r: ^Runner, branch: string, pushed: bool) -> bool {
	dir := r.cfg.ravnix_checkout
	if res, ok := step_run(r, "back to main", git(dir, "checkout", "main")); !ok {
		stop(r, .Preflight, fmt.tprintf("cannot go back to main in %s to drop %s", dir, branch), res)
		return false
	}
	if has_branch(r, dir, branch) {
		if res, ok := step_run(r, "drop the old bump branch", git(dir, "branch", "-D", branch)); !ok {
			stop(r, .Preflight, fmt.tprintf("cannot delete the branch %s in %s", branch, dir), res)
			return false
		}
	}
	if pushed {
		drop_remote_branch(r, dir, branch, "branch")
	}
	return true
}

// ask_and_apply shows the summary of step 4 again and asks before any host
// is switched. On a yes it runs each apply command on the terminal, in
// order, after its key line; the first that fails is a stop at Ask, so a
// resume asks again. The status is the exit status.
ask_and_apply :: proc(r: ^Runner, summary: string) -> int {
	if summary != "" {
		say(r, summary)
	}
	if note := rescue_note(r.cfg.rescue_stamp, r.cfg.second_disk, hnow(r.hooks)); note != "" {
		say(r, note)
	}
	if yes, _ := ask_yes(r, "Update the systems now? [y/N] ", "the update is ready, answer whether to switch the systems now"); !yes {
		say(r, "ravnix-update: the systems stay as they are\n")
		return EXIT_OK
	}
	if len(r.cfg.apply_commands) == 0 {
		say(r, "ravnix-update: no apply commands are configured (ravnix.update.applyCommands)\n")
		return EXIT_OK
	}
	for command, i in r.cfg.apply_commands {
		argv := strings.fields(command, context.temp_allocator)
		if len(argv) == 0 {
			continue
		}
		// The command asks on the terminal (sudo, a passphrase, a PIN) and
		// may need a touch; the line comes before each of them.
		_, _ = prompt(r, fmt.tprintf("Next: %s. Press Enter to start it. It may ask for a password or a PIN, then touch the key when it blinks: ", command), key_note(command))
		code := logged_interactive(r, {argv = argv}, fmt.tprintf("%s  (apply, on the terminal)", command))
		if code != 0 {
			what := fmt.tprintf("%s fails (exit %d)", command, code)
			if rest := r.cfg.apply_commands[i + 1:]; len(rest) > 0 {
				what = fmt.tprintf("%s; %s did not run", what, and_list(rest))
			}
			return stop(r, .Ask, what, {exit_code = code})
		}
	}
	return EXIT_OK
}
