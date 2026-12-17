// The rules: what a simple command runs, after wrappers, shells, git global
// options and full paths are read through, and what the write paths are.
package ravnix_command_guard

import "base:runtime"
import "core:strings"

basename :: proc(s: string) -> string {
	i := strings.last_index_byte(s, '/')
	if i < 0 {
		return s
	}
	return s[i + 1:]
}

is_digit :: proc(c: u8) -> bool {
	return c >= '0' && c <= '9'
}

is_all_digits :: proc(s: string) -> bool {
	if len(s) == 0 {
		return false
	}
	for i := 0; i < len(s); i += 1 {
		if !is_digit(s[i]) {
			return false
		}
	}
	return true
}

to_lower_byte :: proc(c: u8) -> u8 {
	if c >= 'A' && c <= 'Z' {
		return c + 32
	}
	return c
}

ascii_lower_eq :: proc(a, b: string) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i += 1 {
		if to_lower_byte(a[i]) != to_lower_byte(b[i]) {
			return false
		}
	}
	return true
}

starts_ignore_case :: proc(s, prefix: string) -> bool {
	if len(s) < len(prefix) {
		return false
	}
	for i := 0; i < len(prefix); i += 1 {
		if to_lower_byte(s[i]) != to_lower_byte(prefix[i]) {
			return false
		}
	}
	return true
}

contains_ignore_case :: proc(hay, needle: string) -> bool {
	if len(needle) == 0 {
		return true
	}
	if len(hay) < len(needle) {
		return false
	}
	for i := 0; i + len(needle) <= len(hay); i += 1 {
		match := true
		for k := 0; k < len(needle); k += 1 {
			if to_lower_byte(hay[i + k]) != to_lower_byte(needle[k]) {
				match = false
				break
			}
		}
		if match {
			return true
		}
	}
	return false
}

contains_char :: proc(s: string, c: u8) -> bool {
	for i := 0; i < len(s); i += 1 {
		if s[i] == c {
			return true
		}
	}
	return false
}

lowercase_clone :: proc(s: string, alloc: runtime.Allocator) -> string {
	b := strings.builder_make(alloc)
	for i := 0; i < len(s); i += 1 {
		strings.write_byte(&b, to_lower_byte(s[i]))
	}
	return strings.to_string(b)
}

set_alias :: proc(j: ^Judge, name, value: string) {
	key := lowercase_clone(name, j.alloc)
	for &a in j.aliases {
		if a.name == key {
			a.value = value
			return
		}
	}
	append(&j.aliases, Alias{name = key, value = value})
}

find_alias :: proc(j: ^Judge, name: string) -> (value: string, found: bool) {
	key := lowercase_clone(name, j.alloc)
	for k := len(j.aliases) - 1; k >= 0; k -= 1 {
		if j.aliases[k].name == key {
			return j.aliases[k].value, true
		}
	}
	return "", false
}

assignment_parts :: proc(word: string) -> (name, value: string, ok: bool) {
	eq := strings.index_byte(word, '=')
	if eq <= 0 {
		return "", "", false
	}
	name = word[:eq]
	c0 := name[0]
	if !(c0 == '_' || (c0 >= 'a' && c0 <= 'z') || (c0 >= 'A' && c0 <= 'Z')) {
		return "", "", false
	}
	for i := 1; i < len(name); i += 1 {
		c := name[i]
		if !(c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || is_digit(c)) {
			return "", "", false
		}
	}
	return name, word[eq + 1:], true
}

check_git_env_assignment :: proc(j: ^Judge, word: string) {
	name, value, ok := assignment_parts(word)
	if !ok {
		return
	}
	if name == "GIT_CONFIG_PARAMETERS" {
		if contains_ignore_case(value, "hookspath") || contains_ignore_case(value, "include") {
			set_deny(j, REASON_HOOKS_PATH)
		}
	} else if strings.has_prefix(name, "GIT_CONFIG_KEY_") {
		if ascii_lower_eq(value, "core.hookspath") || ascii_lower_eq(value, "include.path") ||
		   starts_ignore_case(value, "includeif.") {
			set_deny(j, REASON_HOOKS_PATH)
		}
	}
}

