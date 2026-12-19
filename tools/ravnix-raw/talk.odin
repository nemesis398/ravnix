// A conversation, as it is told while its source is read.
package ravnix_raw

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:sys/posix"
import "core:time"

MAX_LINE :: 160 // characters of a tool call, and of the title

// CUT starts a line that cut_lines shortens, once the secrets are out: half a
// secret is none to gitleaks. No text holds it by itself, since say takes it
// away.
CUT :: "\x01"

Speaker :: enum {
	Nobody,
	User,
	Agent,
}

Talk :: struct {
	text:       strings.Builder,
	speaker:    Speaker,
	in_list:    bool,
	messages:   int,
	by_user:    int,
	unreadable: int,
	headless:   bool, // a program started it, and no person spoke
	first:      string, // "2026-12-19 12:01", in the machine's zone
	last:       string,
	title:      string,
	directory:  string,
}

// say adds what one of them said, as Markdown.
say :: proc(talk: ^Talk, speaker: Speaker, stamp, text: string) {
	said, _ := strings.remove_all(strings.trim_space(text), CUT, context.temp_allocator)
	if said == "" {
		return
	}
	turn_to(talk, speaker, stamp)
	fmt.sbprintf(&talk.text, "\n%s\n", said)
	talk.in_list = false
	talk.messages += 1
	talk.by_user += int(speaker == .User)
}

// note adds one line about what they did. A brief one is cut later.
note :: proc(talk: ^Talk, speaker: Speaker, stamp, what, detail: string, brief := false) {
	turn_to(talk, speaker, stamp)
	line := strings.join(strings.fields(detail, context.temp_allocator), " ", context.temp_allocator)
	if !talk.in_list {
		strings.write_byte(&talk.text, '\n')
	}
	fmt.sbprintf(&talk.text, "%s- %s", CUT if brief else "", what)
	if line != "" {
		fmt.sbprintf(&talk.text, ": %s", line)
	}
	strings.write_byte(&talk.text, '\n')
	talk.in_list = true
}

turn_to :: proc(talk: ^Talk, speaker: Speaker, stamp: string) {
	now := local_time(stamp)
	if now != "" {
		talk.last = now
		if talk.first == "" {
			talk.first = now
		}
	}
	if talk.speaker != speaker {
		fmt.sbprintf(&talk.text, "\n## %s, %s\n", speaker, now)
		talk.speaker = speaker
		talk.in_list = false
	}
}

// local_time makes "2026-12-19 12:01" of an RFC 3339 time, or "".
local_time :: proc(stamp: string) -> string {
	when_utc, consumed := time.rfc3339_to_time_utc(stamp)
	if consumed == 0 {
		return ""
	}
	seconds := posix.time_t(time.time_to_unix(when_utc))
	tm: posix.tm
	if posix.localtime_r(&seconds, &tm) == nil {
		return ""
	}
	return fmt.aprintf("%04d-%02d-%02d %02d:%02d", tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min)
}

// The argument of a tool call that says most, the best first.
TELLING :: [?]string{"description", "file_path", "path", "AbsolutePath", "TargetFile", "skill", "query", "url", "pattern", "command", "CommandLine", "prompt"}

tool_call :: proc(talk: ^Talk, stamp, name: string, args: json.Value) {
	detail := ""
	for key in TELLING {
		if detail = text_of(args, key); detail != "" {
			break
		}
	}
	note(talk, .Agent, stamp, name, detail, brief = true)
}

// cut_lines shortens the lines that CUT starts.
cut_lines :: proc(text: string) -> string {
	b := strings.builder_make(0, len(text))
	rest := text
	for line in strings.split_after_iterator(&rest, "\n") {
		if !strings.has_prefix(line, CUT) {
			strings.write_string(&b, line)
			continue
		}
		kept := line[len(CUT):]
		count := 0
		for _, i in kept {
			if count == MAX_LINE && i < len(kept) - 1 {
				kept = strings.concatenate({kept[:i], "…\n"}, context.temp_allocator)
				break
			}
			count += 1
		}
		strings.write_string(&b, kept)
	}
	return strings.to_string(b)
}

// field and text_of read a key of a value that may be no object.
field :: proc(value: json.Value, key: string) -> json.Value {
	object, is_object := value.(json.Object)
	return object[key] if is_object else nil
}

text_of :: proc(value: json.Value, key: string) -> string {
	text, _ := field(value, key).(json.String)
	return text
}

is_set :: proc(value: json.Value, key: string) -> bool {
	set, _ := field(value, key).(json.Boolean)
	return bool(set)
}

// between returns what is inside the first <tag>...</tag>, or "".
between :: proc(text, tag: string) -> string {
	open := fmt.tprintf("<%s>", tag)
	start := strings.index(text, open)
	if start < 0 {
		return ""
	}
	inside := text[start + len(open):]
	end := strings.index(inside, fmt.tprintf("</%s>", tag))
	return inside[:end] if end >= 0 else ""
}
