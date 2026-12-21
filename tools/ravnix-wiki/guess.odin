// The model in front of the search: it guesses what a note that answers the
// question may say, and qmd looks for notes like that (README.md, "The model").
// The search never waits long for it and never needs it.
package ravnix_wiki

import "core:encoding/json"
import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:time"
import "core:unicode"

GUESS_PROMPT :: "Write two sentences that a note in a personal knowledge base would contain if it answered this question. Use the technical terms, names and synonyms such a note would use, in the language of the question. Only the two sentences.\n\nQuestion: "
GUESS_TOKENS :: 120
GUESS_LIMIT :: 5 * time.Second
CONNECT_LIMIT :: time.Second // a server that is off must not cost the whole limit
MAX_GUESS :: 4 * 1024
SEARCH_LOG_NAME :: "search-log"
SEARCH_LOG_DAYS :: 30
SEARCH_LOG_WAIT :: 2 * time.Second // for the other searches, which need far less
MAX_QUESTION :: 500 // bytes of one in the log
MAX_SEARCH_LOG :: 64 * 1024 * 1024

// A model behind the router of llama.cpp, which holds several and loads one
// when it is asked for, at the cost of the one that is loaded.
Guess_Model :: struct {
	url:   string, // the router's, without a slash at its end
	name:  string,
	limit: time.Duration,
}

// guess gives the text for qmd, or says why there is none. When another model
// is loaded, some job may be using it, so this one is loaded only onto a free
// card, and for the next search: that takes longer than anyone waits here. A
// model that sleeps is asked, which wakes it.
guess :: proc(m: Guess_Model, question: string) -> (text, why: string) {
	end := time.tick_add(time.tick_now(), m.limit)
	list: json.Object
	if list, why = ask_router(m, "/models", "", end); why != "" {
		return "", why
	}
	state, other: string
	failed: bool
	if state, failed, other, why = model_states(list, m.name); why != "" {
		return "", why
	}
	body := strings.builder_make()
	strings.write_string(&body, `{"model":`)
	write_json_string(&body, m.name)
	switch {
	case state == "loading":
		return "", fmt.tprintf("%s is still loading", m.name)
	case state != "loaded" && other != "":
		return "", fmt.tprintf("%s has the card", other)
	case state == "unloaded":
		strings.write_byte(&body, '}')
		if _, why = ask_router(m, "/models/load", strings.to_string(body), end); why != "" {
			return "", why
		}
		if failed {
			return "", fmt.tprintf("%s could not be loaded, it is tried again", m.name)
		}
		return "", fmt.tprintf("%s was not loaded, it loads now", m.name)
	}

	fmt.sbprintf(&body, `,"temperature":0,"max_tokens":%d,"messages":[{{"role":"user","content":`, GUESS_TOKENS)
	write_json_string(&body, strings.concatenate({GUESS_PROMPT, strings.to_valid_utf8(question, "\uFFFD")}))
	strings.write_string(&body, `}]}`)
	// Another model may have taken the card since: then the router refuses.
	answer: json.Object
	if answer, why = ask_router(m, "/v1/chat/completions?autoload=false", strings.to_string(body), end); why != "" {
		return "", why
	}
	if choices, _ := answer["choices"].(json.Array); len(choices) > 0 {
		choice, _ := choices[0].(json.Object)
		message, _ := choice["message"].(json.Object)
		said, _ := message["content"].(json.String)
		text = qmd_line(cut_at(said, MAX_GUESS))
	}
	if text == "" {
		return "", "the answer holds no text"
	}
	return text, ""
}

// model_states finds a model's state in the router's list, whether its last
// load failed, and another model that is loaded or about to be. A server that is
// no router names no state: its one model is loaded.
model_states :: proc(list: json.Object, name: string) -> (state: string, failed: bool, other, why: string) {
	models, is_list := list["data"].(json.Array)
	if !is_list {
		return "", false, "", "the model's server gave no list of models"
	}
	for entry in models {
		model, _ := entry.(json.Object)
		id, _ := model["id"].(json.String)
		status, _ := model["status"].(json.Object)
		value, has_state := status["value"].(json.String)
		if id == name {
			state = value if has_state else "loaded"
			failed, _ = status["failed"].(json.Boolean)
		} else if value == "loaded" || value == "loading" {
			other = one_row(sanitize(id))
		}
	}
	if state == "" {
		return "", false, "", fmt.tprintf("the model's server has no model %s", name)
	}
	return
}

// ask_router asks a server of llama.cpp: it sends a GET, or with a body a POST, and gives the JSON object that
// comes back, empty when something else does. The reasons are made to be
// counted, so they quote no server.
ask_router :: proc(m: Guess_Model, path, body: string, end: time.Tick, max_answer := MAX_ANSWER) -> (answer: json.Object, why: string) {
	left := time.tick_diff(time.tick_now(), end)
	if left <= 0 {
		return nil, "no answer in time"
	}
	b := strings.builder_make()
	ok := curl_option(&b, "url", strings.concatenate({m.url, path}))
	if body != "" {
		ok &&= curl_option(&b, "header", "Content-Type: application/json")
		// It starts with a brace, so curl takes it for no @file.
		ok &&= curl_option(&b, "data-binary", body)
	}
	if !ok {
		return nil, "the request holds a control character"
	}
	fmt.sbprintf(
		&b,
		"user-agent = \"ravnix-wiki\"\nsilent\ngloboff\nmax-time = %.3f\nconnect-timeout = %.3f\nproto = \"=http,https\"\nwrite-out = \"\\n%%{{http_code}} %%{{time_connect}}\"\n",
		time.duration_seconds(left),
		time.duration_seconds(min(left, CONNECT_LIMIT)),
	)
	// curl's own limit comes first; this one is for a curl that hangs.
	res := run_child({CURL, "-q", "-K", "-"}, transmute([]u8)strings.to_string(b), left + time.Second, max_answer)
	printed := string(res.stdout)
	cut := strings.last_index_byte(printed, '\n')
	numbers := strings.fields(printed[cut + 1:])
	connected := len(numbers) == 2 && strings.trim(numbers[1], "0.") != ""
	switch {
	case res.start_error != "" || res.too_much:
		return nil, "curl did not do its work"
	case res.timed_out || (res.exit_code == 28 && connected):
		return nil, "no answer in time"
	case res.exit_code != 0 || cut < 0 || !connected:
		return nil, "the model's server cannot be reached"
	}
	if status, _ := strconv.parse_int(numbers[0], 10); status != 200 {
		return nil, fmt.tprintf("the model's server answered with HTTP %d", status)
	}
	value, err := json.parse_string(strings.to_valid_utf8(printed[:cut], "\uFFFD"), .JSON, true)
	if err == nil {
		answer, _ = value.(json.Object)
	}
	return answer, ""
}