is_protected_path :: proc(path: string, home: string) -> bool {
	rest := ""
	ok := false
	if path == "~" {
		rest = ""
		ok = true
	} else if strings.has_prefix(path, "~/") {
		rest = path[2:]
		ok = true
	} else if path == "$HOME" {
		rest = ""
		ok = true
	} else if strings.has_prefix(path, "$HOME/") {
		rest = path[len("$HOME/"):]
		ok = true
	} else if path == "${HOME}" {
		rest = ""
		ok = true
	} else if strings.has_prefix(path, "${HOME}/") {
		rest = path[len("${HOME}/"):]
		ok = true
	} else if len(home) > 0 {
		h := home
		for len(h) > 1 && h[len(h) - 1] == '/' {
			h = h[:len(h) - 1]
		}
		if path == h {
			rest = ""
			ok = true
		} else if strings.has_prefix(path, h) && len(path) > len(h) && path[len(h)] == '/' {
			rest = path[len(h) + 1:]
			ok = true
		}
	}
	if !ok {
		return false
	}
	stack: [256]string
	n := 0
	i := 0
	for i < len(rest) {
		for i < len(rest) && rest[i] == '/' {
			i += 1
		}
		if i >= len(rest) {
			break
		}
		start := i
		for i < len(rest) && rest[i] != '/' {
			i += 1
		}
		seg := rest[start:i]
		if seg == "." {
			continue
		}
		if seg == ".." {
			if n > 0 {
				n -= 1
			}
			continue
		}
		if n < len(stack) {
			stack[n] = seg
			n += 1
		}
	}
	if n >= 1 && stack[0] == ".ssh" {
		return true
	}
	if n >= 1 && stack[0] == ".claude" {
		return true
	}
	if n >= 2 && stack[0] == ".gemini" && (stack[1] == "config" || stack[1] == "antigravity-cli") {
		return true
	}
	return false
}

judge_command :: proc(j: ^Judge, words: []string, writes: []string) {
	if j.kind == .Deny || j.parse_failed {
		return
	}
	for target in writes {
		if names_secret_file(target) {
			set_deny(j, REASON_SECRET)
			return
		}
		if is_protected_path(target, j.home) {
			set_deny(j, REASON_WRITE)
			return
		}
	}
	for w in words {
		if names_secret_file(w) {
			set_deny(j, REASON_SECRET)
			return
		}
	}
	judge_program(j, words, 0)
}

is_shell_reserved_prefix :: proc(w: string) -> bool {
	switch w {
	case "if", "then", "else", "elif", "fi", "case", "esac", "for", "select",
	     "while", "until", "do", "done", "in", "function", "coproc", "{", "}", "!":
		return true
	}
	return false
}

