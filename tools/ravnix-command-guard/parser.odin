// The shell reader: the command line is split the way a POSIX shell does,
// with quote removal, escapes, comments, redirections, joins, command and
// process substitution, heredocs and here-strings. A simple command is
// judged as soon as its words end; nested command texts (substitutions, a
// shell's -c argument, eval, rebase --exec, aliases) go into the judge's
// queue and are read the same way.
package ravnix_command_guard

import "base:runtime"
import "core:strings"

Scan_Mode :: enum {
	Top,
	Paren,
	Backtick,
}

PROCSUB_OPEN :: u8(0x0e)
PROCSUB_CLOSE :: u8(0x0f)

Heredoc :: struct {
	strip:  bool,
	script: bool,
	delim:  string,
}

Parser :: struct {
	judge:    ^Judge,
	text:     string,
	pos:      int,
	heredocs: [dynamic]Heredoc,
}

parse_text :: proc(j: ^Judge, text: string) {
	p := Parser{
		judge    = j,
		text     = text,
		pos      = 0,
		heredocs = make([dynamic]Heredoc, j.alloc),
	}
	scan(&p, .Top, 0)
}

is_shell_boundary :: proc(c: u8) -> bool {
	return c == ' ' || c == '\t' || c == '\n' || c == ';' || c == '&' || c == '|' ||
		c == '(' || c == ')' || c == '<' || c == '>'
}

is_word_special :: proc(c: u8) -> bool {
	return c == '\\' || c == '\'' || c == '"' || c == '$' || c == '`'
}

skip_blanks :: proc(p: ^Parser) {
	for p.pos < len(p.text) {
		c := p.text[p.pos]
		if c != ' ' && c != '\t' {
			break
		}
		p.pos += 1
	}
}

is_redirect_end :: proc(c: u8) -> bool {
	return c == '\n' || c == ';' || c == '&' || c == '|' || c == '(' || c == ')' ||
		c == '<' || c == '>'
}

add_word :: proc(words: ^[dynamic]string, word: string, p: ^Parser) {
	if is_all_digits(word) && p.pos < len(p.text) {
		c := p.text[p.pos]
		if c == '<' || c == '>' {
			return // the fd number of 2>file or 2>&1, not an argument
		}
	}
	expanded := expand_braces(word, p.judge)
	for w in expanded {
		append(words, w)
	}
}

append_expanded :: proc(words: ^[dynamic]string, word: string, j: ^Judge) {
	expanded := expand_braces(word, j)
	for w in expanded {
		append(words, w)
	}
}

contains_brace_marker :: proc(s: string) -> bool {
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c == MARK_ESC {
			i += 1
			continue
		}
		if c == MARK_LBRACE || c == MARK_RBRACE || c == MARK_COMMA {
			return true
		}
	}
	return false
}

BRACE_EXPANSION_LIMIT :: 256

finalize_marked :: proc(s: string, alloc: runtime.Allocator) -> string {
	b := strings.builder_make(alloc)
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c == MARK_ESC && i + 1 < len(s) {
			i += 1
			strings.write_byte(&b, s[i])
		} else if c == MARK_LBRACE {
			strings.write_byte(&b, '{')
		} else if c == MARK_RBRACE {
			strings.write_byte(&b, '}')
		} else if c == MARK_COMMA {
			strings.write_byte(&b, ',')
		} else {
			strings.write_byte(&b, c)
		}
	}
	return strings.to_string(b)
}

