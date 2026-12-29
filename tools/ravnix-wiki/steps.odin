package ravnix_wiki

import "base:runtime"
import "core:fmt"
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
	quiet:             bool, // only what was written goes into the log note
	day:               string,
	time:              string,
	now:               i64, // day and time in seconds since 1970
	out:               ^os.File,
	errf:              ^os.File,
	steps_ran:         [dynamic]string,
	written:           [dynamic]string,
	would_write:       [dynamic]string,
	skipped:           [dynamic]string,
	warnings:          [dynamic]string, // for the log note, where a person reads them
	failures:          [dynamic]Step_Failure,
	uncommitted:       [dynamic]string, // in this vault
	elsewhere:         [dynamic]string, // whole paths the run keeps in the list and does not commit
	config:            Config, // what the vault says, read once
	config_why:        string, // why there is none
	wiki:              Wiki, // through wiki_of
	walked:            bool,
	walk_why:          string,
	head:              [dynamic]u8, // the start of the note the walk reads
	digest_file:       string, // --digest, "" without it
	search_file:       string, // --search, "" without it
	leftovers_file:    string, // --leftovers, "" without it
	said:              bool, // a step told on standard output what it did
}

Step :: struct {
	name:  string,
	run:   proc(r: ^Run) -> string,
	named: bool, // runs only when the command line names it
	on:    proc(r: ^Run) -> bool, // whether this run has the step at all, nil: always
}

STEPS := []Step {
	{name = "index", run = write_index},
	{name = "hubs", run = write_hubs},
	{name = "topics", run = write_topics},
	{name = "check", run = check_vault},
	{name = "leftovers", run = commit_leftovers, on = has_leftovers}, // last: it leaves out what the others wrote
	{name = "digest", run = write_digest, named = true},
	{name = "digest-waiting", run = post_waiting, named = true},
}

// look reads a note a step may write, for the step to build the new text
// from and to hand to put or put_block. nil means there is no such note, or
// that it has a conflicted copy, which makes either skip it.
look :: proc(r: ^Run, path: string) -> (was: Maybe(string), why: string) {
	problem := step_path_problem(path)
	if problem != "" && !strings.has_prefix(path, "Topics/") {
		problem = hub_path_problem(r, path)
	}
	if problem != "" {
		return nil, one_line(r, problem)
	}
	t: Target
	t, _, problem = open_target(r, path)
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
		return changed_since(r, path)
	case:
		return settle(r, &t, text)
	}
	return ""
}

// put_block writes the block of one hub, both markers included, and nothing
// else in the note: whatever the step hands it, the bytes outside the markers
// are the ones the step read. Otherwise it does as put, but it never makes a
// note.
put_block :: proc(r: ^Run, path, block: string, was: Maybe(string)) -> string {
	if problem := hub_path_problem(r, path); problem != "" {
		return one_line(r, problem)
	}
	kept := strings.clone(path, r.allocator)
	t, conflict, why := open_target(r, kept)
	defer close_target(t)
	switch {
	case why != "":
		return one_line(r, why)
	case conflict:
		append_unique(&r.skipped, kept)
		return ""
	case as_found(t) != was:
		return changed_since(r, path)
	case !t.exists:
		return one_line(r, strings.concatenate({path, " does not exist, and a block makes no note"}, context.temp_allocator))
	}
	text, problem := with_block(t.text, block)
	if problem != "" {
		return one_line(r, strings.concatenate({path, ": ", problem}, context.temp_allocator))
	}
	return settle(r, &t, text)
}

changed_since :: proc(r: ^Run, path: string) -> string {
	return one_line(r, strings.concatenate({path, " changed since the step read it"}, context.temp_allocator))
}

// settle makes the note hold text, if it does not yet, or notes that a dry
// run would.
settle :: proc(r: ^Run, t: ^Target, text: string) -> string {
	switch {
	case t.exists && t.text == text:
	case r.dry_run:
		append_unique(&r.would_write, t.path)
	case:
		if failure := replace_target(r, t, text); failure != "" {
			return one_line(r, failure)
		}
		append_unique(&r.written, t.path)
	}
	return ""
}

// warn tells a person of something that is wrong and stays so: on standard
// error, and in the night's log note, where the digest reads it.
warn :: proc(r: ^Run, format: string, args: ..any) {
	warning := fmt.aprintf(format, ..args, allocator = r.allocator)
	append(&r.warnings, warning)
	warn_err(r.errf, "%s", warning)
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
