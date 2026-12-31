// How a step runs a program and what a stop does: the command and its whole
// output go to the log, a failure ends the run with the step named, its
// last lines and the log's path, and offers to hand the problem to Claude
// Code, after which the run can go on.
package ravnix_update

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

ERROR_TAIL :: 30

Runner :: struct {
	cfg:   Config,
	hooks: Hooks,
	state: State,
	// The live line and the last answer (progress.odin).
	progress: Progress,
	// The state directory, and the log of this pass (also in state.log's file).
	dir:   string,
	log:   ^strings.Builder,
	// The pass has ended, and the run goes on with another one (run_in).
	again: bool,
	// When the run began, its first pass: the age of a bump counts from here.
	began: time.Time,
	// settle or catch_up runs: a stop in preflight is about the bump then, and
	// may set it aside.
	settling:  bool,
	// The user wants the bump that waits to wait on: this run makes none.
	skip_bump: bool,
	// The gated tip that main has left behind, for which this run went on with
	// another pass (go_again).
	overtaken: string,
}

// log_line adds text to the run's log, in memory and in its file.
log_line :: proc(r: ^Runner, text: string) {
	if r.log != nil {
		strings.write_string(r.log, text)
	}
	if r.state.log == "" {
		return
	}
	f, err := os.open(r.state.log, {.Write, .Create, .Append}, {.Read_User, .Write_User})
	if err != nil {
		return
	}
	_, _ = os.write_string(f, text)
	_ = os.close(f)
}

// log_start adds an entry to the log, stamped with the UTC time, and returns
// that time for log_end. mark says what it is: $ a command, ? a question.
log_start :: proc(r: ^Runner, mark, what: string) -> time.Time {
	now := hnow(r.hooks)
	hh, mm, ss := time.clock(now)
	log_line(r, fmt.tprintf("[%02d:%02d:%02dZ] %s %s\n", hh, mm, ss, mark, what))
	return now
}

// log_end adds how the entry begun at start ended, and how long it took.
log_end :: proc(r: ^Runner, start: time.Time, how: string) {
	seconds := max(int(time.duration_seconds(time.diff(start, hnow(r.hooks)))), 0)
	log_line(r, fmt.tprintf("-> %s (%d s)\n", how, seconds))
}

// output_of is what a program printed: its standard output, then its
// standard error, and why it did not run or finish.
output_of :: proc(res: Run_Result) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, string(res.stdout))
	if len(res.stdout) > 0 && res.stdout[len(res.stdout) - 1] != '\n' {
		strings.write_byte(&b, '\n')
	}
	strings.write_string(&b, string(res.stderr))
	if len(res.stderr) > 0 && res.stderr[len(res.stderr) - 1] != '\n' {
		strings.write_byte(&b, '\n')
	}
	switch {
	case res.start_error != "":
		fmt.sbprintfln(&b, "cannot start: %s", res.start_error)
	case res.timed_out:
		strings.write_string(&b, "timed out\n")
	case res.too_much:
		strings.write_string(&b, "printed too much\n")
	}
	return strings.to_string(b)
}

// tail_lines is the last n lines of text.
tail_lines :: proc(all: string, n: int) -> string {
	text := strings.trim_right(all, "\n")
	idx := len(text)
	for _ in 0 ..< n {
		i := strings.last_index_byte(text[:idx], '\n')
		if i < 0 {
			return text
		}
		idx = i
	}
	return text[idx + 1:]
}

// succeeded is false for a non-zero exit, no start, a timeout and too much
// output.
succeeded :: proc(res: Run_Result) -> bool {
	return res.exit_code == 0 && res.start_error == "" && !res.timed_out && !res.too_much
}

