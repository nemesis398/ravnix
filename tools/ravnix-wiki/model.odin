// The model that writes the digest: its configuration, its key, the request,
// and the check of its answer. What comes back is text from outside.
package ravnix_wiki

import "core:encoding/json"
import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:time"
import "core:unicode"
import "core:unicode/utf8"

// The curl that sends the request. default.nix sets it to curl's store path;
// a bare name is looked up on PATH.
CURL :: #config(CURL, "curl")

PROMPT :: #load("digest-prompt.md", string)

ANTHROPIC_VERSION :: "2026-10-21"
MAX_TOKENS :: 4000
MAX_WORDS :: 600 // the prompt aims lower, since a model overshoots
MAX_TEXT :: 16 * 1024 // a word may be long, and the checks read the text many times
MAX_ANSWER :: 1024 * 1024
MAX_SAID :: 64 * 1024 // of a program's output that is only a word or an error
MAX_CONFIG :: 1024 * 1024
TRIES :: 2
EM_DASH :: '\u2014'

Digest_Config :: struct {
	url:          string,
	model:        string,
	key_item:     Maybe(string),
	thinking:     Maybe(string),
	effort:       Maybe(string),
	topic:        string,
	notify:       string,
	rbw:          string,
	curl:         string,
	timeout_secs: int,
	retry:        time.Duration,
	rbw_timeout:  time.Duration,
}

read_digest_config :: proc(r: ^Run) -> (c: Digest_Config, why: string) {
	if r.digest_file == "" {
		return {}, "there is no configuration: give it with --digest FILE"
	}
	text: string
	if text, why = read_config_file(r.digest_file); why == "" {
		c, why = parse_digest_config(text)
	}
	if why != "" {
		return {}, fmt.tprintf("%s: %s", r.digest_file, why)
	}
	return c, ""
}

// read_config_file reads a file the module wrote. It may be a link:
// home-manager and the store make them.
read_config_file :: proc(path: string) -> (text, why: string) {
	fd, e := openat_retry(linux.AT_FDCWD, path, {.CLOEXEC})
	too_big: bool
	if e == .NONE {
		text, too_big, e = read_fd(fd, MAX_CONFIG, context.allocator)
		linux.close(fd)
	}
	if e != .NONE {
		return "", errno_text(e)
	}
	return text, "it is too big" if too_big else ""
}

// text_field and text_or_null_field read one key, and give its problem to why
// when it is the first.
text_field :: proc(object: json.Object, key: string, why: ^string) -> string {
	text, is_text := object[key].(json.String)
	if why^ == "" && (!is_text || strings.trim_space(text) == "" || has_control(text)) {
		why^ = fmt.tprintf("%s is not plain text on one line", key)
	}
	return text
}

text_or_null_field :: proc(object: json.Object, key: string, why: ^string) -> Maybe(string) {
	if _, is_null := object[key].(json.Null); is_null {
		return nil
	}
	return text_field(object, key, why)
}

// number_field reads a key that may be left out, as text_field does.
number_field :: proc(object: json.Object, key: string, default, low, high: int, why: ^string) -> int {
	if key not_in object {
		return default
	}
	number, is_whole := object[key].(json.Integer)
	if why^ == "" && (!is_whole || number < i64(low) || number > i64(high)) {
		why^ = fmt.tprintf("%s is no whole number from %d to %d", key, low, high)
	}
	return int(number)
}

parse_digest_config :: proc(text: string) -> (c: Digest_Config, why: string) {
	if !utf8.valid_string(text) {
		return {}, "it is not UTF-8"
	}
	value, err := json.parse_string(text, .JSON, true)
	if err != nil {
		return {}, fmt.tprintf("it is no valid JSON (%v)", err)
	}
	object, is_object := value.(json.Object)
	if !is_object {
		return {}, "it holds no object"
	}
	why = keys_problem(
		object,
		{"url", "model", "keyItem", "thinking", "effort", "topic", "notify", "rbw"},
		{"curl", "timeoutSecs", "retryMs", "rbwTimeoutMs"},
	)
	if why != "" {
		return {}, why
	}

	c.url = text_field(object, "url", &why)
	if why == "" && !is_web_address(c.url) {
		why = "url is no http or https address"
	}
	c.model = text_field(object, "model", &why)
	c.key_item = text_or_null_field(object, "keyItem", &why)
	c.thinking = text_or_null_field(object, "thinking", &why)
	c.effort = text_or_null_field(object, "effort", &why)
	c.topic = text_field(object, "topic", &why)
	c.notify = text_field(object, "notify", &why)
	c.rbw = text_field(object, "rbw", &why)
	c.curl = text_field(object, "curl", &why) if "curl" in object else CURL
	c.timeout_secs = number_field(object, "timeoutSecs", 120, 1, 600, &why)
	c.retry = time.Duration(number_field(object, "retryMs", 30_000, 0, 600_000, &why)) * time.Millisecond
	c.rbw_timeout = time.Duration(number_field(object, "rbwTimeoutMs", 30_000, 1, 600_000, &why)) * time.Millisecond
	return c, why
}

