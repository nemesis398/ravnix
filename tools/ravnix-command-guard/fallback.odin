// The fail-safe of a line the guard cannot parse: deny when the text, with
// its quotes and backslashes removed, mentions one of the rule words, else
// allow. Removing the quoting first keeps a split word such as s'u'do from
// steering the fallback past the rule while it still denies a broken line
// that names a guarded command.
package ravnix_command_guard

import "base:runtime"
import "core:strings"

is_word_char :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
		(c >= '0' && c <= '9') || c == '_'
}

contains_word :: proc(hay: string, word: string) -> bool {
	if len(word) == 0 || len(hay) < len(word) {
		return false
	}
	for i := 0; i + len(word) <= len(hay); i += 1 {
		if !strings.has_prefix(hay[i:], word) {
			continue
		}
		before_ok := i == 0 || !is_word_char(hay[i - 1])
		after_ok := i + len(word) == len(hay) || !is_word_char(hay[i + len(word)])
		if before_ok && after_ok {
			return true
		}
	}
	return false
}

component_has_literal :: proc(comp: string) -> bool {
	for i := 0; i < len(comp); i += 1 {
		c := comp[i]
		if c == MARK_ESC {
			return true
		}
		if c == MARK_STAR || c == MARK_QMARK || c == MARK_LBRACK || c == ']' {
			continue
		}
		return true
	}
	return false
}

path_matches_secret :: proc(pattern: string, secret: string) -> bool {
	pat_parts := split_components(pattern, context.temp_allocator)
	sec_parts := split_components(secret, context.temp_allocator)
	if len(pat_parts) < len(sec_parts) || len(sec_parts) == 0 {
		return false
	}
	offset := len(pat_parts) - len(sec_parts)
	any_literal := false
	for i := 0; i < len(sec_parts); i += 1 {
		if !fnmatch_marked(pat_parts[offset + i], sec_parts[i]) {
			return false
		}
		if component_has_literal(pat_parts[offset + i]) {
			any_literal = true
		}
	}
	if len(sec_parts) == 1 {
		return component_has_literal(pat_parts[offset])
	}
	return any_literal
}

names_secret_file :: proc(text: string) -> bool {
	if strings.contains(text, "jetski_state.pbtxt") ||
	   strings.contains(text, ".gemini/config/config.json") {
		return true
	}
	if has_glob(text) {
		return path_matches_secret(text, "jetski_state.pbtxt") ||
			path_matches_secret(text, ".gemini/config/config.json")
	}
	return false
}

strip_quotes_and_backslashes :: proc(raw: string, alloc: runtime.Allocator) -> string {
	b := strings.builder_make(alloc)
	for i := 0; i < len(raw); i += 1 {
		c := raw[i]
		if c == '\'' || c == '"' || c == '\\' {
			continue
		}
		strings.write_byte(&b, c)
	}
	return strings.to_string(b)
}

raw_mentions_rule :: proc(clean: string) -> bool {
	if strings.contains(clean, "--no-ver") {
		return true
	}
	if contains_ignore_case(clean, "hookspath") {
		return true
	}
	if names_secret_file(clean) {
		return true
	}
	if strings.contains(clean, "/.ssh") || strings.contains(clean, "/.claude") ||
	   strings.contains(clean, "/.gemini/config") ||
	   strings.contains(clean, "/.gemini/antigravity-cli") {
		return true
	}
	if strings.contains(clean, "of=/dev/") {
		return true
	}
	if strings.contains(clean, "GIT_CONFIG_") {
		return true
	}
	RULE_WORDS :: [?]string{
		"sudo", "doas", "su", "pkexec", "run0", "sudoedit", "machinectl",
		"pkill", "killall",
		"disko", "nixos-install", "mkfs", "wipefs", "sgdisk", "parted", "fdisk", "dd",
		"rm", "tee", "cp", "mv", "install", "ln", "sed", "git",
		"nix", "nix-shell", "direnv", "watch", "strace", "ltrace", "systemd-run",
		"trap", "jj",
	}
	for w in RULE_WORDS {
		if contains_word(clean, w) {
			return true
		}
	}
	return false
}
