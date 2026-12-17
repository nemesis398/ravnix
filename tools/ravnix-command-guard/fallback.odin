// The fail-safe of a line the guard cannot parse: deny when the raw text
// mentions one of the rule words, else allow. It is deliberately generous
// about what counts as a mention, so a broken guard never lets a guarded
// command through and never locks the agent out of everything else.
package ravnix_command_guard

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

names_secret_file :: proc(text: string) -> bool {
	return strings.contains(text, "jetski_state.pbtxt") ||
		strings.contains(text, ".gemini/config/config.json")
}

raw_mentions_rule :: proc(raw: string) -> bool {
	if strings.contains(raw, "--no-ver") {
		return true
	}
	if contains_ignore_case(raw, "hookspath") {
		return true
	}
	if names_secret_file(raw) {
		return true
	}
	if strings.contains(raw, "/.ssh") || strings.contains(raw, "/.claude") ||
	   strings.contains(raw, "/.gemini/config") ||
	   strings.contains(raw, "/.gemini/antigravity-cli") {
		return true
	}
	if strings.contains(raw, "of=/dev/") {
		return true
	}
	if strings.contains(raw, "GIT_CONFIG_") {
		return true
	}
	RULE_WORDS :: [?]string{
		"sudo", "doas", "pkill", "killall",
		"disko", "nixos-install", "mkfs", "wipefs", "sgdisk", "parted", "fdisk", "dd",
		"rm", "tee", "cp", "mv", "install", "ln", "sed", "git",
	}
	for w in RULE_WORDS {
		if contains_word(raw, w) {
			return true
		}
	}
	return false
}