is_web_address :: proc(url: string) -> bool {
	rest := strings.trim_prefix(strings.trim_prefix(url, "https://"), "http://")
	if len(rest) == len(url) || rest == "" || rest[0] == '/' {
		return false
	}
	return !strings.contains_any(url, " \"\\")
}

// ---------------------------------------------------------------------------
// The text

// write_text asks the model for a text about the entries, a second time when
// the first answer is of no use. why says why there is none, and refused that
// the model answered each time and no answer passed the check.
write_text :: proc(c: Digest_Config, entries: []Entry, start, end: string) -> (text, why: string, refused: bool) {
	key: string
	if item, with_key := c.key_item.?; with_key {
		if key, why = read_key(c, item); why != "" {
			return "", why, false
		}
	}
	kept, left_out := newest(entries)
	message := request_message(kept, left_out, start, end)
	names: [dynamic]string
	for entry in kept {
		linked_names(entry.text, &names)
	}
	refusal: string
	refusals := 0
	for try in 1 ..= TRIES {
		asked := message
		if refusal != "" {
			asked = strings.concatenate({message, "\n\nYour last answer was refused: ", refusal, ". Write the digest again."})
		}
		text, refusal, why = ask(c, key, asked)
		if why == "" && refusal == "" {
			refusal = answer_problem(text, names[:])
		}
		if why == "" && refusal == "" {
			return text, "", false
		}
		if refusal != "" {
			refusals += 1
		}
		if try < TRIES {
			time.sleep(c.retry)
		}
	}
	return "", why if why != "" else fmt.tprintf("the answer was refused: %s", refusal), refusals == TRIES
}

// read_key gets the key from Bitwarden. No error text quotes what rbw printed
// on standard output.
read_key :: proc(c: Digest_Config, item: string) -> (key, why: string) {
	res := run_child({c.rbw, "get", "--", item}, nil, c.rbw_timeout, MAX_SAID)
	if problem := child_problem(c.rbw, res, c.rbw_timeout); problem != "" {
		return "", fmt.tprintf("the Bitwarden item %q: %s", item, problem)
	}
	key = strings.trim_suffix(strings.trim_suffix(string(res.stdout), "\n"), "\r")
	usable := key != ""
	for b in transmute([]u8)key {
		usable &&= b > ' ' && b < 0x7f
	}
	if !usable {
		return "", fmt.tprintf("the Bitwarden item %q holds no usable key", item)
	}
	return key, ""
}

// request_message is the one message of the request: what is asked about, and
// the lines by writer and time.
request_message :: proc(entries: []Entry, left_out: int, start, end: string) -> string {
	by_writer := slice.clone(entries)
	slice.stable_sort_by(by_writer, proc(a, b: Entry) -> bool {
		return a.writer < b.writer
	})
	b := strings.builder_make()
	fmt.sbprintf(&b, "The log from %s to %s:\n", start, end)
	for entry in entries {
		if entry.moment < start {
			fmt.sbprintf(&b, "The lines from before %s came in late.\n", start)
			break
		}
	}
	if left_out == 1 {
		strings.write_string(&b, "1 older line is left out, because the log is too long.\n")
	} else if left_out > 1 {
		fmt.sbprintf(&b, "%d older lines are left out, because the log is too long.\n", left_out)
	}
	strings.write_string(&b, "\n<log>\n")
	writer, day: string
	for entry in by_writer {
		if entry.writer != writer || entry.moment[:10] != day {
			writer, day = entry.writer, entry.moment[:10]
			strings.write_string(&b, unclosed(strings.concatenate({"Log ", day, PART_DASH, writer, "\n"})))
		}
		strings.write_string(&b, entry.text)
		strings.write_byte(&b, '\n')
	}
	strings.write_string(&b, "</log>")
	return strings.to_string(b)
}

