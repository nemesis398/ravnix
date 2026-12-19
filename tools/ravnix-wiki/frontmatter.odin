// The few values the steps need from a note's frontmatter.
package ravnix_wiki

import "core:strings"

Frontmatter :: struct {
	description: string, // "" when it is missing or empty
	status:      string,
	type:        string,
	why:         string, // why a description that is there does not count
}

// frontmatter_lines is the text between a first line "---" and the next one.
// With whole unset, text is the start of a longer note, and its last line
// may be cut.
frontmatter_lines :: proc(text: string, whole: bool) -> (lines: string, ok: bool) {
	is_fence :: proc(text: string, start, stop: int) -> bool {
		return strings.trim_suffix(text[start:stop], "\r") == "---"
	}
	first := strings.index_byte(text, '\n')
	if first < 0 || !is_fence(text, 0, first) {
		return "", false
	}
	for at := first + 1; at < len(text); {
		stop := strings.index_byte(text[at:], '\n')
		if stop < 0 {
			return text[first + 1:at], whole && is_fence(text, at, len(text))
		}
		if is_fence(text, at, at + stop) {
			return text[first + 1:at], true
		}
		at += stop + 1
	}
	return "", false
}

read_frontmatter :: proc(lines: string) -> (f: Frontmatter) {
	if raw, after, there := key_value(lines, "status"); there && !goes_on(after) {
		f.status, _ = yaml_text(raw)
	}
	if raw, after, there := key_value(lines, "type"); there && !goes_on(after) {
		f.type, _ = yaml_text(raw)
	}
	raw, after, there := key_value(lines, "description")
	if !there {
		return
	}
	text, ok := yaml_text(raw)
	switch {
	case !ok || goes_on(after):
		f.why = "its description is not plain or quoted text on one line"
	case holds_comment(text):
		f.why = "its description holds <!--, --> or %%"
	case has_control(text):
		f.why = "its description holds a control character"
	case:
		f.description = strings.trim_space(text)
	}
	return
}

// key_value finds the first line "KEY: ..." and gives what follows the colon
// and the lines after it.
key_value :: proc(lines, key: string) -> (raw, after: string, there: bool) {
	after = lines
	for line in strings.split_lines_iterator(&after) {
		if !strings.has_prefix(line, key) || !strings.has_prefix(line[len(key):], ":") {
			continue
		}
		raw = line[len(key) + 1:]
		if raw == "" || raw[0] == ' ' || raw[0] == '\t' {
			return raw, after, true
		}
	}
	return "", "", false
}

// goes_on says whether the value of a key goes on in the lines after it: in
// an indented line, or in a list that starts at the line's start.
goes_on :: proc(after: string) -> bool {
	rest := after
	for line in strings.split_lines_iterator(&rest) {
		text := strings.trim_space(line)
		if text == "" {
			continue
		}
		if text[0] == '#' {
			return false
		}
		return line[0] == ' ' || line[0] == '\t' || text == "-" || strings.has_prefix(line, "- ")
	}
	return false
}

// yaml_text reads a scalar on one line as YAML does. ok is false for every
// other form, and for what YAML refuses.
yaml_text :: proc(raw: string) -> (text: string, ok: bool) {
	// nothing may follow a closing quote but a comment.
	ends :: proc(rest: string) -> bool {
		s := strings.trim_left(rest, " \t")
		return s == "" || (s[0] == '#' && len(s) < len(rest))
	}
	s := strings.trim(raw, " \t\r")
	if s == "" || s[0] == '#' {
		return "", true
	}
	if s[0] == '"' || s[0] == '\'' {
		quote := s[0]
		b := strings.builder_make()
		for i := 1; i < len(s); i += 1 {
			c := s[i]
			next := s[i + 1] if i + 1 < len(s) else 0
			switch {
			case quote == '"' && c == '\\':
				if next != '"' && next != '\\' {
					return "", false
				}
				strings.write_byte(&b, next)
				i += 1
			case quote == '\'' && c == quote && next == quote:
				strings.write_byte(&b, quote)
				i += 1
			case c == quote:
				return strings.to_string(b), ends(s[i + 1:])
			case:
				strings.write_byte(&b, c)
			}
		}
		return "", false
	}
	for i in 1 ..< len(s) {
		if s[i] == '#' && (s[i - 1] == ' ' || s[i - 1] == '\t') {
			s = strings.trim_right(s[:i], " \t")
			break
		}
	}
	if strings.index_byte("[]{},&*!|>%@`", s[0]) >= 0 {
		return "", false
	}
	if strings.index_byte("-?:", s[0]) >= 0 && (len(s) == 1 || s[1] == ' ' || s[1] == '\t') {
		return "", false
	}
	if strings.contains(s, ": ") || strings.contains(s, ":\t") || s[len(s) - 1] == ':' {
		return "", false
	}
	switch s {
	case "~", "null", "Null", "NULL":
		return "", true
	}
	return s, true
}

holds_comment :: proc(text: string) -> bool {
	for mark in ([]string{"<!--", "-->", "%%"}) {
		if strings.contains(text, mark) {
			return true
		}
	}
	return false
}
