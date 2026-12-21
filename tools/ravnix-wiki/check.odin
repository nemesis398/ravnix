// The vault's own check, and what it says.
package ravnix_wiki

import "core:strings"
import "core:time"

CHECK_TIMEOUT :: 2 * time.Minute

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