// ask sends one request. refusal says what is wrong with an answer that came,
// in words that go back to the model; why says that none came.
ask :: proc(c: Digest_Config, key, message: string) -> (text, refusal, why: string) {
	request, ok := curl_request(c, key, message)
	if !ok {
		return "", "", "the request holds a control character that curl's config cannot carry"
	}
	// curl's own time limit comes first; this one is for a curl that hangs.
	limit := time.Duration(c.timeout_secs + 5) * time.Second
	res := run_child({c.curl, "-q", "-K", "-"}, transmute([]u8)request, limit, MAX_ANSWER)
	if res.too_much {
		return "", "", fmt.tprintf("the answer is larger than %d bytes", MAX_ANSWER)
	}
	if problem := child_problem(c.curl, res, limit, key); problem != "" {
		return "", "", problem
	}
	answer := string(res.stdout)
	cut := strings.last_index_byte(answer, '\n')
	status, has_status := strconv.parse_int(answer[cut + 1:], 10)
	if cut < 0 || !has_status {
		return "", "", "curl printed no status"
	}
	body := strings.to_valid_utf8(answer[:cut], "\uFFFD")
	value, err := json.parse_string(body, .JSON, true)
	object: json.Object // empty when the answer is something else
	is_object: bool
	if err == nil {
		object, is_object = value.(json.Object)
	}
	if status != 200 {
		why = fmt.tprintf("the API answered with HTTP %d", status)
		problem, _ := object["error"].(json.Object)
		if said, _ := problem["message"].(json.String); said != "" {
			why = fmt.tprintf("%s: %s", why, clip(without_key(one_row(sanitize(said)), key)))
		}
		return "", "", why
	}
	if !is_object {
		return "", "", "the API answered with no JSON object"
	}
	stop, _ := object["stop_reason"].(json.String)
	if stop != "end_turn" {
		return "", stop_problem(stop), ""
	}
	blocks, _ := object["content"].(json.Array)
	parts: [dynamic]string
	for block in blocks {
		fields, _ := block.(json.Object)
		type, _ := fields["type"].(json.String)
		part, is_text := fields["text"].(json.String)
		if type == "text" && is_text {
			append(&parts, part)
		}
	}
	if len(parts) == 0 {
		return "", "it holds no text", ""
	}
	text = strings.trim_space(sanitize(strings.join(parts[:], "\n\n")))
	return without_key(strings.trim_space(without_em_dash(text)), key), "", ""
}

// stop_problem quotes a stop reason only when it is a plain word: it goes
// back to the model and into the log note.
stop_problem :: proc(stop: string) -> string {
	plain := stop != "" && len(stop) <= 40
	for b in transmute([]u8)stop {
		plain &&= b == '_' || (b >= 'a' && b <= 'z')
	}
	return fmt.tprintf("the text did not end by itself (%s)", stop) if plain else "the text did not end by itself"
}

// without_key takes the key out of what a server or curl said: it may quote
// the request.
without_key :: proc(text, key: string) -> string {
	if key == "" {
		return text
	}
	clean, _ := strings.replace_all(text, key, "[key]")
	return clean
}

// curl_request is curl's configuration for the request, for its standard
// input: the key is on no command line and in no file. It names no option to
// follow a redirect, which would take the key elsewhere.
curl_request :: proc(c: Digest_Config, key, message: string) -> (request: string, ok: bool) {
	b := strings.builder_make()
	ok = true
	ok &&= curl_option(&b, "url", c.url)
	ok &&= curl_option(&b, "header", "Content-Type: application/json")
	ok &&= curl_option(&b, "header", "Accept: application/json")
	ok &&= curl_option(&b, "header", "anthropic-version: " + ANTHROPIC_VERSION)
	if key != "" {
		ok &&= curl_option(&b, "header", strings.concatenate({"x-api-key: ", key}))
	}
	// It starts with a brace, so curl takes it for no @file.
	ok &&= curl_option(&b, "data-binary", request_body(c, message))
	fmt.sbprintf(
		&b,
		"user-agent = \"ravnix-wiki\"\nsilent\nshow-error\ngloboff\nmax-time = %d\nconnect-timeout = %d\nproto = \"=http,https\"\nwrite-out = \"\\n%%{{http_code}}\"\n",
		c.timeout_secs,
		min(c.timeout_secs, 10),
	)
	return strings.to_string(b), ok
}

// curl_option writes one option with its value, and says whether curl's
// configuration can hold it.
curl_option :: proc(b: ^strings.Builder, name, value: string) -> bool {
	quoted, fits := curl_quote(value)
	fmt.sbprintf(b, "%s = \"%s\"\n", name, quoted)
	return fits
}