expand_braces_rec :: proc(s: string, j: ^Judge, out: ^[dynamic]string) {
	if halted(j) {
		return
	}
	// Find the first brace group that has a comma at its own level.
	open := -1
	close := len(s)
	for i := 0; i < len(s); i += 1 {
		if s[i] == MARK_ESC {
			i += 1
			continue
		}
		if s[i] != MARK_LBRACE {
			continue
		}
		depth := 1
		has_comma := false
		k := i + 1
		for k < len(s) {
			c := s[k]
			if c == MARK_ESC && k + 1 < len(s) {
				k += 2
				continue
			}
			if c == MARK_LBRACE {
				depth += 1
			} else if c == MARK_RBRACE {
				depth -= 1
				if depth == 0 {
					break
				}
			} else if c == MARK_COMMA && depth == 1 {
				has_comma = true
			}
			k += 1
		}
		if depth == 0 && k < len(s) && has_comma {
			open = i
			close = k
			break
		}
	}
	if open < 0 {
		append(out, finalize_marked(s, j.alloc))
		return
	}
	prefix := s[:open]
	suffix := s[close + 1:]
	// Expand the suffix once; it is shared by every alternative.
	suffix_words := make([dynamic]string, j.alloc)
	expand_braces_rec(suffix, j, &suffix_words)
	if halted(j) {
		return
	}
	start := open + 1
	depth := 1
	append_alt :: proc(prefix, alt: string, suffix_words: []string, j: ^Judge, out: ^[dynamic]string) {
		b := strings.builder_make(j.alloc)
		strings.write_string(&b, prefix)
		strings.write_string(&b, alt)
		alt_words := make([dynamic]string, j.alloc)
		expand_braces_rec(strings.to_string(b), j, &alt_words)
		if halted(j) {
			return
		}
		for a in alt_words {
			for sw in suffix_words {
				if len(out^) >= BRACE_EXPANSION_LIMIT {
					j.limit_hit = true
					return
				}
				cb := strings.builder_make(j.alloc)
				strings.write_string(&cb, a)
				strings.write_string(&cb, sw)
				append(out, strings.to_string(cb))
			}
		}
	}
	for k := open + 1; k <= close; k += 1 {
		if halted(j) {
			return
		}
		if k == close {
			append_alt(prefix, s[start:close], suffix_words[:], j, out)
			break
		}
		c := s[k]
		if c == MARK_ESC && k + 1 < close {
			k += 1
			continue
		}
		if c == MARK_LBRACE {
			depth += 1
		} else if c == MARK_RBRACE {
			depth -= 1
		} else if c == MARK_COMMA && depth == 1 {
			append_alt(prefix, s[start:k], suffix_words[:], j, out)
			start = k + 1
		}
	}
}

expand_braces :: proc(word: string, j: ^Judge) -> [dynamic]string {
	out := make([dynamic]string, j.alloc)
	if contains_brace_marker(word) {
		expand_braces_rec(word, j, &out)
		return out
	}
	if strings.index_byte(word, MARK_ESC) >= 0 {
		append(&out, finalize_marked(word, j.alloc))
		return out
	}
	append(&out, word)
	return out
}

// read_word reads one shell word at p.pos, with quote removal and the
// placeholders of substitutions, which are scanned on the way.
read_word :: proc(p: ^Parser, in_bt: bool, depth: int) -> string {
	j := p.judge
	start := p.pos
	k := start
	for k < len(p.text) {
		c := p.text[k]
		if is_shell_boundary(c) {
			p.pos = k
			return p.text[start:k]
		}
		if is_word_special(c) || is_expand_char(c) || is_marker_byte(c) {
			break
		}
		k += 1
	}
	if k >= len(p.text) {
		p.pos = k
		return p.text[start:k]
	}

	b := strings.builder_make(j.alloc)
	stop := false
	for p.pos < len(p.text) && !stop {
		if halted(j) {
			break
		}
		c := p.text[p.pos]
		if is_shell_boundary(c) {
			break
		}
		switch c {
		case '\\':
			if p.pos + 1 < len(p.text) {
				nx := p.text[p.pos + 1]
				if nx != '\n' {
					strings.write_byte(&b, nx)
				}
				p.pos += 2
			} else {
				p.pos += 1
			}
		case '\'':
			p.pos += 1
			found := false
			for p.pos < len(p.text) {
				if p.text[p.pos] == '\'' {
					p.pos += 1
					found = true
					break
				}
				strings.write_byte(&b, p.text[p.pos])
				p.pos += 1
			}
			if !found {
				j.parse_failed = true
				stop = true
			}
		case '"':
			p.pos += 1
			read_dq(p, &b, depth)
			if halted(j) {
				stop = true
			}
		case '`':
			if in_bt {
				stop = true
			} else {
				p.pos += 1
				scan(p, .Backtick, depth + 1)
				strings.write_string(&b, "`...`")
				if halted(j) {
					stop = true
				}
			}
		case '$':
			handle_dollar(p, &b, depth)
			if halted(j) {
				stop = true
			}
		case:
			write_unquoted(&b, c)
			p.pos += 1
		}
	}
	return strings.to_string(b)
}

