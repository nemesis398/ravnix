// The secrets: gitleaks finds them, and they never reach the disk.
package ravnix_raw

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sys/linux"
import "core:unicode"
import "core:unicode/utf8"

MASK :: "[MASKED]"
MAX_SCANS :: 8

// A shorter secret may be part of other words.
LONG_SECRET :: 12

Finding :: struct {
	line:      int, // from 1
	last_line: int,
	found:     string, // the secret with the words that gave it away
	secret:    string,
}

// mask replaces every secret in text, and looks again until gitleaks finds
// none. masked counts different ones. why is set when that does not come
// true; the text is then not to be written anywhere, and why holds no part of
// it.
mask :: proc(text, gitleaks: string) -> (clean: string, masked: int, why: string) {
	clean = text
	seen := make(map[string]struct{})
	for _ in 0 ..< MAX_SCANS {
		findings: []Finding
		if findings, why = find_secrets(clean, gitleaks); why != "" {
			return "", 0, why
		}
		if len(findings) == 0 {
			return clean, len(seen), ""
		}
		for f in findings {
			seen[f.secret] = {}
		}
		clean = mask_findings(clean, findings)
	}
	return "", 0, "gitleaks still finds a secret after all were masked"
}

// mask_findings masks each secret where it was found, and unless it is a plain
// word, which may be no secret at all, wherever else it is. One that is not in
// the text, because it was encoded, takes all its lines along.
mask_findings :: proc(text: string, findings: []Finding, allocator := context.allocator) -> string {
	lines := strings.split(text, "\n", context.temp_allocator)
	for f in findings {
		if f.secret != "" && strings.contains(text, f.secret) {
			continue
		}
		for i in max(f.line, 1) ..= min(f.last_line, len(lines)) {
			lines[i - 1] = MASK
		}
	}
	clean := strings.join(lines, "\n", allocator)
	// The longest first, since one may hold another.
	sorted := slice.clone(findings, context.temp_allocator)
	slice.stable_sort_by(sorted, proc(a, b: Finding) -> bool {
		return len(a.secret) > len(b.secret)
	})
	for f in sorted {
		if f.secret == "" {
			continue
		}
		if at := strings.last_index(f.found, f.secret); at >= 0 {
			masked := strings.concatenate({f.found[:at], MASK, f.found[at + len(f.secret):]}, context.temp_allocator)
			clean, _ = strings.replace_all(clean, f.found, masked, allocator)
		}
		switch {
		case is_plain_word(f.secret):
		case len(f.secret) < LONG_SECRET:
			clean = replace_word(clean, f.secret, allocator)
		case:
			clean, _ = strings.replace_all(clean, f.secret, MASK, allocator)
		}
	}
	return clean
}

is_plain_word :: proc(text: string) -> bool {
	for r, i in text {
		if !unicode.is_letter(r) || (i > 0 && unicode.is_upper(r)) {
			return false
		}
	}
	return true
}

// replace_word masks word where no letter or digit is next to it.
replace_word :: proc(text, word: string, allocator := context.allocator) -> string {
	in_word :: proc(r: rune) -> bool {
		return unicode.is_letter(r) || unicode.is_digit(r)
	}
	b := strings.builder_make(allocator)
	rest := text
	before: rune
	for {
		at := strings.index(rest, word)
		if at < 0 {
			strings.write_string(&b, rest)
			return strings.to_string(b)
		}
		if at > 0 {
			before, _ = utf8.decode_last_rune_in_string(rest[:at])
		}
		after, _ := utf8.decode_rune_in_string(rest[at + len(word):])
		strings.write_string(&b, rest[:at])
		strings.write_string(&b, word if in_word(before) || in_word(after) else MASK)
		before, _ = utf8.decode_last_rune_in_string(word)
		rest = rest[at + len(word):]
	}
}

// find_secrets gives gitleaks the text in a file that is only in memory, and
// reads the report, which quotes the secrets, from a pipe.
find_secrets :: proc(text, gitleaks: string) -> (findings: []Finding, why: string) {
	fd, errno := linux.memfd_create("conversation", {.CLOEXEC})
	if errno != .NONE {
		return nil, "there is no memory for the text to scan"
	}
	file := os.new_file(uintptr(fd), "conversation")
	defer os.close(file)
	if _, err := os.write(file, transmute([]u8)text); err != nil {
		return nil, "there is no memory for the text to scan"
	}
	if _, err := os.seek(file, 0, .Start); err != nil {
		return nil, "the text to scan cannot be read again"
	}
	state, report, _, err := os.process_exec(
		{
			command = {
				gitleaks, "stdin", "--no-banner", "--log-level", "fatal", "--exit-code", "0",
				"--report-format", "json", "--report-path", "-", "--config", RULES,
				"--gitleaks-ignore-path", "/dev/null", "--ignore-gitleaks-allow",
			},
			stdin = file,
		},
		context.allocator,
	)
	if err != nil {
		return nil, fmt.aprintf("cannot run %s: %s", gitleaks, os.error_string(err))
	}
	if state.exit_code != 0 {
		return nil, fmt.aprintf("gitleaks exited with status %d", state.exit_code)
	}
	value, parse_err := json.parse(report)
	list, is_list := value.(json.Array)
	if parse_err != nil || !is_list {
		return nil, "gitleaks printed no report"
	}
	found := make([dynamic]Finding)
	for item in list {
		line, _ := field(item, "StartLine").(json.Float)
		last, _ := field(item, "EndLine").(json.Float)
		append(&found, Finding{int(line), int(last), text_of(item, "Match"), text_of(item, "Secret")})
	}
	return found[:], ""
}