// curl_quote is s as the inside of a quoted value in curl's configuration. A
// control character is refused: a line break would end the value and start a
// line of the sender's choosing, an option of curl.
curl_quote :: proc(s: string) -> (quoted: string, ok: bool) {
	b := strings.builder_make(0, len(s) + len(s) / 8)
	for c in transmute([]u8)s {
		switch c {
		case 0 ..< 0x20, 0x7f:
			return "", false
		case '"', '\\':
			strings.write_byte(&b, '\\')
		}
		strings.write_byte(&b, c)
	}
	return strings.to_string(b), true
}

request_body :: proc(c: Digest_Config, message: string) -> string {
	b := strings.builder_make(0, len(message) + len(PROMPT) + 1024)
	strings.write_string(&b, `{"model":`)
	write_json_string(&b, c.model)
	fmt.sbprintf(&b, `,"max_tokens":%d,"system":`, MAX_TOKENS)
	write_json_string(&b, strings.trim_space(PROMPT))
	if thinking, there := c.thinking.?; there {
		strings.write_string(&b, `,"thinking":{"type":`)
		write_json_string(&b, thinking)
		strings.write_byte(&b, '}')
	}
	if effort, there := c.effort.?; there {
		strings.write_string(&b, `,"output_config":{"effort":`)
		write_json_string(&b, effort)
		strings.write_byte(&b, '}')
	}
	strings.write_string(&b, `,"messages":[{"role":"user","content":`)
	write_json_string(&b, message)
	strings.write_string(&b, `}]}`)
	return strings.to_string(b)
}

// write_json_string writes valid UTF-8 as a JSON text without a raw control
// character, which curl_quote would refuse.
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

// ---------------------------------------------------------------------------
// The check of the answer

// answer_problem says why a text is not posted, or "". The reason goes back
// to the model and into the log note, so it quotes nothing of the text.
answer_problem :: proc(text: string, names: []string) -> string {
	words := len(strings.fields(text))
	if words == 0 {
		return "it is empty"
	}
	if words > MAX_WORDS {
		return fmt.tprintf("it has %d words, and %d are the most", words, MAX_WORDS)
	}
	if len(text) > MAX_TEXT {
		return "it is too long"
	}
	lower := strings.to_lower(text)
	for mark in ([]string{"[[", "]]", "](", "://"}) {
		if strings.contains(lower, mark) {
			return "it holds a link"
		}
	}
	switch {
	case strings.contains(lower, "\\"):
		// ravnix-notify resolves escapes, so one could hide a link.
		return "it holds a backslash"
	case strings.contains(lower, "www."):
		return "it holds a www address"
	case strings.contains(lower, "@room"):
		return "it calls the whole room"
	case holds_host_path(lower):
		return "it holds a host with a path"
	}
	rest := lower
	for line in strings.split_lines_iterator(&rest) {
		if is_rule(line) {
			return "a line is only a rule"
		}
		if starts_a_block(strings.trim_left_space(line)) {
			return "a line starts like a heading, a list, a quote or a table"
		}
	}
	if holds_word(lower, ".md", false) {
		return "it names a file that ends in .md"
	}
	row := strings.join(strings.fields(lower), " ")
	for name in names {
		if holds_word(row, strings.to_lower(name), true) {
			return "it names a note"
		}
	}
	return ""
}

// holds_host_path says whether a slash comes right after a host: a name with
// a dot in it whose last part starts with a letter, and a port or none. In a
// path like modules/glue/wiki.nix a slash comes before the dot. Chat programs
// make a link of such a word; a host without a path may be a service's name.
holds_host_path :: proc(text: string) -> bool {
	for at in 0 ..< len(text) {
		if text[at] != '/' {
			continue
		}
		host := text[:at]
		if colon := strings.last_index_byte(host, ':'); colon >= 0 {
			if _, is_port := digits(host[colon + 1:]); is_port {
				host = host[:colon]
			}
		}
		start := len(host)
		for start > 0 {
			before, size := utf8.decode_last_rune_in_string(host[:start])
			if before == '/' {
				start = len(host) // a path
				break
			}
			if !is_word_rune(before) && before != '.' && before != '-' {
				break
			}
			start -= size
		}
		host = host[start:]
		dot := strings.last_index_byte(host, '.')
		if dot < 0 {
			continue
		}
		name_end, _ := utf8.decode_last_rune_in_string(host[:dot])
		last_part, _ := utf8.decode_rune_in_string(host[dot + 1:])
		if dot > 0 && is_word_rune(name_end) && dot + 1 < len(host) && unicode.is_letter(last_part) {
			return true
		}
	}
	return false
}