handle_dollar :: proc(p: ^Parser, b: ^strings.Builder, depth: int) {
	j := p.judge
	if p.pos + 1 >= len(p.text) {
		strings.write_byte(b, '$')
		p.pos += 1
		return
	}
	nx := p.text[p.pos + 1]
	if nx == '(' {
		p.pos += 2
		if p.pos < len(p.text) && p.text[p.pos] == '(' {
			p.pos += 1
			if !consume_arithmetic(p, 2, depth + 1) {
				return
			}
			strings.write_string(b, "$((...))")
			return
		}
		scan(p, .Paren, depth + 1)
		strings.write_string(b, "$(...)")
	} else if nx == '{' {
		start := p.pos
		p.pos += 2
		skip_braces(p)
		if !halted(j) {
			strings.write_string(b, p.text[start:p.pos])
		}
	} else if nx == '\'' {
		p.pos += 2
		read_ansi(p, b)
	} else if nx == '"' {
		p.pos += 2
		read_dq(p, b, depth)
	} else {
		strings.write_byte(b, '$')
		p.pos += 1
	}
}

// consume_arithmetic reads the body of an arithmetic expansion `$(( ))` or
// command `(( ))` as data, starting after the opening parens with `depth`
// parenthesis levels already open. Command and process substitutions inside
// it are still scanned, because the shell runs them before the arithmetic.
consume_arithmetic :: proc(p: ^Parser, start_depth: int, depth: int) -> bool {
	j := p.judge
	pdepth := start_depth
	dummy := strings.builder_make(j.alloc)
	for p.pos < len(p.text) {
		if halted(j) {
			return false
		}
		c := p.text[p.pos]
		switch c {
		case '\\':
			if p.pos + 1 < len(p.text) {
				p.pos += 2
			} else {
				p.pos += 1
			}
		case '\'':
			p.pos += 1
			found := false
			for p.pos < len(p.text) {
				if p.text[p.pos] == '\'' {
					p.pos += 1
					found = true
					break
				}
				p.pos += 1
			}
			if !found {
				j.parse_failed = true
				return false
			}
		case '"':
			p.pos += 1
			read_dq(p, &dummy, depth + 1)
			if halted(j) {
				return false
			}
		case '`':
			p.pos += 1
			scan(p, .Backtick, depth + 1)
			if halted(j) {
				return false
			}
		case '$':
			handle_dollar(p, &dummy, depth + 1)
			if halted(j) {
				return false
			}
		case '(':
			pdepth += 1
			p.pos += 1
		case ')':
			pdepth -= 1
			p.pos += 1
			if pdepth == 0 {
				return true
			}
		case:
			p.pos += 1
		}
	}
	j.parse_failed = true
	return false
}

skip_braces :: proc(p: ^Parser) {
	depth := 1
	for p.pos < len(p.text) && depth > 0 {
		c := p.text[p.pos]
		if c == '\\' {
			if p.pos + 1 < len(p.text) {
				p.pos += 2
			} else {
				p.pos += 1
			}
		} else if c == '\'' {
			p.pos += 1
			found := false
			for p.pos < len(p.text) {
				if p.text[p.pos] == '\'' {
					p.pos += 1
					found = true
					break
				}
				p.pos += 1
			}
			if !found {
				p.judge.parse_failed = true
				return
			}
		} else if c == '"' {
			p.pos += 1
			found := false
			for p.pos < len(p.text) {
				cc := p.text[p.pos]
				if cc == '\\' && p.pos + 1 < len(p.text) {
					p.pos += 2
					continue
				}
				if cc == '"' {
					p.pos += 1
					found = true
					break
				}
				p.pos += 1
			}
			if !found {
				p.judge.parse_failed = true
				return
			}
		} else if c == '{' {
			depth += 1
			p.pos += 1
		} else if c == '}' {
			depth -= 1
			p.pos += 1
		} else {
			p.pos += 1
		}
	}
	if depth > 0 {
		p.judge.parse_failed = true
	}
}