judge_program :: proc(j: ^Judge, words: []string, depth: int) {
	if j.kind == .Deny || j.parse_failed {
		return
	}
	if depth > MAX_WRAPPER_DEPTH {
		j.parse_failed = true
		return
	}
	idx := 0
	for idx < len(words) {
		if _, _, is_assign := assignment_parts(words[idx]); is_assign {
			check_git_env_assignment(j, words[idx])
			idx += 1
			continue
		}
		if is_shell_reserved_prefix(words[idx]) {
			idx += 1
			continue
		}
		break
	}
	if j.kind == .Deny {
		return
	}
	if idx >= len(words) {
		return
	}
	base := basename(words[idx])
	args := words[idx + 1:]
	if len(base) == 0 {
		return
	}

	switch base {
	case "sudo", "doas":
		set_deny(j, REASON_SUDO)
		return
	case "pkill", "killall":
		set_deny(j, REASON_KILL)
		return
	case "disko", "nixos-install", "wipefs", "sgdisk", "parted", "fdisk":
		set_deny(j, REASON_DISK)
		return
	}
	if strings.has_prefix(base, "mkfs") {
		set_deny(j, REASON_DISK)
		return
	}
	if base == "dd" {
		for a in args {
			if strings.has_prefix(a, "of=/dev/") {
				set_deny(j, REASON_DISK)
				return
			}
		}
		return
	}

	switch base {
	case "env":
		judge_env(j, args, depth)
		return
	case "timeout":
		judge_timeout(j, args, depth)
		return
	case "nice":
		judge_nice(j, args, depth)
		return
	case "nohup":
		judge_nohup(j, args, depth)
		return
	case "xargs":
		judge_xargs(j, args, depth)
		return
	case "command":
		judge_command_builtin(j, args, depth)
		return
	case "exec":
		judge_exec(j, args, depth)
		return
	case "time":
		judge_time(j, args, depth)
		return
	case "stdbuf":
		judge_stdbuf(j, args, depth)
		return
	case "setsid":
		judge_setsid(j, args, depth)
		return
	case "flock":
		judge_flock(j, args, depth)
		return
	case "su":
		judge_su(j, args)
		return
	case "script":
		judge_script(j, args)
		return
	case "nix-shell":
		judge_nix_shell(j, args)
		return
	case "bash", "sh", "zsh", "dash", "ksh", "mksh", "ash":
		judge_shell(j, args)
		return
	case "eval":
		judge_eval(j, args)
		return
	case "git":
		judge_git(j, args, depth)
		return
	case "rm":
		judge_rm(j, args)
		return
	case "tee":
		judge_tee(j, args)
		return
	case "cp", "mv", "install", "ln":
		judge_dest_writer(j, base, args)
		return
	case "sed":
		judge_sed(j, args)
		return
	}
	if strings.has_prefix(base, "git-") && len(base) > 4 {
		judge_git_sub(j, base[4:], args, depth)
		return
	}
}

judge_shell :: proc(j: ^Judge, args: []string) {
	want := false
	skip := false
	opts_ended := false
	for a in args {
		if skip {
			skip = false
			continue
		}
		if !opts_ended {
			if a == "--" {
				opts_ended = true
				continue
			}
			if a == "-o" || a == "+o" || a == "-O" || a == "+O" ||
			   a == "--rcfile" || a == "--init-file" {
				skip = true
				continue
			}
			if strings.has_prefix(a, "--") {
				continue
			}
			if len(a) > 1 && (a[0] == '-' || a[0] == '+') {
				if contains_char(a, 'c') {
					want = true
				}
				continue
			}
		}
		if want {
			enqueue_text(j, a)
		}
		return
	}
}

judge_eval :: proc(j: ^Judge, args: []string) {
	start := 0
	if len(args) > 0 && args[0] == "--" {
		start = 1
	}
	if start >= len(args) {
		return
	}
	b := strings.builder_make(j.alloc)
	for i := start; i < len(args); i += 1 {
		if i > start {
			strings.write_byte(&b, ' ')
		}
		strings.write_string(&b, args[i])
	}
	enqueue_text(j, strings.to_string(b))
}

judge_env :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "-" {
			i += 1
			continue
		}
		if a == "-u" || a == "--unset" || a == "-C" || a == "--chdir" {
			i += 2
			continue
		}
		if a == "-S" || a == "--split-string" {
			if i + 1 < len(args) {
				enqueue_text(j, args[i + 1])
			}
			i += 2
			continue
		}
		if strings.has_prefix(a, "--split-string=") {
			enqueue_text(j, a[len("--split-string="):])
			i += 1
			continue
		}
		if strings.has_prefix(a, "-S") && len(a) > 2 {
			enqueue_text(j, a[2:])
			i += 1
			continue
		}
		if strings.has_prefix(a, "--unset=") || strings.has_prefix(a, "--chdir=") ||
		   strings.has_prefix(a, "--block-signal") || strings.has_prefix(a, "--default-signal") ||
		   strings.has_prefix(a, "--ignore-signal") {
			i += 1
			continue
		}
		if (strings.has_prefix(a, "-u") || strings.has_prefix(a, "-C")) && len(a) > 2 {
			i += 1
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		break
	}
	for i < len(args) {
		_, _, is_assign := assignment_parts(args[i])
		if !is_assign {
			break
		}
		check_git_env_assignment(j, args[i])
		i += 1
	}
	if i < len(args) && args[i] == "--" {
		i += 1
	}
	if j.kind == .Deny {
		return
	}
	if i < len(args) {
		judge_program(j, args[i:], depth + 1)
	}
}

