// The day's log note and the line a run adds to it.
package ravnix_wiki

import "core:fmt"
import "core:strings"

log_header :: proc(day: string) -> string {
	return strings.concatenate({
		"---\ntype: log\ncreated: ",
		day,
		"\ndescription: \"What the wiki's scripts wrote on their own that day.\"\n---\n\n",
	})
}

// build_log_content is what follows the time on the log line, or "" when a
// non-dry run has nothing to say.
build_log_content :: proc(r: ^Run) -> string {
	parts := make([dynamic]string, 0, 8, context.allocator)
	if r.dry_run {
		if len(r.would_write) > 0 {
			b := strings.builder_make(context.allocator)
			strings.write_string(&b, "dry run, would write ")
			for p, i in r.would_write {
				if i > 0 {
					strings.write_string(&b, ", ")
				}
				strings.write_byte(&b, '`')
				strings.write_string(&b, p)
				strings.write_byte(&b, '`')
			}
			strings.write_byte(&b, '.')
			append(&parts, strings.to_string(b))
		} else {
			append(&parts, "dry run, nothing to write.")
		}
	} else if len(r.written) > 0 {
		b := strings.builder_make(context.allocator)
		for p, i in r.written {
			if i > 0 {
				strings.write_string(&b, ", ")
			}
			_, name := split_note_path(p)
			strings.write_string(&b, "[[")
			strings.write_string(&b, stem_of(name))
			strings.write_string(&b, "]]")
		}
		strings.write_string(&b, ": written.")
		append(&parts, strings.to_string(b))
	}
	// A quiet run is started again by the next change of a log note, so a line
	// that each run repeats would never end.
	if !r.quiet {
		for p in r.skipped {
			append(&parts, fmt.tprintf("`%s` skipped: a conflicted copy is beside it.", p))
		}
		for warning in r.warnings {
			append(&parts, fmt.tprintf("Warning: %s.", warning))
		}
		for failure in r.failures {
			append(&parts, fmt.tprintf("step %s failed: %s.", failure.name, failure.reason))
		}
	}
	if len(parts) == 0 {
		return ""
	}
	b := strings.builder_make(context.allocator)
	for part, i in parts {
		if i > 0 {
			strings.write_byte(&b, ' ')
		}
		strings.write_string(&b, part)
	}
	if len(r.steps_ran) > 0 {
		strings.write_string(&b, " Source: ravnix-wiki (")
		for name, i in r.steps_ran {
			if i > 0 {
				strings.write_string(&b, ", ")
			}
			strings.write_string(&b, name)
		}
		strings.write_string(&b, ").")
	} else {
		strings.write_string(&b, " Source: ravnix-wiki.")
	}
	return strings.to_string(b)
}

Log_Write :: enum {
	Written,
	Conflict,
	Failed,
}

// write_log_lines appends lines (without the leading "- ") to today's log
// note, making the note when missing. A conflicted copy beside it returns
// Conflict and writes nothing.
write_log_lines :: proc(r: ^Run, lines: ..string) -> (Log_Write, string) {
	t, conflict, why := open_target(r, log_note_path(r.day))
	defer close_target(t)
	if why != "" {
		return .Failed, why
	}
	if conflict {
		return .Conflict, ""
	}
	before := t.text if t.exists else log_header(r.day)
	newline := "" if before == "" || strings.has_suffix(before, "\n") else "\n"
	b := strings.builder_make()
	strings.write_string(&b, before)
	strings.write_string(&b, newline)
	for line in lines {
		strings.write_string(&b, "- ")
		strings.write_string(&b, line)
		strings.write_byte(&b, '\n')
	}
	if why = replace_target(r, &t, strings.to_string(b)); why != "" {
		return .Failed, why
	}
	return .Written, ""
}