read_dq :: proc(p: ^Parser, b: ^strings.Builder, depth: int) {
	j := p.judge
	for p.pos < len(p.text) {
		c := p.text[p.pos]
		if c == '"' {
			p.pos += 1
			return
		}
		if c == '\\' {
			if p.pos + 1 < len(p.text) {
				nx := p.text[p.pos + 1]
				if nx == '$' || nx == '`' || nx == '"' || nx == '\\' {
					strings.write_byte(b, nx)
					p.pos += 2
				} else if nx == '\n' {
					p.pos += 2
				} else {
					strings.write_byte(b, '\\')
					strings.write_byte(b, nx)
					p.pos += 2
				}
			} else {
				strings.write_byte(b, '\\')
				p.pos += 1
			}
			continue
		}
		if c == '`' {
			p.pos += 1
			scan(p, .Backtick, depth + 1)
			strings.write_string(b, "`...`")
			if halted(j) {
				return
			}
			continue
		}
		if c == '$' {
			handle_dollar(p, b, depth)
			if halted(j) {
				return
			}
			continue
		}
		strings.write_byte(b, c)
		p.pos += 1
	}
	j.parse_failed = true
}

read_ansi :: proc(p: ^Parser, b: ^strings.Builder) {
	for p.pos < len(p.text) {
		c := p.text[p.pos]
		if c == '\'' {
			p.pos += 1
			return
		}
		if c == '\\' {
			if p.pos + 1 >= len(p.text) {
				p.pos += 1
				break
			}
			nx := p.text[p.pos + 1]
			p.pos += 2
			switch nx {
			case 'a':
				strings.write_byte(b, 0x07)
			case 'b':
				strings.write_byte(b, 0x08)
			case 'e', 'E':
				strings.write_byte(b, 0x1b)
			case 'f':
				strings.write_byte(b, 0x0c)
			case 'n':
				strings.write_byte(b, 0x0a)
			case 'r':
				strings.write_byte(b, 0x0d)
			case 't':
				strings.write_byte(b, 0x09)
			case 'v':
				strings.write_byte(b, 0x0b)
			case '\\':
				strings.write_byte(b, '\\')
			case '\'':
				strings.write_byte(b, '\'')
			case '"':
				strings.write_byte(b, '"')
			case '?':
				strings.write_byte(b, '?')
			case 'c':
				if p.pos < len(p.text) {
					cc := p.text[p.pos]
					p.pos += 1
					if cc == '?' {
						strings.write_byte(b, 0x7f)
					} else if cc >= 'a' && cc <= 'z' {
						strings.write_byte(b, (cc - 'a' + 1) & 0x1f)
					} else {
						strings.write_byte(b, cc & 0x1f)
					}
				}
			case 'x':
				value: u32 = 0
				digits := 0
				for digits < 2 && p.pos < len(p.text) {
					d := hex_value(p.text[p.pos])
					if d < 0 {
						break
					}
					value = value * 16 + u32(d)
					p.pos += 1
					digits += 1
				}
				if digits == 0 {
					strings.write_byte(b, '\\')
					strings.write_byte(b, 'x')
				} else {
					strings.write_byte(b, u8(value))
				}
			case 'u':
				read_hex_codepoint(p, b, 4, 'u')
			case 'U':
				read_hex_codepoint(p, b, 8, 'U')
			case:
				if nx >= '0' && nx <= '7' {
					value: u32 = u32(nx - '0')
					digits := 1
					for digits < 3 && p.pos < len(p.text) {
						d := p.text[p.pos]
						if d < '0' || d > '7' {
							break
						}
						value = value * 8 + u32(d - '0')
						p.pos += 1
						digits += 1
					}
					strings.write_byte(b, u8(value))
				} else {
					strings.write_byte(b, '\\')
					strings.write_byte(b, nx)
				}
			}
			continue
		}
		strings.write_byte(b, c)
		p.pos += 1
	}
	p.judge.parse_failed = true
}

hex_value :: proc(c: u8) -> int {
	if c >= '0' && c <= '9' {
		return int(c - '0')
	}
	if c >= 'a' && c <= 'f' {
		return int(c - 'a') + 10
	}
	if c >= 'A' && c <= 'F' {
		return int(c - 'A') + 10
	}
	return -1
}