judge_timeout :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "-k" || a == "--kill-after" || a == "-s" || a == "--signal" {
			i += 2
			continue
		}
		if strings.has_prefix(a, "--kill-after=") || strings.has_prefix(a, "--signal=") ||
		   (strings.has_prefix(a, "-k") && len(a) > 2) ||
		   (strings.has_prefix(a, "-s") && len(a) > 2) {
			i += 1
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		break
	}
	if i >= len(args) {
		return
	}
	i += 1 // the duration
	if i < len(args) {
		judge_program(j, args[i:], depth + 1)
	}
}

judge_nice :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "-n" || a == "--adjustment" {
			i += 2
			continue
		}
		if strings.has_prefix(a, "--adjustment=") {
			i += 1
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		break
	}
	if i < len(args) {
		judge_program(j, args[i:], depth + 1)
	}
}

judge_nohup :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		break
	}
	if i < len(args) {
		judge_program(j, args[i:], depth + 1)
	}
}

judge_xargs :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "-a" || a == "--arg-file" || a == "-d" || a == "--delimiter" ||
		   a == "-I" || a == "--replace" || a == "-L" || a == "--max-lines" ||
		   a == "-n" || a == "--max-args" || a == "-P" || a == "--max-procs" ||
		   a == "-s" || a == "--max-chars" || a == "-E" || a == "--process-slot-var" {
			i += 2
			continue
		}
		if strings.has_prefix(a, "--") {
			i += 1
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		break
	}
	if i < len(args) {
		judge_program(j, args[i:], depth + 1)
	}
}

judge_command_builtin :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	query := false
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if len(a) > 1 && a[0] == '-' {
			for k := 1; k < len(a); k += 1 {
				if a[k] == 'v' || a[k] == 'V' {
					query = true
				}
			}
			i += 1
			continue
		}
		break
	}
	if query {
		return
	}
	if i < len(args) {
		judge_program(j, args[i:], depth + 1)
	}
}

judge_exec :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "-a" {
			i += 2
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		break
	}
	if i < len(args) {
		judge_program(j, args[i:], depth + 1)
	}
}

judge_time :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "-f" || a == "--format" || a == "-o" || a == "--output" {
			i += 2
			continue
		}
		if strings.has_prefix(a, "--format=") || strings.has_prefix(a, "--output=") {
			i += 1
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		break
	}
	if i < len(args) {
		judge_program(j, args[i:], depth + 1)
	}
}

judge_stdbuf :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "-i" || a == "-o" || a == "-e" {
			i += 2
			continue
		}
		if strings.has_prefix(a, "--input=") || strings.has_prefix(a, "--output=") ||
		   strings.has_prefix(a, "--error=") {
			i += 1
			continue
		}
		if (strings.has_prefix(a, "-i") || strings.has_prefix(a, "-o") || strings.has_prefix(a, "-e")) && len(a) > 2 {
			i += 1
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		break
	}
	if i < len(args) {
		judge_program(j, args[i:], depth + 1)
	}
}

judge_setsid :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		break
	}
	if i < len(args) {
		judge_program(j, args[i:], depth + 1)
	}
}

judge_flock :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	lock_seen := false
	for i < len(args) {
		a := args[i]
		if !lock_seen {
			if a == "--" {
				i += 1
				continue
			}
			if a == "-c" || a == "--command" {
				if i + 1 < len(args) {
					enqueue_text(j, args[i + 1])
				}
				i += 2
				continue
			}
			if strings.has_prefix(a, "--command=") {
				enqueue_text(j, a[len("--command="):])
				i += 1
				continue
			}
			if strings.has_prefix(a, "-c") && len(a) > 2 {
				enqueue_text(j, a[2:])
				i += 1
				continue
			}
			if a == "-w" || a == "--timeout" || a == "-E" || a == "--conflict-exit-code" {
				i += 2
				continue
			}
			if strings.has_prefix(a, "--") || (len(a) > 1 && a[0] == '-') {
				i += 1
				continue
			}
			lock_seen = true
			i += 1
			continue
		}
		if a == "-c" || a == "--command" {
			if i + 1 < len(args) {
				enqueue_text(j, args[i + 1])
			}
			i += 2
			continue
		}
		if strings.has_prefix(a, "--command=") {
			enqueue_text(j, a[len("--command="):])
			i += 1
			continue
		}
		if strings.has_prefix(a, "-c") && len(a) > 2 {
			enqueue_text(j, a[2:])
			i += 1
			continue
		}
		judge_program(j, args[i:], depth + 1)
		return
	}
}