// step_run runs cmd for the step, logging it and everything it printed, and
// moves the live line while it runs. ok is false when it failed.
step_run :: proc(r: ^Runner, what: string, cmd: Cmd) -> (res: Run_Result, ok: bool) {
	start := log_start(r, "$", fmt.tprintf("%s  (%s, in %s)", strings.join(cmd.argv, " ", context.temp_allocator), what, cmd.dir if cmd.dir != "" else "."))
	ticking := cmd
	if cmd.may_ask {
		// The line stands still: a tick would erase the question. It ends
		// first, so the question has a row of its own. The next text or tick
		// draws it again; here it would only repeat the row above.
		break_line(r)
	} else {
		ticking.tick = proc(data: rawptr) {progress_tick((^Runner)(data))}
		ticking.tick_data = r
	}
	res = hrun(r.hooks, ticking)
	log_line(r, output_of(res))
	log_end(r, start, fmt.tprintf("exit %d", res.exit_code))
	ok = succeeded(res)
	if cmd.may_ask && !ok && hcolumns(r.hooks) > 0 {
		// A question nobody answered may stand there without a newline.
		hwrite(r.hooks, "\r\x1b[K")
	}
	return
}

// mark_writing saves that the tool is about to write files, beside those it
// has written for the same commit already: what a Ctrl-C leaves changed is
// then taken back at the resume. They are cloned, since the state outlives the
// temp allocator.
mark_writing :: proc(r: ^Runner, files: ..string) {
	all := make([dynamic]string)
	append(&all, ..r.state.writing)
	for file in files {
		append(&all, strings.clone(file))
	}
	r.state.writing = all[:]
	keep_state(r)
}

// done_writing saves that what the tool wrote is committed or unchanged.
done_writing :: proc(r: ^Runner) {
	r.state.writing = nil
	keep_state(r)
}

// take_back restores files in dir to their last commit, in the index and
// the worktree, so what the tool wrote there does not block the resume. It
// is for files the tool itself wrote in this run, never for one found
// changed, which may be somebody's work. One at a time: a file that has no
// commit yet must not keep the others. It returns what to add to the stop's
// text, "" when all went well. The state then names what is left as being
// written; the stop that follows saves it.
take_back :: proc(r: ^Runner, dir: string, files: ..string) -> string {
	left := make([dynamic]string, context.temp_allocator)
	for file in files {
		if _, ok := step_run(r, "take back what was written", git(dir, "restore", "--staged", "--worktree", "--source=HEAD", "--", file)); !ok {
			append(&left, file)
		}
	}
	if len(left) == 0 {
		r.state.writing = nil
		return ""
	}
	still := make([]string, len(left))
	for file, i in left {
		still[i] = strings.clone(file)
	}
	r.state.writing = still
	return fmt.tprintf("; cannot take back %s in %s, restore it before the next run", and_list(left[:]), dir)
}

// stop_taking_back is stop for a step that has written files in dir and not
// committed them: they are taken back first, before Claude is offered.
stop_taking_back :: proc(r: ^Runner, step: Step, what: string, res: Run_Result, dir: string, files: ..string) -> int {
	return stop(r, step, strings.concatenate({what, take_back(r, dir, ..files)}, context.temp_allocator), res)
}

// claude_prompt is the hand-off: what failed, where both checkouts are, and
// where a fix goes. Until the merge a fix in ravnix belongs on the bump
// branch; without one, or once it is merged, only the private flake can
// still take a fix, since ravnix's main is reached through the gate alone.
claude_prompt :: proc(r: ^Runner, step: Step, what: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	open := r.state.branch != "" && !r.state.merged
	fmt.sbprintf(&b, "ravnix-update stopped at step %v (%s)%s. ", step, what, fmt.tprintf(" on branch %s", r.state.branch) if open else "")
	fmt.sbprintf(&b, "Read the log %s, find the cause and fix it. ", r.state.log)
	fmt.sbprintf(&b, "You are in the ravnix checkout %s; the private checkout %s is added. ", r.cfg.ravnix_checkout, r.cfg.private_checkout)
	if open {
		fmt.sbprintf(&b, "A fix in ravnix goes on the branch %s, a fix in the private flake goes on its main; commit it there. ", r.state.branch)
	} else {
		strings.write_string(&b, "There is no open bump branch: commit the fix on the main of the private flake; ravnix's main takes no commit. ")
	}
	strings.write_string(&b, "Test only the checks that failed, and build a host only if your fix touches it. ")
	strings.write_string(&b, "Do not run the full gate (scripts/check.sh without --fast, scripts/gate-run.sh) and do not push: ravnix-update does both. ")
	strings.write_string(&b, "When you are done, tell the user to close this session; the update then goes on by itself.")
	return strings.to_string(b)
}

