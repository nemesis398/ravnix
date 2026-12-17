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

PATH_STACK_MAX :: 256

// normalize_segments splits path on `/`, drops empty and `.` segments, and
// resolves `..` within the accumulated stack. With absolute set, `..` at the
// root is dropped; otherwise it is kept, since the working directory is
// unknown.
normalize_segments :: proc(
	path: string,
	absolute: bool,
	stack: ^[PATH_STACK_MAX]string,
	n: ^int,
) -> bool {
	i := 0
	for i < len(path) {
		for i < len(path) && path[i] == '/' {
			i += 1
		}
		if i >= len(path) {
			break
		}
		start := i
		for i < len(path) && path[i] != '/' {
			i += 1
		}
		seg := path[start:i]
		if seg == "." {
			continue
		}
		if seg == ".." {
			if n^ > 0 && stack[n^ - 1] != ".." {
				n^ -= 1
			} else if !absolute {
				if n^ >= len(stack) {
					return false
				}
				stack[n^] = seg
				n^ += 1
			}
			continue
		}
		if n^ >= len(stack) {
			return false
		}
		stack[n^] = seg
		n^ += 1
	}
	return true
}

protected_rest :: proc(rest: []string) -> bool {
	if len(rest) >= 1 && fnmatch_marked(rest[0], ".ssh") {
		return true
	}
	if len(rest) >= 1 && fnmatch_marked(rest[0], ".claude") {
		return true
	}
	if len(rest) >= 2 && fnmatch_marked(rest[0], ".gemini") &&
	   (fnmatch_marked(rest[1], "config") || fnmatch_marked(rest[1], "antigravity-cli")) {
		return true
	}
	if len(rest) == 1 && fnmatch_marked(rest[0], ".gitconfig") {
		return true
	}
	if len(rest) == 3 && fnmatch_marked(rest[0], ".config") &&
	   fnmatch_marked(rest[1], "git") && fnmatch_marked(rest[2], "config") {
		return true
	}
	return false
}

has_git_meta_path :: proc(comps: []string) -> bool {
	for i := 0; i < len(comps); i += 1 {
		if !fnmatch_marked(comps[i], ".git") {
			continue
		}
		if i + 1 >= len(comps) {
			continue
		}
		if fnmatch_marked(comps[i + 1], "hooks") {
			return true
		}
		if i + 2 == len(comps) && fnmatch_marked(comps[i + 1], "config") {
			return true
		}
	}
	return false
}

is_protected_path :: proc(path: string, home: string) -> bool {
	home_stack: [PATH_STACK_MAX]string
	home_n := 0
	if !normalize_segments(home, true, &home_stack, &home_n) {
		return true
	}
	// The home directory is always a home-relative base, even when it is
	// empty (then `~/.ssh` still resolves to `.ssh` at the root).
	stack: [PATH_STACK_MAX]string
	n := 0
	absolute := false
	home_relative := false
	rest := ""
	if path == "~" {
		home_relative = true
		rest = ""
	} else if strings.has_prefix(path, "~/") {
		home_relative = true
		rest = path[1:]
	} else if path == "$HOME" {
		home_relative = true
		rest = ""
	} else if strings.has_prefix(path, "$HOME/") {
		home_relative = true
		rest = path[len("$HOME"):]
	} else if path == "${HOME}" {
		home_relative = true
		rest = ""
	} else if strings.has_prefix(path, "${HOME}/") {
		home_relative = true
		rest = path[len("${HOME}"):]
	} else if len(path) > 0 && path[0] == '/' {
		absolute = true
		rest = path
	}
	if home_relative {
		for i := 0; i < home_n; i += 1 {
			stack[i] = home_stack[i]
		}
		n = home_n
		absolute = true
		if !normalize_segments(rest, true, &stack, &n) {
			return true
		}
	} else if absolute {
		if !normalize_segments(path, true, &stack, &n) {
			return true
		}
	} else {
		if len(rest) == 0 {
			rest = path
		}
		if !normalize_segments(rest, false, &stack, &n) {
			return true
		}
	}
	if absolute {
		under_home := n >= home_n
		if under_home {
			for i := 0; i < home_n; i += 1 {
				if !fnmatch_marked(stack[i], home_stack[i]) {
					under_home = false
					break
				}
			}
		}
		if under_home && protected_rest(stack[home_n:n]) {
			return true
		}
	}
	if has_git_meta_path(stack[:n]) {
		return true
	}
	return false
}