// qmd_line is a text as one line that qmd takes as it is. qmd reads a dash
// before a word as a word to leave out, and refuses the whole query then, so
// only a dash inside a word stays.
qmd_line :: proc(text: string) -> string {
	b := strings.builder_make(0, len(text))
	before := ' '
	for r in strings.trim_space(sanitize(text)) {
		r := ' ' if unicode.is_space(r) else r
		if (r == ' ' && before == ' ') || (r == '-' && !unicode.is_letter(before) && !unicode.is_number(before)) {
			continue
		}
		strings.write_rune(&b, r)
		before = r
	}
	return strings.trim_space(strings.to_string(b))
}

// log_search adds a line to the search's log in the state directory: the moment,
// "model" with its seconds or "plain" with the reason, a tab and the question.
// Lines older than SEARCH_LOG_DAYS go, and with them what somebody asked.
log_search :: proc(p: Parsed, env: Environment, text, question: string) -> string {
	state := p.state if p.state_given else default_state(env)
	if why := make_state(state); why != "" {
		return why
	}
	path := state_file_path(state, SEARCH_LOG_NAME)
	lock, e := lock_search_log(state)
	if e != .NONE {
		return fmt.tprintf("cannot lock %s: %s", path, "other searches hold it" if e == .EWOULDBLOCK else errno_text(e))
	}
	defer linux.close(lock)

	fd: linux.Fd
	fd, e = openat_retry(linux.AT_FDCWD, path, {.RDWR, .CREAT, .APPEND, .CLOEXEC, .NOFOLLOW}, mode_of(0o600))
	if e != .NONE {
		return fmt.tprintf("cannot write %s: %s", path, errno_text(e))
	}
	defer linux.close(fd)
	// It may be there with another mode, and it holds what somebody asked.
	if e = linux.fchmod(fd, mode_of(0o600)); e != .NONE {
		return fmt.tprintf("cannot make %s private: %s", path, errno_text(e))
	}
	old, too_big, re := read_fd(fd, MAX_SEARCH_LOG, context.allocator)
	if too_big || re != .NONE {
		return fmt.tprintf("cannot read %s: %s", path, "it is too big" if too_big else errno_text(re))
	}
	asked := cut_at(strings.join(strings.fields(sanitize(question)), " "), MAX_QUESTION)
	line := fmt.tprintf("%s %s %s\t%s\n", env.day, env.time, text, asked)
	if old != "" && !strings.has_suffix(old, "\n") {
		line = strings.concatenate({"\n", line})
	}
	if kept := young_lines(old, env); len(kept) < len(old) {
		// The other searches wait for the lock, so this one waits for no disk. A
		// power cut may cost the log, which nothing needs.
		return replace_state(state, SEARCH_LOG_NAME, strings.concatenate({kept, line}), to_disk = false)
	}
	if e = write_all(fd, transmute([]u8)line); e != .NONE {
		return fmt.tprintf("cannot write %s: %s", path, errno_text(e))
	}
	return ""
}

// lock_search_log keeps other searches off the log until the file is closed. It
// is not the lock of the state directory, which a run holds for as long as it
// takes, and not the log itself, which is replaced when lines go.
lock_search_log :: proc(state: string) -> (fd: linux.Fd, e: linux.Errno) {
	path := state_file_path(state, SEARCH_LOG_NAME + ".lock")
	fd = openat_retry(linux.AT_FDCWD, path, {.RDWR, .CREAT, .CLOEXEC, .NOFOLLOW}, mode_of(0o600)) or_return
	start := time.tick_now()
	for {
		e = linux.flock(fd, {.EX, .NB})
		if e == .NONE {
			return
		}
		if (e != .EWOULDBLOCK && e != .EINTR) || time.tick_since(start) >= SEARCH_LOG_WAIT {
			linux.close(fd)
			return
		}
		time.sleep(5 * time.Millisecond)
	}
}

// young_lines is the log without the lines that are too old, or that do not say
// how old they are. Without a day of its own the search drops none. Lines go by
// whole days, so only the first search of a day replaces the file.
young_lines :: proc(log: string, env: Environment) -> string {
	if !is_day(env.day) {
		return log
	}
	oldest := days_before(env.day, SEARCH_LOG_DAYS)
	b := strings.builder_make(0, len(log))
	rest := log
	for line in strings.split_after_iterator(&rest, "\n") {
		if len(line) >= len(oldest) && is_day(line[:len(oldest)]) && line[:len(oldest)] >= oldest {
			strings.write_string(&b, line)
		}
	}
	return strings.to_string(b)
}