write_utf8 :: proc(b: ^strings.Builder, cp: u32) {
	if cp < 0x80 {
		strings.write_byte(b, u8(cp))
	} else if cp < 0x800 {
		strings.write_byte(b, u8(0xc0 | (cp >> 6)))
		strings.write_byte(b, u8(0x80 | (cp & 0x3f)))
	} else if cp < 0x10000 {
		strings.write_byte(b, u8(0xe0 | (cp >> 12)))
		strings.write_byte(b, u8(0x80 | ((cp >> 6) & 0x3f)))
		strings.write_byte(b, u8(0x80 | (cp & 0x3f)))
	} else if cp <= 0x10ffff {
		strings.write_byte(b, u8(0xf0 | (cp >> 18)))
		strings.write_byte(b, u8(0x80 | ((cp >> 12) & 0x3f)))
		strings.write_byte(b, u8(0x80 | ((cp >> 6) & 0x3f)))
		strings.write_byte(b, u8(0x80 | (cp & 0x3f)))
	} else {
		strings.write_byte(b, 0xef)
		strings.write_byte(b, 0xbf)
		strings.write_byte(b, 0xbd)
	}
}

read_hex_codepoint :: proc(p: ^Parser, b: ^strings.Builder, max_digits: int, letter: u8) {
	value: u32 = 0
	digits := 0
	for digits < max_digits && p.pos < len(p.text) {
		d := hex_value(p.text[p.pos])
		if d < 0 {
			break
		}
		value = value * 16 + u32(d)
		p.pos += 1
		digits += 1
	}
	if digits == 0 {
		strings.write_byte(b, '\\')
		strings.write_byte(b, letter)
		return
	}
	write_utf8(b, value)
}

feeds_shell :: proc(words: []string) -> bool {
	for w in words {
		if len(w) > 256 {
			continue
		}
		switch basename(w) {
		case "bash", "sh", "dash", "zsh", "ksh", "mksh", "ash", "source", ".":
			return true
		}
	}
	return false
}

flush_command :: proc(j: ^Judge, words: ^[dynamic]string, writes: ^[dynamic]string) {
	if len(words^) == 0 && len(writes^) == 0 {
		return
	}
	judge_command(j, words^[:], writes^[:])
	clear(words)
	clear(writes)
}

consume_heredocs :: proc(p: ^Parser) {
	if len(p.heredocs) == 0 {
		return
	}
	j := p.judge
	for hd in p.heredocs {
		body := strings.builder_make(j.alloc)
		for p.pos < len(p.text) {
			line_start := p.pos
			line_end := len(p.text)
			for k := p.pos; k < len(p.text); k += 1 {
				if p.text[k] == '\n' {
					line_end = k
					break
				}
			}
			line := p.text[line_start:line_end]
			if line_end < len(p.text) {
				p.pos = line_end + 1
			} else {
				p.pos = len(p.text)
			}
			compare := line
			if hd.strip {
				for len(compare) > 0 && compare[0] == '\t' {
					compare = compare[1:]
				}
			}
			if compare == hd.delim {
				break
			}
			if hd.script {
				strings.write_string(&body, compare)
				strings.write_byte(&body, '\n')
			}
		}
		if hd.script {
			text := strings.to_string(body)
			if len(text) > 0 {
				enqueue_text(j, text)
			}
		}
	}
	clear(&p.heredocs)
}

handle_less :: proc(p: ^Parser, words: ^[dynamic]string, writes: ^[dynamic]string, in_bt: bool, depth: int) {
	j := p.judge
	if p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '(' {
		p.pos += 2
		start := p.pos
		scan(p, .Paren, depth + 1)
		inner_end := p.pos
		inner := ""
		if inner_end > start {
			end := inner_end
			if p.text[end - 1] == ')' {
				end -= 1
			}
			inner = p.text[start:end]
		}
		pb := strings.builder_make(j.alloc)
		strings.write_byte(&pb, PROCSUB_OPEN)
		strings.write_string(&pb, inner)
		strings.write_byte(&pb, PROCSUB_CLOSE)
		append(words, strings.to_string(pb))
		return
	}
	if p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '<' {
		p.pos += 2
		if p.pos < len(p.text) && p.text[p.pos] == '<' {
			p.pos += 1
			skip_blanks(p)
			word := read_word(p, in_bt, depth)
			if feeds_shell(words^[:]) && len(word) > 0 {
				expanded := expand_braces(word, j)
				if len(expanded) == 1 {
					enqueue_text(j, expanded[0])
				} else if len(expanded) > 1 {
					sb := strings.builder_make(j.alloc)
					for w, idx in expanded {
						if idx > 0 {
							strings.write_byte(&sb, ' ')
						}
						strings.write_string(&sb, w)
					}
					enqueue_text(j, strings.to_string(sb))
				}
			}
			return
		}
		strip := false
		if p.pos < len(p.text) && p.text[p.pos] == '-' {
			strip = true
			p.pos += 1
		}
		skip_blanks(p)
		delim := read_word(p, in_bt, depth)
		script := feeds_shell(words^[:])
		append(&p.heredocs, Heredoc{strip = strip, script = script, delim = delim})
		return
	}
	p.pos += 1
	if p.pos < len(p.text) && p.text[p.pos] == '>' {
		p.pos += 1
		skip_blanks(p)
		if p.pos < len(p.text) && !is_redirect_end(p.text[p.pos]) {
			target := read_word(p, in_bt, depth)
			if len(target) > 0 {
				append_expanded(writes, target, j)
			}
		}
		return
	}
	if p.pos < len(p.text) && p.text[p.pos] == '&' {
		p.pos += 1
		_ = read_word(p, in_bt, depth)
		return
	}
	skip_blanks(p)
	if p.pos < len(p.text) && !is_redirect_end(p.text[p.pos]) {
		_ = read_word(p, in_bt, depth)
	}
}