judge_su :: proc(j: ^Judge, args: []string) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			continue
		}
		if a == "-c" || a == "--command" {
			if i + 1 < len(args) {
				enqueue_text(j, args[i + 1])
			}
			i += 2
			continue
		}
		if strings.has_prefix(a, "--command=") {
			enqueue_text(j, a[len("--command="):])
			i += 1
			continue
		}
		if strings.has_prefix(a, "-c") && len(a) > 2 {
			enqueue_text(j, a[2:])
			i += 1
			continue
		}
		if a == "-s" || a == "--shell" || a == "-g" || a == "-G" || a == "-w" ||
		   a == "--whitelist-environment" {
			i += 2
			continue
		}
		i += 1
	}
}

judge_script :: proc(j: ^Judge, args: []string) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			return
		}
		if a == "-c" || a == "--command" {
			if i + 1 < len(args) {
				enqueue_text(j, args[i + 1])
			}
			i += 2
			continue
		}
		if strings.has_prefix(a, "--command=") {
			enqueue_text(j, a[len("--command="):])
			i += 1
			continue
		}
		if strings.has_prefix(a, "-c") && len(a) > 2 {
			enqueue_text(j, a[2:])
			i += 1
			continue
		}
		i += 1
	}
}

judge_nix_shell :: proc(j: ^Judge, args: []string) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			return
		}
		if a == "--run" || a == "--command" {
			if i + 1 < len(args) {
				enqueue_text(j, args[i + 1])
			}
			i += 2
			continue
		}
		if strings.has_prefix(a, "--run=") {
			enqueue_text(j, a[len("--run="):])
			i += 1
			continue
		}
		if strings.has_prefix(a, "--command=") {
			enqueue_text(j, a[len("--command="):])
			i += 1
			continue
		}
		i += 1
	}
}

judge_rm :: proc(j: ^Judge, args: []string) {
	recursive := false
	force := false
	end_opts := false
	hidden_target := false
	for a in args {
		if !end_opts {
			if a == "--" {
				end_opts = true
				continue
			}
			if strings.has_prefix(a, "--") {
				if a == "--recursive" {
					recursive = true
				} else if a == "--force" {
					force = true
				}
				continue
			}
			if len(a) > 1 && a[0] == '-' {
				for k := 1; k < len(a); k += 1 {
					c := a[k]
					if c == 'r' || c == 'R' {
						recursive = true
					} else if c == 'f' {
						force = true
					}
				}
				continue
			}
		}
		if contains_hidden_marker(a) {
			hidden_target = true
		}
	}
	if recursive && force && hidden_target {
		set_deny(j, REASON_RM)
	}
}

contains_hidden_marker :: proc(s: string) -> bool {
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c == '$' || c == '`' || c == '*' || c == '?' || c == '[' {
			return true
		}
	}
	return false
}

judge_tee :: proc(j: ^Judge, args: []string) {
	end_opts := false
	for a in args {
		if !end_opts {
			if a == "--" {
				end_opts = true
				continue
			}
			if len(a) > 1 && a[0] == '-' {
				continue
			}
		}
		if is_protected_path(a, j.home) {
			set_deny(j, REASON_WRITE)
			return
		}
	}
}