// stop ends the pass at step: it says what failed, saves the state and
// offers Claude Code. Once Claude has ended it asks whether the run goes on,
// and a yes sets again. The status is 1 either way. A refusal of preflight
// leaves the state at the step it had: that is where a resume stands, and it
// must be on disk before the question, at which the tool may be killed. The
// step's line is over: nothing draws on the question, or on Claude's screen.
// While the bump can be set aside (aside.odin), the question has that answer
// too, and it sets again as well. hint is what to do about it: it is said here
// and to Claude, but it is no part of the reason that a bump set aside keeps.
stop :: proc(r: ^Runner, step: Step, what: string, res: Run_Result, hint := "") -> int {
	full := what if hint == "" else fmt.tprintf("%s; %s", what, hint)
	r.progress.active = false
	if step != .Preflight {
		r.state.step = step
	}
	keep_state(r)
	say(r, fmt.tprintf("ravnix-update: stopped at %v: %s\n%s\nlog: %s\n", step, full, tail_lines(output_of(res), ERROR_TAIL), r.state.log))
	note := fmt.tprintf("stopped at %v: %s", step, full)
	if can_set_aside(r, step) {
		switch ask_choice(r, note) {
		case 1:
			set_aside(r, what)
			return EXIT_STOP
		case 3:
			return EXIT_STOP
		}
	} else if yes, _ := ask_unless_no(r, "Start Claude Code to fix this? [Y/n] ", note); !yes {
		return EXIT_STOP
	}
	// The log has the command without the prompt, which it would repeat.
	claude := Cmd{argv = {"claude", "--add-dir", r.cfg.private_checkout, claude_prompt(r, step, full)}, dir = r.cfg.ravnix_checkout}
	logged_interactive(r, claude, fmt.tprintf("claude --add-dir %s  (fix the stop at %v, on the terminal, in %s)", r.cfg.private_checkout, step, claude.dir))
	// Whoever closed the session still looks: no notification.
	r.progress.last_answer = hnow(r.hooks)
	r.again, _ = ask_unless_no(r, "Go on with the update? [Y/n] ", "")
	return EXIT_STOP
}

// ask_unless_no asks question, with note in its notification. Enter, y and
// yes are a yes; anything else is a no, and so is the end of input, which is
// not answered.
ask_unless_no :: proc(r: ^Runner, question, note: string) -> (yes, answered: bool) {
	answer, got := prompt(r, question, note)
	a := strings.to_lower(strings.trim_space(answer), context.temp_allocator)
	return got && (a == "" || a == "y" || a == "yes"), got
}

// logged_interactive is interactive for a run: the log gets line, with the
// time, and how the command ended.
logged_interactive :: proc(r: ^Runner, cmd: Cmd, line: string) -> int {
	start := log_start(r, "$", line)
	code := interactive(r.hooks, cmd)
	log_end(r, start, fmt.tprintf("exit %d", code))
	return code
}

// interactive runs cmd on the user's terminal. Under test it is the run
// hook, as everything else.
interactive :: proc(h: Hooks, cmd: Cmd) -> int {
	if h.run != nil {
		return h.run(h.data, cmd).exit_code
	}
	p, err := os.process_start({command = cmd.argv, working_dir = cmd.dir, stdin = os.stdin, stdout = os.stdout, stderr = os.stderr})
	if err != nil {
		hwrite(h, fmt.tprintf("ravnix-update: cannot start %s: %s\n", cmd.argv[0], os.error_string(err)))
		return 127
	}
	state, werr := os.process_wait(p)
	// Nobody knows how it ended, so it did not end well.
	return state.exit_code if werr == nil else 1
}