// is_rule says whether a line is three or more of one of -, * and _, with
// blanks between them or not, which Markdown draws as a line.
is_rule :: proc(line: string) -> bool {
	marks := 0
	mark: rune
	for r in line {
		switch {
		case r == ' ', r == '\t':
		case r == '-' || r == '*' || r == '_':
			if marks > 0 && r != mark {
				return false
			}
			mark = r
			marks += 1
		case:
			return false
		}
	}
	return marks >= 3
}

starts_a_block :: proc(line: string) -> bool {
	if line == "" {
		return false
	}
	switch line[0] {
	case '#', '>', '|':
		return true
	case '-', '*', '+':
		return strings.has_prefix(line[1:], " ")
	case '0' ..= '9':
		after := strings.trim_left(line, "0123456789")
		return strings.has_prefix(after, ". ") || strings.has_prefix(after, ") ")
	}
	return false
}

// holds_word says whether text holds word with no letter or digit right after
// it, and, with whole set, none right before it either.
holds_word :: proc(text, word: string, whole: bool) -> bool {
	for at := 0; at < len(text); {
		found := strings.index(text[at:], word)
		if found < 0 {
			return false
		}
		start := at + found
		before, _ := utf8.decode_last_rune_in_string(text[:start])
		after, _ := utf8.decode_rune_in_string(text[start + len(word):])
		if !(whole && start > 0 && is_word_rune(before)) && !(start + len(word) < len(text) && is_word_rune(after)) {
			return true
		}
		at = start + 1
	}
	return false
}

is_word_rune :: proc(r: rune) -> bool {
	return unicode.is_letter(r) || unicode.is_number(r)
}

// linked_names adds the names of the notes that text links and that cannot
// be ordinary words: with a spaced en dash, or with a date and more. A date
// alone is no such name, since the prompt asks for dates in that form. A long
// title without either may be just what the text is about.
linked_names :: proc(text: string, names: ^[dynamic]string) {
	rest := text
	for {
		end := strings.index(rest, "]]")
		if end < 0 {
			return
		}
		link := rest[:end]
		rest = rest[end + 2:]
		open := strings.last_index(link, "[[")
		if open < 0 {
			continue
		}
		name := link[open + 2:]
		if mark := strings.index_any(name, "#|"); mark >= 0 {
			name = strings.trim_suffix(name[:mark], "\\")
		}
		name = strings.trim_space(name[strings.last_index_byte(name, '/') + 1:])
		words := strings.fields(strings.trim_suffix(name, ".md"))
		name = strings.join(words, " ")
		if strings.contains(name, PART_DASH) || (len(name) > 10 && is_day(name[:10])) {
			// The answer's em dashes are commas by now.
			append_unique(names, without_em_dash(name))
		}
	}
}

// without_em_dash puts a comma in the place of each em dash and the blanks
// around it, and nothing where a comma would be wrong.
without_em_dash :: proc(text: string) -> string {
	PUNCTUATION :: ",.;:!?"
	b := strings.builder_make(0, len(text))
	for i := 0; i < len(text); {
		r, size := utf8.decode_rune_in_string(text[i:])
		if r != EM_DASH {
			strings.write_string(&b, text[i:i + size])
			i += size
			continue
		}
		for i < len(text) {
			r, size = utf8.decode_rune_in_string(text[i:])
			if r != EM_DASH && r != ' ' && r != '\t' {
				break
			}
			i += size
		}
		for strings.builder_len(b) > 0 && (b.buf[len(b.buf) - 1] == ' ' || b.buf[len(b.buf) - 1] == '\t') {
			pop(&b.buf)
		}
		before: u8 = '\n' if strings.builder_len(b) == 0 else b.buf[len(b.buf) - 1]
		after_mark := strings.index_byte(PUNCTUATION, before) >= 0
		switch {
		case i == len(text), before == '\n', strings.index_byte(PUNCTUATION + ")", text[i]) >= 0:
		case text[i] == '\n':
			if !after_mark {
				strings.write_byte(&b, ',')
			}
		case after_mark:
			strings.write_byte(&b, ' ')
		case before != '(':
			strings.write_string(&b, ", ")
		}
	}
	return strings.to_string(b)
}