judge_dest_writer :: proc(j: ^Judge, base: string, args: []string) {
	target_dir := ""
	positional_count := 0
	last_pos := ""
	install_dir_mode := false
	end_opts := false
	i := 0
	for i < len(args) {
		a := args[i]
		if !end_opts {
			if a == "--" {
				end_opts = true
				i += 1
				continue
			}
			if a == "-t" || a == "--target-directory" {
				if i + 1 < len(args) {
					target_dir = args[i + 1]
				}
				i += 2
				continue
			}
			if strings.has_prefix(a, "--target-directory=") {
				target_dir = a[len("--target-directory="):]
				i += 1
				continue
			}
			if strings.has_prefix(a, "-t") && len(a) > 2 {
				target_dir = a[2:]
				i += 1
				continue
			}
			if a == "-S" || a == "--suffix" || a == "-m" || a == "--mode" ||
			   a == "-o" || a == "--owner" || a == "-g" || a == "--group" {
				i += 2
				continue
			}
			if base == "install" && (a == "-d" || a == "--directory") {
				install_dir_mode = true
				i += 1
				continue
			}
			if len(a) > 1 && a[0] == '-' {
				i += 1
				continue
			}
		}
		positional_count += 1
		last_pos = a
		i += 1
	}
	if len(target_dir) > 0 && is_protected_path(target_dir, j.home) {
		set_deny(j, REASON_WRITE)
		return
	}
	if positional_count >= 2 || (base == "install" && install_dir_mode && positional_count >= 1) {
		if is_protected_path(last_pos, j.home) {
			set_deny(j, REASON_WRITE)
			return
		}
	}
}

judge_sed :: proc(j: ^Judge, args: []string) {
	in_place := false
	had_script_opt := false
	pos := make([dynamic]string, j.alloc)
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			for k := i + 1; k < len(args); k += 1 {
				append(&pos, args[k])
			}
			break
		}
		if a == "--in-place" || strings.has_prefix(a, "--in-place=") {
			in_place = true
			i += 1
			continue
		}
		if a == "--expression" || a == "--file" {
			had_script_opt = true
			i += 2
			continue
		}
		if strings.has_prefix(a, "--expression=") || strings.has_prefix(a, "--file=") {
			had_script_opt = true
			i += 1
			continue
		}
		if a == "--line-length" {
			i += 2
			continue
		}
		if strings.has_prefix(a, "--") {
			i += 1
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			cluster := a[1:]
			took_next := false
			for k := 0; k < len(cluster); k += 1 {
				c := cluster[k]
				if c == 'i' {
					in_place = true
					break
				}
				if c == 'e' || c == 'f' {
					had_script_opt = true
					if k + 1 == len(cluster) {
						took_next = true
					}
					break
				}
				if c == 'l' {
					if k + 1 == len(cluster) {
						took_next = true
					}
					break
				}
			}
			if took_next {
				i += 2
			} else {
				i += 1
			}
			continue
		}
		append(&pos, a)
		i += 1
	}
	if !in_place {
		return
	}
	start := 0
	if !had_script_opt {
		if len(pos) == 0 {
			return
		}
		start = 1
	}
	for k := start; k < len(pos); k += 1 {
		if is_protected_path(pos[k], j.home) {
			set_deny(j, REASON_WRITE)
			return
		}
	}
}

// ---------------------------------------------------------------------------
// git

is_no_verify_option :: proc(opt: string) -> bool {
	NO_VERIFY :: "--no-verify"
	if len(opt) < 9 || len(opt) > len(NO_VERIFY) {
		return false
	}
	return strings.has_prefix(NO_VERIFY, opt)
}

judge_git_setting :: proc(j: ^Judge, spec: string) {
	name := spec
	value := ""
	eq := strings.index_byte(spec, '=')
	if eq >= 0 {
		name = spec[:eq]
		value = spec[eq + 1:]
	}
	if ascii_lower_eq(name, "core.hookspath") || ascii_lower_eq(name, "include.path") ||
	   starts_ignore_case(name, "includeif.") {
		set_deny(j, REASON_HOOKS_PATH)
		return
	}
	if eq >= 0 && starts_ignore_case(name, "alias.") {
		set_alias(j, name[len("alias."):], value)
	}
}

judge_git_config_env :: proc(j: ^Judge, spec: string) {
	name := spec
	eq := strings.index_byte(spec, '=')
	if eq >= 0 {
		name = spec[:eq]
	}
	if ascii_lower_eq(name, "core.hookspath") || ascii_lower_eq(name, "include.path") ||
	   starts_ignore_case(name, "includeif.") {
		set_deny(j, REASON_HOOKS_PATH)
	}
}