judge_command :: proc(j: ^Judge, words: []string, writes: []string) {
	if halted(j) {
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

// glob_command_reason matches a command name that holds an unquoted glob
// against the guarded command names and returns the reason of the match.
glob_command_reason :: proc(base: string) -> string {
	DIRECT :: [?]struct {
		name:   string,
		reason: string,
	}{
		{"sudo", REASON_SUDO},
		{"doas", REASON_SUDO},
		{"su", REASON_SUDO},
		{"pkexec", REASON_SUDO},
		{"run0", REASON_SUDO},
		{"sudoedit", REASON_SUDO},
		{"machinectl", REASON_SUDO},
		{"pkill", REASON_KILL},
		{"killall", REASON_KILL},
		{"disko", REASON_DISK},
		{"nixos-install", REASON_DISK},
		{"wipefs", REASON_DISK},
		{"sgdisk", REASON_DISK},
		{"parted", REASON_DISK},
		{"fdisk", REASON_DISK},
		{"dd", REASON_DISK},
		{"rm", REASON_RM},
		{"tee", REASON_WRITE},
		{"cp", REASON_WRITE},
		{"mv", REASON_WRITE},
		{"install", REASON_WRITE},
		{"ln", REASON_WRITE},
		{"sed", REASON_WRITE},
	}
	for d in DIRECT {
		if fnmatch_marked(base, d.name) {
			return d.reason
		}
	}
	if fnmatch_marked(base, "mkfs") || fnmatch_marked(base, "mkfs.ext4") {
		return REASON_DISK
	}
	GUARDED :: [?]string{
		"env", "timeout", "nice", "nohup", "xargs", "command", "exec", "time",
		"stdbuf", "setsid", "flock", "script", "nix-shell", "nix",
		"bash", "sh", "zsh", "dash", "ksh", "mksh", "ash", "eval", "git",
		"git-commit", "git-push", "git-merge", "git-pull", "git-am", "git-rebase",
		"git-config", "git-send-pack", "git-subtree", "builtin", "source", ".",
		"find", "direnv", "watch", "strace", "ltrace", "systemd-run", "trap",
		"jj",
	}
	for name in GUARDED {
		if fnmatch_marked(base, name) {
			return REASON_GLOB
		}
	}
	return ""
}

judge_program :: proc(j: ^Judge, words: []string, depth: int) {
	if halted(j) {
		return
	}
	if depth > MAX_WRAPPER_DEPTH {
		j.limit_hit = true
		return
	}
	idx := 0
	for idx < len(words) {
		if _, _, is_assign := assignment_parts(words[idx]); is_assign {
			check_git_env_assignment(j, words[idx])
			idx += 1
			continue
		}
		w := words[idx]
		if w == "function" {
			idx += 1
			if idx < len(words) {
				idx += 1
			}
			continue
		}
		if w == "coproc" {
			idx += 1
			if idx + 1 < len(words) && (words[idx + 1] == "{" || words[idx + 1] == "(") {
				idx += 1
			}
			continue
		}
		if is_shell_reserved_prefix(w) {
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
	if has_glob(base) {
		reason := glob_command_reason(base)
		if len(reason) > 0 {
			set_deny(j, reason)
			return
		}
	}

	switch base {
	case "sudo", "doas", "su", "pkexec", "run0", "sudoedit":
		set_deny(j, REASON_SUDO)
		return
	case "machinectl":
		judge_machinectl(j, args)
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
	case "export", "declare", "typeset", "readonly", "local":
		judge_export(j, args)
		return
	case "builtin":
		judge_builtin(j, args, depth)
		return
	case "source", ".":
		judge_source(j, args)
		return
	case "find":
		judge_find(j, args, depth)
		return
	case "script":
		judge_script(j, args)
		return
	case "nix-shell":
		judge_nix_shell(j, args)
		return
	case "nix":
		judge_nix(j, args, depth)
		return
	case "direnv":
		judge_direnv(j, args, depth)
		return
	case "watch":
		judge_watch(j, args, depth)
		return
	case "strace":
		judge_tracer(j, args, depth, false)
		return
	case "ltrace":
		judge_tracer(j, args, depth, true)
		return
	case "systemd-run":
		judge_systemd_run(j, args, depth)
		return
	case "trap":
		judge_trap(j, args)
		return
	case "jj":
		judge_jj(j, args)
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

judge_export :: proc(j: ^Judge, args: []string) {
	end_opts := false
	i := 0
	for i < len(args) {
		a := args[i]
		if !end_opts && a == "--" {
			end_opts = true
			i += 1
			continue
		}
		if !end_opts && len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		check_git_env_assignment(j, a)
		if j.kind == .Deny {
			return
		}
		i += 1
	}
}

judge_builtin :: proc(j: ^Judge, args: []string, depth: int) {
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

procsub_inner :: proc(word: string) -> (string, bool) {
	if len(word) >= 2 && word[0] == PROCSUB_OPEN && word[len(word) - 1] == PROCSUB_CLOSE {
		return word[1:len(word) - 1], true
	}
	return "", false
}

// script_after_first_word approximates what a literal-output command such as
// echo or printf writes: its arguments with quoting removed. The result is
// judged as a possible script read by source or `.`.
script_after_first_word :: proc(inner: string, alloc: runtime.Allocator) -> string {
	i := 0
	for i < len(inner) && (inner[i] == ' ' || inner[i] == '\t') {
		i += 1
	}
	for i < len(inner) {
		c := inner[i]
		if c == ' ' || c == '\t' {
			break
		}
		if c == '\\' && i + 1 < len(inner) {
			i += 2
			continue
		}
		if c == '\'' {
			i += 1
			for i < len(inner) && inner[i] != '\'' {
				i += 1
			}
			if i < len(inner) {
				i += 1
			}
			continue
		}
		if c == '"' {
			i += 1
			for i < len(inner) {
				if inner[i] == '\\' && i + 1 < len(inner) {
					i += 2
					continue
				}
				if inner[i] == '"' {
					i += 1
					break
				}
				i += 1
			}
			continue
		}
		i += 1
	}
	for i < len(inner) && (inner[i] == ' ' || inner[i] == '\t') {
		i += 1
	}
	rest := inner[i:]
	b := strings.builder_make(alloc)
	for k := 0; k < len(rest); k += 1 {
		c := rest[k]
		if c == '\'' || c == '"' || c == '\\' {
			continue
		}
		strings.write_byte(&b, c)
	}
	return strings.to_string(b)
}

judge_source :: proc(j: ^Judge, args: []string) {
	for a in args {
		inner, ok := procsub_inner(a)
		if !ok {
			continue
		}
		enqueue_text(j, inner)
		if halted(j) {
			return
		}
		script := script_after_first_word(inner, j.alloc)
		if len(script) > 0 {
			enqueue_text(j, script)
		}
		if halted(j) {
			return
		}
	}
}

judge_find :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "-exec" || a == "-execdir" || a == "-ok" || a == "-okdir" {
			start := i + 1
			end := start
			for end < len(args) && args[end] != ";" && args[end] != "+" {
				end += 1
			}
			if end > start {
				judge_program(j, args[start:end], depth + 1)
				if halted(j) {
					return
				}
			}
			i = end + 1
			continue
		}
		i += 1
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
		if strings.has_prefix(a, "--") {
			i += 1
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			k := 1
			consumed_next := false
			known := true
			for k < len(a) {
				switch a[k] {
				case 'i', '0', 'v':
					k += 1
				case 'S':
					rest := a[k + 1:]
					if len(rest) > 0 {
						enqueue_text(j, rest)
					} else if i + 1 < len(args) {
						enqueue_text(j, args[i + 1])
						consumed_next = true
					}
					k = len(a)
				case 'u', 'C':
					if k + 1 == len(a) {
						consumed_next = true
					}
					k = len(a)
				case:
					known = false
					k = len(a)
				}
			}
			if known {
				i += 2 if consumed_next else 1
				continue
			}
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

judge_machinectl :: proc(j: ^Judge, args: []string) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "-H" || a == "--host" || a == "-M" || a == "--machine" ||
		   a == "-p" || a == "--property" || a == "--signal" {
			i += 2
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		break
	}
	if i < len(args) && args[i] == "shell" {
		set_deny(j, REASON_SUDO)
	}
}

judge_nix :: proc(j: ^Judge, args: []string, depth: int) {
	if len(args) == 0 {
		return
	}
	switch args[0] {
	case "develop", "shell":
		judge_nix_command(j, args[1:], depth)
	case "run":
		judge_nix_run(j, args[1:], depth)
	}
}

nix_skip_option_values :: proc(a: string) -> int {
	switch a {
	case "--arg", "--argstr", "--override-input", "--option":
		return 3
	case "--apply", "-I", "--include", "--expr", "--file", "-f",
	     "--inputs-from", "--max-jobs", "--builders", "--store",
	     "--output-lock-file":
		return 2
	}
	return 0
}

judge_nix_command :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			return
		}
		if a == "-c" || a == "--command" {
			if i + 1 < len(args) {
				judge_program(j, args[i + 1:], depth + 1)
			}
			return
		}
		if strings.has_prefix(a, "--command=") {
			enqueue_text(j, a[len("--command="):])
			return
		}
		if skip := nix_skip_option_values(a); skip > 0 {
			i += skip
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		i += 1
	}
}

nix_installable_program :: proc(installable: string) -> string {
	hash := strings.last_index_byte(installable, '#')
	if hash < 0 {
		return ""
	}
	attr := installable[hash + 1:]
	if len(attr) == 0 {
		return ""
	}
	dot := strings.last_index_byte(attr, '.')
	if dot >= 0 {
		attr = attr[dot + 1:]
	}
	return attr
}

judge_nix_run :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if skip := nix_skip_option_values(a); skip > 0 {
			i += skip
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
	installable := args[i]
	i += 1
	rest := args[i:]
	if len(rest) > 0 && rest[0] == "--" {
		rest = rest[1:]
	}
	program := nix_installable_program(installable)
	if len(program) == 0 {
		return
	}
	words := make([dynamic]string, j.alloc)
	append(&words, program)
	for a in rest {
		append(&words, a)
	}
	judge_program(j, words[:], depth + 1)
}

judge_direnv :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "exec" {
			i += 1
			for i < len(args) && len(args[i]) > 1 && args[i][0] == '-' {
				if args[i] == "--" {
					i += 1
					break
				}
				i += 1
			}
			if i < len(args) {
				i += 1 // the DIR
			}
			if i < len(args) {
				judge_program(j, args[i:], depth + 1)
			}
			return
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		return
	}
}

judge_watch :: proc(j: ^Judge, args: []string, depth: int) {
	i := 0
	exec_mode := false
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "-x" || a == "--exec" {
			exec_mode = true
			i += 1
			continue
		}
		if a == "-n" || a == "--interval" || a == "-q" || a == "--equexit" {
			i += 2
			continue
		}
		if strings.has_prefix(a, "--interval=") || strings.has_prefix(a, "--equexit=") ||
		   (strings.has_prefix(a, "-n") && len(a) > 2) {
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
	if exec_mode {
		judge_program(j, args[i:], depth + 1)
		return
	}
	b := strings.builder_make(j.alloc)
	for a, k in args[i:] {
		if k > 0 {
			strings.write_byte(&b, ' ')
		}
		strings.write_string(&b, a)
	}
	enqueue_text(j, strings.to_string(b))
}

tracer_short_takes_value :: proc(a: string, is_ltrace: bool) -> bool {
	if is_ltrace {
		switch a {
		case "-e", "-o", "-p", "-s", "-n", "-u", "-a", "-F", "-D", "-l":
			return true
		}
	} else {
		switch a {
		case "-e", "-o", "-p", "-s", "-a", "-P", "-u", "-I", "-E", "-U", "-X", "-b":
			return true
		}
	}
	return false
}

tracer_long_takes_value :: proc(a: string, is_ltrace: bool) -> bool {
	if is_ltrace {
		switch a {
		case "--expr", "--output", "--export":
			return true
		}
	} else {
		switch a {
		case "--trace", "--output", "--attach", "--string-limit", "--columns",
		     "--user", "--interruptible", "--env", "--decode-fds", "--syscall-times",
		     "--sortby", "--status", "--read", "--write", "--signal", "--abi":
			return true
		}
	}
	return false
}

judge_tracer :: proc(j: ^Judge, args: []string, depth: int, is_ltrace: bool) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if strings.has_prefix(a, "--") {
			if strings.index_byte(a, '=') < 0 && tracer_long_takes_value(a, is_ltrace) {
				i += 2
				continue
			}
			i += 1
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			if tracer_short_takes_value(a, is_ltrace) {
				i += 2
			} else {
				i += 1
			}
			continue
		}
		break
	}
	if i < len(args) {
		judge_program(j, args[i:], depth + 1)
	}
}

judge_systemd_run :: proc(j: ^Judge, args: []string, depth: int) {
	VALUE_LONG :: [?]string{
		"--property", "--setenv", "--unit", "--machine", "--host", "--description",
		"--slice", "--service-type", "--uid", "--gid", "--working-directory", "--nice",
		"--timer-property", "--path-property", "--socket-property", "--on-active",
		"--on-boot", "--on-startup", "--on-unit-active", "--on-unit-inactive",
		"--on-calendar", "--on-timezone", "--random-delay", "--triggered-by",
		"--extra-services",
	}
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "-p" || a == "-E" || a == "-u" || a == "-M" || a == "-H" {
			i += 2
			continue
		}
		if strings.has_prefix(a, "--") {
			eq := strings.index_byte(a, '=')
			if eq < 0 {
				takes := false
				for o in VALUE_LONG {
					if a == o {
						takes = true
						break
					}
				}
				if takes {
					i += 2
					continue
				}
			}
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

judge_trap :: proc(j: ^Judge, args: []string) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "-l" || a == "-p" || a == "-lp" || a == "-pl" {
			i += 1
			continue
		}
		break
	}
	if i >= len(args) {
		return
	}
	arg := args[i]
	if len(arg) == 0 || arg == "-" {
		return
	}
	enqueue_text(j, arg)
}

judge_jj :: proc(j: ^Judge, args: []string) {
	first, second := "", ""
	got := 0
	i := 0
	for i < len(args) && got < 2 {
		a := args[i]
		if a == "--" {
			i += 1
			for i < len(args) && got < 2 {
				if got == 0 {
					first = args[i]
				} else {
					second = args[i]
				}
				got += 1
				i += 1
			}
			break
		}
		if a == "-R" || a == "--repository" || a == "--config-toml" || a == "-C" || a == "--cwd" {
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
		if got == 0 {
			first = a
		} else {
			second = a
		}
		got += 1
		i += 1
	}
	if first == "git" && second == "push" {
		set_push_decision(j)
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
		if c == MARK_ESC {
			i += 1
			continue
		}
		if c == '$' || c == '`' || c == '*' || c == '?' || c == '[' ||
		   c == MARK_STAR || c == MARK_QMARK || c == MARK_LBRACK {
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

stripped_basename :: proc(path: string) -> string {
	end := len(path)
	for end > 0 && path[end - 1] == '/' {
		end -= 1
	}
	if end == 0 {
		return ""
	}
	return basename(path[:end])
}

judge_dest_writer :: proc(j: ^Judge, base: string, args: []string) {
	target_dir := ""
	install_dir_mode := false
	end_opts := false
	pos := make([dynamic]string, j.alloc)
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
		append(&pos, a)
		i += 1
	}
	if len(target_dir) > 0 && is_protected_path(target_dir, j.home) {
		set_deny(j, REASON_WRITE)
		return
	}
	if base == "install" && install_dir_mode {
		for p in pos {
			if is_protected_path(p, j.home) {
				set_deny(j, REASON_WRITE)
				return
			}
		}
	}
	if len(target_dir) > 0 {
		// With -t, every positional is a source written below the target.
		for p in pos {
			if base == "mv" || base == "ln" {
				if is_protected_path(p, j.home) {
					set_deny(j, REASON_WRITE)
					return
				}
			}
			check_written_below(j, target_dir, p)
			if j.kind == .Deny {
				return
			}
		}
		return
	}
	if len(pos) == 0 {
		return
	}
	if base == "install" && install_dir_mode {
		return
	}
	if len(pos) == 1 {
		if is_protected_path(pos[0], j.home) && (base == "mv" || base == "ln") {
			set_deny(j, REASON_WRITE)
			return
		}
		return
	}
	sources := pos[:len(pos) - 1]
	dest := pos[len(pos) - 1]
	if is_protected_path(dest, j.home) {
		set_deny(j, REASON_WRITE)
		return
	}
	for src in sources {
		if (base == "mv" || base == "ln") && is_protected_path(src, j.home) {
			set_deny(j, REASON_WRITE)
			return
		}
		check_written_below(j, dest, src)
		if j.kind == .Deny {
			return
		}
	}
}

// check_written_below checks dest/basename(src), the path a copy, link or
// move creates when dest is a directory.
check_written_below :: proc(j: ^Judge, dest, src: string) {
	name := stripped_basename(src)
	if len(name) == 0 {
		return
	}
	b := strings.builder_make(j.alloc)
	strings.write_string(&b, dest)
	if len(dest) == 0 || dest[len(dest) - 1] != '/' {
		strings.write_byte(&b, '/')
	}
	strings.write_string(&b, name)
	combined := strings.to_string(b)
	if names_secret_file(combined) {
		set_deny(j, REASON_SECRET)
		return
	}
	if is_protected_path(combined, j.home) {
		set_deny(j, REASON_WRITE)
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

set_push_decision :: proc(j: ^Judge) {
	if j.harness == "antigravity" {
		set_deny(j, REASON_PUSH_DENY)
	} else {
		set_ask(j, REASON_PUSH_ASK)
	}
}

is_git_command_key :: proc(name: string) -> bool {
	return ascii_lower_eq(name, "core.fsmonitor") || ascii_lower_eq(name, "core.sshcommand") ||
		ascii_lower_eq(name, "core.editor") || ascii_lower_eq(name, "core.pager") ||
		ascii_lower_eq(name, "sequence.editor") || ascii_lower_eq(name, "diff.external")
}

judge_git_command_value :: proc(j: ^Judge, name, value: string) {
	if ascii_lower_eq(name, "credential.helper") {
		if strings.has_prefix(value, "!") {
			enqueue_text(j, value[1:])
		}
		return
	}
	if is_git_command_key(name) && len(value) > 0 {
		enqueue_text(j, value)
	}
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
	if ascii_lower_eq(name, "help.autocorrect") {
		enabled := true
		if eq >= 0 {
			v := lowercase_clone(value, j.alloc)
			if v == "false" || v == "no" || v == "off" || v == "0" {
				enabled = false
			}
		}
		if enabled {
			set_push_decision(j)
		}
	}
	if eq >= 0 {
		if starts_ignore_case(name, "alias.") {
			set_alias(j, name[len("alias."):], value)
			if strings.has_prefix(value, "!") {
				enqueue_text(j, value[1:])
			}
		} else {
			judge_git_command_value(j, name, value)
		}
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
			set_push_decision(j)
		}
		return
	}
	if ascii_lower_eq(sub, "send-pack") {
		judge_git_no_verify(j, rest)
		if j.kind == .Deny {
			return
		}
		set_push_decision(j)
		return
	}
	if ascii_lower_eq(sub, "subtree") {
		judge_git_subtree(j, rest)
		return
	}
	if ascii_lower_eq(sub, "submodule") {
		judge_git_submodule(j, rest)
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

judge_git_subtree :: proc(j: ^Judge, args: []string) {
	i := 0
	for i < len(args) {
		a := args[i]
		if a == "--" {
			i += 1
			break
		}
		if a == "--prefix" || a == "-P" || a == "--onto" || a == "--message" ||
		   a == "-m" || a == "--branch" || a == "-b" {
			i += 2
			continue
		}
		if len(a) > 1 && a[0] == '-' {
			i += 1
			continue
		}
		break
	}
	if i < len(args) && ascii_lower_eq(args[i], "push") {
		rest := args[i + 1:]
		judge_git_no_verify(j, rest)
		if j.kind == .Deny {
			return
		}
		set_push_decision(j)
	}
}

judge_git_submodule :: proc(j: ^Judge, args: []string) {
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
	if i >= len(args) || !ascii_lower_eq(args[i], "foreach") {
		return
	}
	i += 1
	command := make([dynamic]string, j.alloc)
	for i < len(args) {
		a := args[i]
		if len(command) == 0 && (a == "--recursive" || a == "--quiet" || a == "-q" || a == "--") {
			i += 1
			continue
		}
		append(&command, a)
		i += 1
	}
	if len(command) > 0 {
		b := strings.builder_make(j.alloc)
		for w, idx in command {
			if idx > 0 {
				strings.write_byte(&b, ' ')
			}
			strings.write_string(&b, w)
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
		if strings.has_prefix(a, "-x") && len(a) > 2 {
			enqueue_text(j, a[2:])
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
	if action == "set" && len(pos) >= 2 {
		if starts_ignore_case(name, "alias.") {
			set_alias(j, name[len("alias."):], pos[1])
			if strings.has_prefix(pos[1], "!") {
				enqueue_text(j, pos[1][1:])
			}
		} else {
			judge_git_command_value(j, name, pos[1])
		}
	}
}

// ---------------------------------------------------------------------------
// Word expansion markers and glob matching

MARK_ESC    :: u8(0x01)
MARK_STAR   :: u8(0x02)
MARK_QMARK  :: u8(0x03)
MARK_LBRACK :: u8(0x04)
MARK_LBRACE :: u8(0x05)
MARK_RBRACE :: u8(0x06)
MARK_COMMA  :: u8(0x07)

is_marker_byte :: proc(c: u8) -> bool {
	return c == MARK_ESC || c == MARK_STAR || c == MARK_QMARK || c == MARK_LBRACK ||
		c == MARK_LBRACE || c == MARK_RBRACE || c == MARK_COMMA
}

is_expand_char :: proc(c: u8) -> bool {
	return c == '*' || c == '?' || c == '[' || c == '{' || c == '}' || c == ','
}

// write_unquoted writes a character read outside quotes: the shell's glob
// and brace metacharacters become markers.
write_unquoted :: proc(b: ^strings.Builder, c: u8) {
	switch c {
	case '*':
		strings.write_byte(b, MARK_STAR)
	case '?':
		strings.write_byte(b, MARK_QMARK)
	case '[':
		strings.write_byte(b, MARK_LBRACK)
	case '{':
		strings.write_byte(b, MARK_LBRACE)
	case '}':
		strings.write_byte(b, MARK_RBRACE)
	case ',':
		strings.write_byte(b, MARK_COMMA)
	case:
		if is_marker_byte(c) {
			strings.write_byte(b, MARK_ESC)
		}
		strings.write_byte(b, c)
	}
}

has_glob :: proc(s: string) -> bool {
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c == MARK_ESC {
			i += 1
			continue
		}
		if c == MARK_STAR || c == MARK_QMARK || c == MARK_LBRACK {
			return true
		}
	}
	return false
}

// match_class matches a bracket expression at pattern[pi^], which points to
// MARK_LBRACK, against ch. It advances pi past the closing `]`.
match_class :: proc(pattern: string, pi: ^int, ch: u8) -> bool {
	start := pi^
	j := start + 1
	negate := false
	if j < len(pattern) && (pattern[j] == '!' || pattern[j] == '^') {
		negate = true
		j += 1
	}
	matched := false
	first := true
	for j < len(pattern) {
		c := pattern[j]
		if c == ']' && !first {
			j += 1
			pi^ = j
			return matched != negate
		}
		first = false
		if c == MARK_ESC && j + 1 < len(pattern) {
			c = pattern[j + 1]
			j += 2
		} else if c == MARK_QMARK || c == MARK_STAR || c == MARK_LBRACK {
			c = '?'
			if pattern[j] == MARK_STAR {
				c = '*'
			} else if pattern[j] == MARK_LBRACK {
				c = '['
			}
			j += 1
		} else {
			j += 1
		}
		if j + 1 < len(pattern) && pattern[j] == '-' && pattern[j + 1] != ']' {
			hi := pattern[j + 1]
			j += 2
			if ch >= c && ch <= hi {
				matched = true
			}
		} else if ch == c {
			matched = true
		}
	}
	// No closing bracket: the `[` is a literal.
	pi^ = start + 1
	return ch == '['
}

// fnmatch_marked matches a marked pattern against plain text.
fnmatch_marked :: proc(pattern: string, text: string) -> bool {
	pi := 0
	ti := 0
	star_pi := -1
	star_ti := 0
	for ti < len(text) {
		if pi < len(pattern) {
			c := pattern[pi]
			if c == MARK_STAR {
				star_pi = pi
				pi += 1
				star_ti = ti
				continue
			}
			if c == MARK_QMARK {
				pi += 1
				ti += 1
				continue
			}
			if c == MARK_LBRACK {
				if match_class(pattern, &pi, text[ti]) {
					ti += 1
					continue
				}
			} else {
				pc := c
				step := 1
				if c == MARK_ESC && pi + 1 < len(pattern) {
					pc = pattern[pi + 1]
					step = 2
				}
				if pc == text[ti] {
					pi += step
					ti += 1
					continue
				}
			}
		}
		if star_pi >= 0 {
			pi = star_pi + 1
			star_ti += 1
			ti = star_ti
			continue
		}
		return false
	}
	for pi < len(pattern) {
		if pattern[pi] == MARK_STAR {
			pi += 1
		} else {
			return false
		}
	}
	return true
}

// split_components splits a marked path into its non-empty components.
split_components :: proc(path: string, alloc: runtime.Allocator) -> [dynamic]string {
	parts := make([dynamic]string, alloc)
	start := 0
	for i := 0; i <= len(path); i += 1 {
		if i == len(path) || path[i] == '/' {
			if i > start {
				append(&parts, path[start:i])
			}
			start = i + 1
		}
	}
	return parts
}
