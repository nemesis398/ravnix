// The shell reader: the command line is split the way a POSIX shell does,
// with quote removal, escapes, comments, redirections, joins, command and
// process substitution, heredocs and here-strings. A simple command is
// judged as soon as its words end; nested command texts (substitutions, a
// shell's -c argument, eval, rebase --exec, aliases) go into the judge's
// queue and are read the same way.
package ravnix_command_guard

import "core:strings"

Scan_Mode :: enum {
	Top,
	Paren,
	Backtick,
}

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
	append(words, word)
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
		if is_word_special(c) {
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
		if j.parse_failed || j.kind == .Deny {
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
			if j.parse_failed || j.kind == .Deny {
				stop = true
			}
		case '`':
			if in_bt {
				stop = true
			} else {
				p.pos += 1
				scan(p, .Backtick, depth + 1)
				strings.write_string(&b, "`...`")
				if j.parse_failed || j.kind == .Deny {
					stop = true
				}
			}
		case '$':
			handle_dollar(p, &b, depth)
			if j.parse_failed || j.kind == .Deny {
				stop = true
			}
		case:
			strings.write_byte(&b, c)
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
		scan(p, .Paren, depth + 1)
		strings.write_string(b, "$(...)")
	} else if nx == '{' {
		start := p.pos
		p.pos += 2
		skip_braces(p)
		if !j.parse_failed {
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
			if j.parse_failed || j.kind == .Deny {
				return
			}
			continue
		}
		if c == '$' {
			handle_dollar(p, b, depth)
			if j.parse_failed || j.kind == .Deny {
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
			if p.pos + 1 < len(p.text) {
				nx := p.text[p.pos + 1]
				if nx == 'n' {
					strings.write_byte(b, '\n')
				} else if nx == 't' {
					strings.write_byte(b, '\t')
				} else if nx == 'r' {
					strings.write_byte(b, '\r')
				} else {
					strings.write_byte(b, nx)
				}
				p.pos += 2
			} else {
				p.pos += 1
			}
			continue
		}
		strings.write_byte(b, c)
		p.pos += 1
	}
	p.judge.parse_failed = true
}

feeds_shell :: proc(words: []string) -> bool {
	for w in words {
		if len(w) > 256 {
			continue
		}
		switch basename(w) {
		case "bash", "sh", "dash", "zsh", "ksh", "mksh", "ash":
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
		scan(p, .Paren, depth + 1)
		append(words, "<(...)")
		return
	}
	if p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '<' {
		p.pos += 2
		if p.pos < len(p.text) && p.text[p.pos] == '<' {
			p.pos += 1
			skip_blanks(p)
			word := read_word(p, in_bt, depth)
			if feeds_shell(words^[:]) && len(word) > 0 {
				enqueue_text(j, word)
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
				append(writes, target)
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
				append(writes, target)
			}
		}
		return
	}
	skip_blanks(p)
	if p.pos < len(p.text) && !is_redirect_end(p.text[p.pos]) {
		target := read_word(p, in_bt, depth)
		if len(target) > 0 {
			append(writes, target)
		}
	}
}

scan :: proc(p: ^Parser, mode: Scan_Mode, depth: int) {
	j := p.judge
	if depth > MAX_NESTING {
		j.parse_failed = true
		return
	}
	words := make([dynamic]string, j.alloc)
	writes := make([dynamic]string, j.alloc)
	in_bt := mode == .Backtick
	group_depth := 0

	for p.pos < len(p.text) {
		if j.parse_failed || j.kind == .Deny {
			return
		}
		c := p.text[p.pos]
		switch c {
		case ' ', '\t':
			p.pos += 1
		case '\n':
			p.pos += 1
			flush_command(j, &words, &writes)
			consume_heredocs(p)
		case ';':
			p.pos += 1
			flush_command(j, &words, &writes)
		case '|':
			p.pos += 1
			if p.pos < len(p.text) && p.text[p.pos] == '|' {
				p.pos += 1
			}
			flush_command(j, &words, &writes)
		case '&':
			if p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '>' {
				p.pos += 2
				if p.pos < len(p.text) && p.text[p.pos] == '>' {
					p.pos += 1
				}
				skip_blanks(p)
				if p.pos < len(p.text) && !is_redirect_end(p.text[p.pos]) {
					target := read_word(p, in_bt, depth)
					if len(target) > 0 {
						append(&writes, target)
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
			p.pos += 1
			flush_command(j, &words, &writes)
			group_depth += 1
		case ')':
			p.pos += 1
			flush_command(j, &words, &writes)
			if group_depth > 0 {
				group_depth -= 1
			} else if mode == .Paren {
				return
			}
		case '<':
			handle_less(p, &words, &writes, in_bt, depth)
		case '>':
			handle_greater(p, &words, &writes, in_bt, depth)
		case '#':
			for p.pos < len(p.text) && p.text[p.pos] != '\n' {
				p.pos += 1
			}
		case '\\':
			if p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '\n' {
				p.pos += 2
			} else {
				word := read_word(p, in_bt, depth)
				add_word(&words, word, p)
			}
		case '`':
			if in_bt {
				p.pos += 1
				flush_command(j, &words, &writes)
				return
			}
			word := read_word(p, in_bt, depth)
			add_word(&words, word, p)
		case:
			word := read_word(p, in_bt, depth)
			add_word(&words, word, p)
		}
	}
	if mode == .Backtick || mode == .Paren {
		j.parse_failed = true
		return
	}
	flush_command(j, &words, &writes)
}