judge_git :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	sub := ""
	rest_start := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			if i < len(args) {
				sub = args[i]
				rest_start = i + 1
			}
			break
		}
		if a == "-c" {
			if i + 1 < len(args) {
				judge_git_setting(j, args[i + 1])
			}
			i += 2
			if j.kind == .Deny {
				return
			}
			continue
		}
		if strings.has_prefix(a, "-c") && len(a) > 2 {
			judge_git_setting(j, a[2:])
			i += 1
			if j.kind == .Deny {
				return
			}
			continue
		}
		if a == "--config-env" {
			if i + 1 < len(args) {
				judge_git_config_env(j, args[i + 1])
			}
			i += 2
			if j.kind == .Deny {
				return
			}
			continue
		}
		if strings.has_prefix(a, "--config-env=") {
			judge_git_config_env(j, a[len("--config-env="):])
			i += 1
			if j.kind == .Deny {
				return
			}
			continue
		}
		if a == "-C" || a == "--git-dir" || a == "--work-tree" || a == "--namespace" ||
		   a == "--super-prefix" || a == "--attr-source" || a == "--list-cmds" {
			i += 2
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		sub = a
		rest_start = i + 1
		break
	}
	if j.kind == .Deny || len(sub) == 0 {
		return
	}
	judge_git_sub(j, sub, args[rest_start:], depth)
}

judge_git_sub :: proc(j: ^Judge, sub: string, rest: []string, depth: int) {
	if ascii_lower_eq(sub, "config") {
		judge_git_config(j, rest)
		return
	}
	if ascii_lower_eq(sub, "commit") {
		judge_git_commit(j, rest)
		return
	}
	if ascii_lower_eq(sub, "push") || ascii_lower_eq(sub, "merge") ||
	   ascii_lower_eq(sub, "pull") || ascii_lower_eq(sub, "am") ||
	   ascii_lower_eq(sub, "rebase") {
		judge_git_no_verify(j, rest)
		if j.kind == .Deny {
			return
		}
		if ascii_lower_eq(sub, "push") {
			if j.harness == "antigravity" {
				set_deny(j, REASON_PUSH_DENY)
			} else {
				set_ask(j, REASON_PUSH_ASK)
			}
		}
		return
	}
	value, found := find_alias(j, sub)
	if found {
		b := strings.builder_make(j.alloc)
		if len(value) > 0 && value[0] == '!' {
			strings.write_string(&b, value[1:])
		} else {
			strings.write_string(&b, "git ")
			strings.write_string(&b, value)
		}
		for a in rest {
			strings.write_byte(&b, ' ')
			strings.write_string(&b, a)
		}
		enqueue_text(j, strings.to_string(b))
	}
}

is_commit_long_arg :: proc(opt: string) -> bool {
	switch opt {
	case "--message", "--file", "--reuse-message", "--reedit-message", "--fixup",
	     "--squash", "--author", "--date", "--template", "--cleanup", "--trailer",
	     "--pathspec-from-file":
		return true
	}
	return false
}

judge_git_commit :: proc(j: ^Judge, args: []string) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			return
		}
		if strings.has_prefix(a, "--") {
			opt := a
			eq := strings.index_byte(a, '=')
			if eq >= 0 {
				opt = a[:eq]
			}
			if is_no_verify_option(opt) {
				set_deny(j, REASON_NO_VERIFY)
				return
			}
			if eq < 0 && is_commit_long_arg(opt) {
				i += 2
				continue
			}
			i += 1
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			cluster := a[1:]
			hit := false
			arg_char := byte(0)
			arg_pos := 0
			for k := 0; k < len(cluster); k += 1 {
				c := cluster[k]
				if c == 'n' {
					set_deny(j, REASON_NO_VERIFY)
					return
				}
				if c == 'm' || c == 'F' || c == 'C' || c == 'c' || c == 't' || c == 'u' || c == 'S' {
					hit = true
					arg_char = c
					arg_pos = k
					break
				}
			}
			if hit && (arg_char == 'm' || arg_char == 'F' || arg_char == 'C' ||
			   arg_char == 'c' || arg_char == 't') && arg_pos + 1 == len(cluster) {
				i += 2
				continue
			}
			i += 1
			continue
		}
		i += 1
	}
}