handle_greater :: proc(p: ^Parser, words: ^[dynamic]string, writes: ^[dynamic]string, in_bt: bool, depth: int) {
	j := p.judge
	if p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '(' {
		p.pos += 2
		scan(p, .Paren, depth + 1)
		append(words, ">(...)")
		return
	}
	p.pos += 1
	if p.pos < len(p.text) {
		c := p.text[p.pos]
		if c == '>' || c == '|' {
			p.pos += 1
		}
	}
	if p.pos < len(p.text) && p.text[p.pos] == '&' {
		p.pos += 1
		if p.pos < len(p.text) && (is_digit(p.text[p.pos]) || p.text[p.pos] == '-') {
			_ = read_word(p, in_bt, depth)
			return
		}
		skip_blanks(p)
		if p.pos < len(p.text) && !is_redirect_end(p.text[p.pos]) {
			target := read_word(p, in_bt, depth)
			if len(target) > 0 {
				append_expanded(writes, target, j)
			}
		}
		return
	}
	skip_blanks(p)
	if p.pos < len(p.text) && !is_redirect_end(p.text[p.pos]) {
		target := read_word(p, in_bt, depth)
		if len(target) > 0 {
			append_expanded(writes, target, j)
		}
	}
}

Case_Phase :: enum u8 {
	Word,
	In,
	Pattern,
	List,
}

words_at_command_start :: proc(words: []string) -> bool {
	for w in words {
		if !is_shell_reserved_prefix(w) {
			return false
		}
	}
	return true
}

next_nonspace_is_rparen :: proc(p: ^Parser) -> bool {
	k := p.pos
	for k < len(p.text) && (p.text[k] == ' ' || p.text[k] == '\t') {
		k += 1
	}
	return k < len(p.text) && p.text[k] == ')'
}

// handle_scanned_word reads one word and feeds it to the case grammar:
// `case WORD in PATTERN) LIST ;; ... esac`. The case subject, `in` and the
// patterns are data and discarded; the LIST stays in words and is judged.
handle_scanned_word :: #force_inline proc(
	p: ^Parser,
	words: ^[dynamic]string,
	in_bt: bool,
	depth: int,
	cases: ^[MAX_NESTING]Case_Phase,
	case_depth: ^int,
) {
	j := p.judge
	start := p.pos
	word := read_word(p, in_bt, depth)
	if halted(j) {
		return
	}
	raw := p.text[start:p.pos]
	if case_depth^ > 0 {
		phase := cases[case_depth^ - 1]
		switch phase {
		case .Word:
			cases[case_depth^ - 1] = .In
			return
		case .In:
			if raw == "in" {
				cases[case_depth^ - 1] = .Pattern
			} else {
				j.parse_failed = true
			}
			return
		case .Pattern:
			if raw == "esac" && !next_nonspace_is_rparen(p) {
				case_depth^ -= 1
			}
			return
		case .List:
			if raw == "esac" && words_at_command_start(words^[:]) {
				case_depth^ -= 1
				return
			}
			if raw == "case" && words_at_command_start(words^[:]) {
				if case_depth^ >= MAX_NESTING {
					j.limit_hit = true
					return
				}
				clear(words)
				cases[case_depth^] = .Word
				case_depth^ += 1
				return
			}
		}
	} else if raw == "case" && words_at_command_start(words^[:]) {
		if case_depth^ >= MAX_NESTING {
			j.limit_hit = true
			return
		}
		clear(words)
		cases[case_depth^] = .Word
		case_depth^ += 1
		return
	}
	add_word(words, word, p)
}

