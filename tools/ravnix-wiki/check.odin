// What can stay wrong for long, so that it is told once and not with every
// run: a vault its own check finds red, and embeddings that fail.
package ravnix_wiki

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"

CHECK_TIMEOUT :: 2 * time.Minute
EMBED_FAILING_NAME :: "embed-failing"
PASSAGES_LEFT :: "qmd embed: " // starts the reason when it ran and left passages out

// What the vault's check says. A check that did not work says nothing about
// the vault, so red is false then.
Verdict :: struct {
	red:     bool,
	errors:  []string, // its lines that start with ERROR
	summary: string, // its line that starts with SUMMARY
	broken:  string, // why the check itself did not work, "" when it did
}

// run_check runs the vault's check once. One that fails has done its work when
// it got as far as its summary.
run_check :: proc(program: string) -> (v: Verdict) {
	checked := run_child({program}, nil, CHECK_TIMEOUT, MAX_PRINTED)
	errors := make([dynamic]string)
	said := string(checked.stdout)
	for line in strings.split_lines_iterator(&said) {
		switch {
		case strings.has_prefix(line, "ERROR"):
			append(&errors, sanitize(line))
		case strings.has_prefix(line, "SUMMARY"):
			v.summary = sanitize(line)
		}
	}
	v.errors = errors[:]
	why := child_problem(program, checked, CHECK_TIMEOUT)
	finished := checked.start_error == "" && !checked.timed_out && !checked.too_much
	if finished && v.summary != "" {
		v.red = why != ""
	} else {
		v.broken = why
	}
	return v
}

// check_vault is the step check: it tells what is wrong and stays so, a red
// vault and embeddings that fail, once a night. It needs the search's
// configuration, which names the vault's check, and does nothing without it.
check_vault :: proc(r: ^Run) -> string {
	if r.search_file == "" {
		return ""
	}
	c, why := read_search_config(r.search_file)
	if why != "" {
		return why
	}
	verdict := run_check(c.check)
	if verdict.red {
		switch len(verdict.errors) {
		case 0:
			warn(r, "the vault's check is red: %s", quoted(verdict.summary))
		case 1:
			warn(r, "the vault's check found 1 error, the first: %s", quoted(verdict.errors[0]))
		case:
			warn(r, "the vault's check found %d errors, the first: %s", len(verdict.errors), quoted(verdict.errors[0]))
		}
	}
	if failure, standing := read_embed_failure(r.state).?; standing {
		warn(
			r,
			"the embeddings have failed in %d %s since %s: %s",
			failure.runs,
			"run" if failure.runs == 1 else "runs",
			failure.moment,
			quoted(failure.reason),
		)
	}
	return quoted(verdict.broken) if verdict.broken != "" else ""
}

// quoted is a line from outside as a code span for the log note, in which it can
// be no link, tag or comment. The brackets go too, because the vault's check
// reads a link in a code span as one.
quoted :: proc(text: string) -> string {
	b := strings.builder_make()
	strings.write_byte(&b, '`')
	for c in transmute([]u8)clip(one_row(text)) {
		switch c {
		case '[', ']':
		case '`':
			strings.write_byte(&b, '\'')
		case:
			strings.write_byte(&b, c)
		}
	}
	strings.write_byte(&b, '`')
	return strings.to_string(b)
}

// Embeddings that failed in every run since a moment.
Embed_Failure :: struct {
	moment: string, // of the first of these runs, "YYYY-MM-DD HH:MM"
	runs:   int,
	reason: string, // one line
}

// read_embed_failure gives the failure that still stands, from the file
// embed-failing with one line for each field. A file that is not whole is none.
read_embed_failure :: proc(state: string) -> Maybe(Embed_Failure) {
	text, why := read_config_file(state_file_path(state, EMBED_FAILING_NAME))
	lines := strings.split_lines(text)
	if why != "" || len(lines) != 4 || lines[3] != "" || lines[2] == "" {
		return nil
	}
	moment := lines[0]
	runs, is_number := strconv.parse_int(lines[1], 10)
	if len(moment) != 16 || !is_day(moment[:10]) || moment[10] != ' ' || !is_clock(moment[11:]) || !is_number || runs < 1 {
		return nil
	}
	return Embed_Failure{moment, runs, lines[2]}
}

// note_embedding tells how the embeddings went, why being "" when they went
// well: the first failure and one of another kind with its reason, and the end
// of it. It returns why the file could not be kept.
note_embedding :: proc(state: string, env: Environment, why: string, out, errf: ^os.File) -> string {
	failure, standing := read_embed_failure(state).?
	if why == "" {
		if problem := remove_state(state, EMBED_FAILING_NAME); problem != "" {
			return problem
		}
		if standing {
			fmt.fprintfln(out, "the embeddings work again: %d %s failed since %s", failure.runs, "run" if failure.runs == 1 else "runs", failure.moment)
		}
		return ""
	}
	if !standing {
		failure.moment = fmt.tprintf("%s %s", env.day, env.time)
	}
	failure.runs += 1
	// The words of one kind differ from run to run: a server that starts says
	// something else each time, and the notes left out are others.
	if !standing || strings.has_prefix(failure.reason, PASSAGES_LEFT) != strings.has_prefix(why, PASSAGES_LEFT) {
		failure.reason = one_row(sanitize(why))
		warn_err(errf, "%s", failure.reason)
	}
	return replace_state(state, EMBED_FAILING_NAME, fmt.tprintf("%s\n%d\n%s\n", failure.moment, failure.runs, failure.reason))
}