judge_git_no_verify :: proc(j: ^Judge, args: []string) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			return
		}
		if a == "-m" || a == "--message" || a == "-F" || a == "--file" ||
		   a == "-o" || a == "--push-option" || a == "-X" || a == "--strategy-option" ||
		   a == "-s" || a == "--strategy" {
			i += 2
			continue
		}
		if a == "-x" || a == "--exec" {
			if i + 1 < len(args) {
				enqueue_text(j, args[i + 1])
			}
			i += 2
			continue
		}
		if strings.has_prefix(a, "--exec=") {
			enqueue_text(j, a[len("--exec="):])
			i += 1
			continue
		}
		if strings.has_prefix(a, "--") {
			opt := a
			eq := strings.index_byte(a, '=')
			if eq >= 0 {
				opt = a[:eq]
			}
			if is_no_verify_option(opt) {
				set_deny(j, REASON_NO_VERIFY)
				return
			}
		}
		i += 1
	}
}

judge_git_config :: proc(j: ^Judge, args: []string) {
	action := ""
	pos := make([dynamic]string, j.alloc)
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			for k := i + 1; k < len(args); k += 1 {
				append(&pos, args[k])
			}
			break
		}
		if a == "--get" || a == "--get-all" || a == "--get-regexp" ||
		   a == "--get-urlmatch" || a == "--get-color" || a == "--get-colorbool" ||
		   a == "-l" || a == "--list" {
			action = "get"
			i += 1
			continue
		}
		if a == "--add" || a == "--replace-all" {
			action = "set"
			i += 1
			continue
		}
		if a == "--unset" || a == "--unset-all" {
			action = "unset"
			i += 1
			continue
		}
		if a == "--rename-section" || a == "--remove-section" {
			action = "section"
			i += 1
			continue
		}
		if a == "-e" || a == "--edit" {
			action = "edit"
			i += 1
			continue
		}
		if a == "-f" || a == "--file" || a == "--blob" || a == "--type" ||
		   a == "--default" || a == "--comment" || a == "--value" || a == "--url" {
			i += 2
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		if action == "" {
			if a == "list" || a == "get" {
				action = "get"
				i += 1
				continue
			}
			if a == "set" {
				action = "set"
				i += 1
				continue
			}
			if a == "unset" {
				action = "unset"
				i += 1
				continue
			}
			if a == "rename-section" || a == "remove-section" {
				action = "section"
				i += 1
				continue
			}
			if a == "edit" {
				action = "edit"
				i += 1
				continue
			}
		}
		for k := i; k < len(args); k += 1 {
			append(&pos, args[k])
		}
		break
	}
	if action == "edit" {
		set_deny(j, REASON_HOOKS_PATH)
		return
	}
	if action == "" {
		if len(pos) >= 2 {
			action = "set"
		} else {
			action = "get"
		}
	}
	if action == "get" {
		return
	}
	if action == "section" {
		for k := 0; k < len(pos) && k < 2; k += 1 {
			sec := pos[k]
			if ascii_lower_eq(sec, "core") || ascii_lower_eq(sec, "include") ||
			   starts_ignore_case(sec, "includeif.") {
				set_deny(j, REASON_HOOKS_PATH)
				return
			}
		}
		return
	}
	if len(pos) == 0 {
		return
	}
	name := pos[0]
	if ascii_lower_eq(name, "core.hookspath") {
		set_deny(j, REASON_HOOKS_PATH)
		return
	}
	if ascii_lower_eq(name, "include.path") || starts_ignore_case(name, "includeif.") {
		set_deny(j, REASON_HOOKS_PATH)
		return
	}
	if action == "set" && starts_ignore_case(name, "alias.") && len(pos) >= 2 {
		set_alias(j, name[len("alias."):], pos[1])
	}
}
