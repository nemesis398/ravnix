package ravnix_wiki

import "base:runtime"
import "core:os"
import "core:strings"
import "core:sys/linux"

Step_Failure :: struct {
	name:   string,
	reason: string,
}

Run :: struct {
	allocator:         runtime.Allocator, // the run's own, for what outlives a step
	vault:             string, // a whole, clean path
	vault_fd:          linux.Fd,
	state:             string,
	commit_program:    string,
	dry_run:           bool,
	day:               string,
	time:              string,
	out:               ^os.File,
	errf:              ^os.File,
	steps_ran:         [dynamic]string,
	written:           [dynamic]string,
	would_write:       [dynamic]string,
	skipped:           [dynamic]string,
	failures:          [dynamic]Step_Failure,
	uncommitted:       [dynamic]string, // in this vault
	elsewhere:         [dynamic]string, // whole paths in other vaults
}

Step :: struct {
	name: string,
	run:  proc(r: ^Run) -> string,
}

STEPS := []Step{}

// look reads a note a step may write, for the step to build the new text
// from and to hand to put. nil means there is no such note, or that it has a
// conflicted copy, which makes put skip it.
look :: proc(r: ^Run, path: string) -> (was: Maybe(string), why: string) {
	if problem := step_path_problem(path); problem != "" {
		return nil, one_line(r, problem)
	}
	t, _, problem := open_target(r, path)
	defer close_target(t)
	if problem != "" {
		return nil, one_line(r, problem)
	}
	return as_found(t), ""
}

// put writes one note for a step. was is what look gave the step: a note that
// is different by now holds someone's edit, and put fails instead of writing
// over it. It returns "" or the reason it failed. A file skipped because a
// conflicted copy is beside it is noted in the run, not returned as the
// step's failure.
put :: proc(r: ^Run, path, text: string, was: Maybe(string)) -> string {
	if problem := step_path_problem(path); problem != "" {
		return one_line(r, problem)
	}
	// The step may free its path before the run uses it again.
	kept := strings.clone(path, r.allocator)
	t, conflict, why := open_target(r, kept)
	defer close_target(t)
	switch {
	case why != "":
		return one_line(r, why)
	case conflict:
		append_unique(&r.skipped, kept)
	case as_found(t) != was:
		return one_line(r, strings.concatenate({path, " changed since the step read it"}, context.temp_allocator))
	case t.exists && t.text == text:
	case r.dry_run:
		append_unique(&r.would_write, kept)
	case:
		if failure := replace_target(r, &t, text); failure != "" {
			return one_line(r, failure)
		}
		append_unique(&r.written, kept)
	}
	return ""
}

// one_line is a reason that outlives the step and fits the log note's line.
one_line :: proc(r: ^Run, reason: string) -> string {
	fields := strings.fields(reason, context.temp_allocator)
	return strings.join(fields, " ", r.allocator)
}

append_unique :: proc(list: ^[dynamic]string, value: string) {
	for v in list^ {
		if v == value {
			return
		}
	}
	append(list, value)
}

has_string :: proc(list: []string, value: string) -> bool {
	for v in list {
		if v == value {
			return true
		}
	}
	return false
}