scan :: proc(p: ^Parser, mode: Scan_Mode, depth: int) {
	j := p.judge
	if depth > MAX_NESTING {
		j.limit_hit = true
		return
	}
	words := make([dynamic]string, j.alloc)
	writes := make([dynamic]string, j.alloc)
	in_bt := mode == .Backtick
	group_depth := 0
	cases: [MAX_NESTING]Case_Phase
	case_depth := 0

	for p.pos < len(p.text) {
		if halted(j) {
			return
		}
		c := p.text[p.pos]
		// Inside a case pattern everything up to `)` is data.
		in_pattern := case_depth > 0 && cases[case_depth - 1] == .Pattern
		switch c {
		case ' ', '\t':
			p.pos += 1
		case '\n':
			p.pos += 1
			if in_pattern {
				continue
			}
			flush_command(j, &words, &writes)
			consume_heredocs(p)
		case ';':
			if in_pattern {
				p.pos += 1
				continue
			}
			if case_depth > 0 && cases[case_depth - 1] == .List &&
			   p.pos + 1 < len(p.text) &&
			   (p.text[p.pos + 1] == ';' || p.text[p.pos + 1] == '&') {
				p.pos += 2
				if p.text[p.pos - 1] == ';' && p.pos < len(p.text) && p.text[p.pos] == '&' {
					p.pos += 1
				}
				flush_command(j, &words, &writes)
				cases[case_depth - 1] = .Pattern
				continue
			}
			p.pos += 1
			flush_command(j, &words, &writes)
		case '|':
			p.pos += 1
			if in_pattern {
				continue
			}
			if p.pos < len(p.text) && p.text[p.pos] == '|' {
				p.pos += 1
			}
			flush_command(j, &words, &writes)
		case '&':
			if in_pattern {
				p.pos += 1
				continue
			}
			if p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '>' {
				p.pos += 2
				if p.pos < len(p.text) && p.text[p.pos] == '>' {
					p.pos += 1
				}
				skip_blanks(p)
				if p.pos < len(p.text) && !is_redirect_end(p.text[p.pos]) {
					target := read_word(p, in_bt, depth)
					if len(target) > 0 {
						append_expanded(&writes, target, j)
					}
				}
			} else {
				p.pos += 1
				if p.pos < len(p.text) && p.text[p.pos] == '&' {
					p.pos += 1
				}
				flush_command(j, &words, &writes)
			}
		case '(':
			if in_pattern {
				p.pos += 1
				continue
			}
			if p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '(' {
				flush_command(j, &words, &writes)
				p.pos += 2
				if !consume_arithmetic(p, 2, depth + 1) {
					return
				}
				continue
			}
			p.pos += 1
			flush_command(j, &words, &writes)
			group_depth += 1
		case ')':
			if in_pattern {
				cases[case_depth - 1] = .List
				p.pos += 1
				continue
			}
			p.pos += 1
			flush_command(j, &words, &writes)
			if group_depth > 0 {
				group_depth -= 1
			} else if mode == .Paren {
				return
			}
		case '<':
			if in_pattern {
				p.pos += 1
				continue
			}
			handle_less(p, &words, &writes, in_bt, depth)
		case '>':
			if in_pattern {
				p.pos += 1
				continue
			}
			handle_greater(p, &words, &writes, in_bt, depth)
		case '#':
			for p.pos < len(p.text) && p.text[p.pos] != '\n' {
				p.pos += 1
			}
		case '\\':
			if p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '\n' {
				p.pos += 2
			} else {
				handle_scanned_word(p, &words, in_bt, depth, &cases, &case_depth)
			}
		case '`':
			if in_bt {
				p.pos += 1
				flush_command(j, &words, &writes)
				return
			}
			handle_scanned_word(p, &words, in_bt, depth, &cases, &case_depth)
		case:
			handle_scanned_word(p, &words, in_bt, depth, &cases, &case_depth)
		}
	}
	if case_depth > 0 {
		j.parse_failed = true
		return
	}
	if mode == .Backtick || mode == .Paren {
		j.parse_failed = true
		return
	}
	flush_command(j, &words, &writes)
}
