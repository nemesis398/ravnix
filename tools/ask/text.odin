// Text from outside, made fit for a terminal, a request or one line.
package ask

import "core:fmt"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

// clean takes out what a terminal would act on: every control character but
// the newline and the tab, and the marks that turn the direction of the text.
// Notes, web pages and answers go through it before anything else sees them.
clean :: proc(text: string) -> string {
	valid := strings.to_valid_utf8(text, "\uFFFD")
	b := strings.builder_make(0, len(valid))
	for r in valid {
		switch r {
		case '\n', '\t':
			strings.write_rune(&b, r)
		case '\u2028', '\u2029', '\u200e', '\u200f', '\u061c', '\u202a' ..= '\u202e', '\u2066' ..= '\u2069':
		case:
			if !unicode.is_control(r) {
				strings.write_rune(&b, r)
			}
		}
	}
	return strings.to_string(b)
}

// one_line is the first line of a text from outside, cleaned and kept short.
one_line :: proc(text: string) -> string {
	line := strings.trim_space(clean(text))
	if end := strings.index_byte(line, '\n'); end >= 0 {
		line = line[:end]
	}
	return clip(line, 300)
}

// clip keeps at most most characters.
clip :: proc(text: string, most: int) -> string {
	end := after_runes(text, 0, most)
	return text if end == len(text) else strings.concatenate({text[:end], "…"})
}

// after_runes is the place in text that lies count characters after start.
after_runes :: proc(text: string, start, count: int) -> int {
	left := count
	for _, i in text[start:] {
		if left == 0 {
			return start + i
		}
		left -= 1
	}
	return len(text)
}

// between gives what stands between open and close, and what comes after.
between :: proc(text, open, close: string) -> (inside, rest: string, ok: bool) {
	start := strings.index(text, open)
	if start < 0 {
		return "", "", false
	}
	tail := text[start + len(open):]
	end := strings.index(tail, close)
	if end < 0 {
		return "", "", false
	}
	return tail[:end], tail[end + len(close):], true
}

// Words that only one of the two languages has. A word of both, such as "in",
// "war" or "was", says nothing.
GERMAN :: " der das den dem des ein eine einen einem einer ist sind bin waren wurde wird werden auf für und oder welche welcher welches welchen wer wie warum wieso wann wo wohin womit wofür ich mein meine meinen mir mich wir uns es mit von vom zu zum zur bei beim nach aus über unter nicht kein keine kann muss soll darf haben hatte gibt heißt steht läuft macht kommt geht kostet "
ENGLISH :: " the is are were be been of to on at for and or which what who how why when where does do did can could should my me it its with from by about as that this these not have has had i we you much many "

// language_of names the language of a question, or "" when its words do not
// tell. The model is told the name, because it once answered German in English.
language_of :: proc(question: string) -> string {
	lower := strings.to_lower(question, context.temp_allocator)
	german, english := 0, 0
	for word in strings.fields_iterator(&lower) {
		no_letter :: proc(r: rune) -> bool {return !unicode.is_letter(r)}
		bare := strings.trim_right_proc(strings.trim_left_proc(word, no_letter), no_letter)
		if bare == "" {
			continue
		}
		spaced := strings.concatenate({" ", bare, " "}, context.temp_allocator)
		german += int(strings.contains(GERMAN, spaced) || strings.contains_any(bare, "äöüß"))
		english += int(strings.contains(ENGLISH, spaced))
	}
	switch {
	case german > english:
		return "German"
	case english > german:
		return "English"
	}
	return ""
}

// write_json_string writes valid UTF-8 as a JSON text without a raw control
// character, which curl's configuration could not hold.
write_json_string :: proc(b: ^strings.Builder, text: string) {
	strings.write_byte(b, '"')
	for c in transmute([]u8)text {
		switch c {
		case '"', '\\':
			strings.write_byte(b, '\\')
			strings.write_byte(b, c)
		case 0 ..< 0x20, 0x7f:
			fmt.sbprintf(b, "\\u%04x", c)
		case:
			strings.write_byte(b, c)
		}
	}
	strings.write_byte(b, '"')
}

count_runes :: proc(text: string) -> int {
	return utf8.rune_count_in_string(text)
}
