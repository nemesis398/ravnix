// The search: what qmd indexes, the refresh of its index, and a question to it.
package ravnix_wiki

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:time"
import "core:unicode"
import "core:unicode/utf8"

UPDATE_TIMEOUT :: 2 * time.Minute
EMBED_TIMEOUT :: 25 * time.Minute // everything once takes nine
QUERY_TIMEOUT :: time.Minute
LOAD_TIMEOUT :: 30 * time.Second // qmd loads its configuration
MAX_PRINTED :: 4 * 1024 * 1024

QMD_HEADER :: "# Written by ravnix-wiki refresh. A change here is lost, but for a context.\n"
COLLECTIONS :: [6]string{"wiki", "archive", "log", "records", "reports", "raw"}
LAST_CONFIG_NAME :: "qmd-config"
REFUSED_CONFIG_NAME :: "qmd-config-refused"
OWED_NAME :: "refresh-owed"
DEFAULT_NUMBER :: 10
MAX_NUMBER :: 20 // qmd finds no more for one part of a question
SHORT_WORDS :: 6

Search_Config :: struct {
	qmd:     string,
	check:   string,
	embed:   string,
	rerank:  Maybe(string),
	expand:  Maybe(string),
	also:    []string, // folders searched beside the areas
	records: []string, // folders searched only by name
	raw:     Maybe(string), // where ravnix-raw keeps the conversations
	model:   Maybe(Guess_Model), // what guesses at a note before qmd is asked
}

Question :: struct {
	text:        string, // one line, with nothing qmd reads as syntax
	name:        string, // one line as it was asked, perhaps a note's name
	keywords:    string,
	collections: []string,
	number:      int,
	json:        bool,
}

read_search_config :: proc(path: string) -> (c: Search_Config, why: string) {
	if path == "" {
		return {}, "there is no configuration: give it with --search FILE"
	}
	text: string
	if text, why = read_config_file(path); why == "" {
		c, why = parse_search_config(text)
	}
	if why != "" {
		return {}, fmt.tprintf("%s: %s", path, why)
	}
	return c, ""
}

parse_search_config :: proc(text: string) -> (c: Search_Config, why: string) {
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
	if why = keys_problem(object, {"qmd", "check", "embed", "rerank", "expand", "also", "records", "raw", "modelUrl", "model"}, {"modelTimeoutMs"}); why != "" {
		return {}, why
	}
	c.qmd = text_field(object, "qmd", &why)
	c.check = text_field(object, "check", &why)
	c.embed = text_field(object, "embed", &why)
	c.rerank = text_or_null_field(object, "rerank", &why)
	c.expand = text_or_null_field(object, "expand", &why)
	c.raw = text_or_null_field(object, "raw", &why)
	model_url, has_url := text_or_null_field(object, "modelUrl", &why).?
	model_name, has_name := text_or_null_field(object, "model", &why).?
	limit := number_field(object, "modelTimeoutMs", int(GUESS_LIMIT / time.Millisecond), 1, 60_000, &why)
	if why != "" {
		return {}, why
	}
	if !is_web_address(c.embed) || !strings.contains_rune(c.embed, '#') {
		return {}, "embed is no http or https address with #MODEL at its end"
	}
	if has_url != has_name {
		return {}, "modelUrl and model are given together, or both are null"
	}
	if has_url {
		if !is_web_address(model_url) {
			return {}, "modelUrl is no http or https address"
		}
		c.model = Guess_Model{strings.trim_right(model_url, "/"), model_name, time.Duration(limit) * time.Millisecond}
	}
	if raw, given := c.raw.?; given && !strings.has_prefix(raw, "/") {
		return {}, "raw is no absolute path"
	}
	if c.also, why = string_list(object, "also"); why != "" {
		return {}, why
	}
	if c.records, why = string_list(object, "records"); why != "" {
		return {}, why
	}
	for list, i in ([2][]string{c.also, c.records}) {
		for folder in list {
			if why = searched_root_problem(folder) if i == 0 else folder_problem(folder); why != "" {
				return {}, fmt.tprintf("the folder %q: %s", folder, why)
			}
		}
	}
	return c, ""
}

// ---------------------------------------------------------------------------
// refresh

refresh :: proc(p: Parsed, env: Environment, steps: []Step, vault: string, vault_fd: linux.Fd, out, errf: ^os.File) -> int {
	state := p.state if p.state_given else default_state(env)
	if state == "" {
		warn_err(errf, "there is no state directory: set XDG_STATE_HOME or HOME, or give --state")
		return 1
	}
	c, why := read_search_config(p.search)
	if why == "" {
		why = write_qmd_config(c, env, vault, vault_fd, state, errf)
	}
	// qmd tells of a change once. The mark stays until all that comes after a
	// change went well, so a run that fails or is killed leaves it to the next.
	owed := os.exists(state_file_path(state, OWED_NAME))
	if why == "" && !owed {
		why = replace_state(state, OWED_NAME, "")
	}
	if why != "" {
		warn_err(errf, "%s", why)
		return 1
	}

	updated := run_child({c.qmd, "update"}, nil, UPDATE_TIMEOUT, MAX_PRINTED)
	if why = qmd_problem("qmd update", updated, UPDATE_TIMEOUT); why != "" {
		warn_err(errf, "%s", why)
		return 1
	}
	changes, known := count_changes(string(updated.stdout))
	if !known {
		warn_err(errf, "qmd update did not say what it indexed")
		return 1
	}

	code := 0
	embedded := run_child({c.qmd, "embed"}, nil, EMBED_TIMEOUT, MAX_PRINTED)
	if why = qmd_problem("qmd embed", embedded, EMBED_TIMEOUT); why == "" {
		why = left_without(string(embedded.stdout))
	}
	// The keyword search has the notes already, and the next run tries again.
	if why != "" || !embeds_elsewhere(string(embedded.stdout)) {
		if why = note_embedding(state, env, why, out, errf); why != "" {
			warn_err(errf, "%s", why)
			code = 1
		}
	}
	if changes > 0 {
		fmt.fprintfln(out, "%d %s in the search index", changes, "change" if changes == 1 else "changes")
	}
	if (changes > 0 || owed) && !p.index_only {
		after, later := after_change(c, p, env, steps, vault, out, errf)
		if after != 0 || later {
			return max(code, after)
		}
	}
	if why = remove_state(state, OWED_NAME); why != "" {
		warn_err(errf, "%s", why)
		code = 1
	}
	return code
}

// after_change runs the step index, as a run of its own with its lock, log
// line and commit, and then the vault's check. The night's run may hold the
// lock for longer than index waits. That is no failure: later is true, and the
// change stays owed.
after_change :: proc(c: Search_Config, p: Parsed, env: Environment, steps: []Step, vault: string, out, errf: ^os.File) -> (code: int, later: bool) {
	args := make([dynamic]string)
	append(&args, "--vault", vault)
	if p.state_given {
		append(&args, "--state", p.state)
	}
	if p.commit_given {
		append(&args, "--commit", p.commit)
	}
	append(&args, "run", "index")
	env := env
	env.quiet = true
	code = run(args[:], env, steps, out, errf)
	if code == EX_TEMPFAIL {
		warn_err(errf, "the next refresh writes the index")
		code, later = 0, true
	}

	// A red vault is told once and is no failure of this run.
	verdict := run_check(c.check)
	for line in verdict.errors {
		warn_err(errf, "%s", line)
	}
	if verdict.summary != "" && (verdict.red || verdict.broken != "") {
		warn_err(errf, "%s", verdict.summary)
	}
	if verdict.broken != "" {
		warn_err(errf, "%s", verdict.broken)
		code = max(code, 1)
	}
	return
}

// qmd_problem is child_problem for qmd, which colors its output and says what
// it is doing, and prints code, before it names the error.
qmd_problem :: proc(program: string, res: Child_Result, timeout: time.Duration) -> string {
	res := res
	said := without_codes(string(res.stderr))
	res.stderr = transmute([]u8)said
	for line in strings.split_lines_iterator(&said) {
		if strings.has_prefix(line, "error: ") {
			res.stderr = transmute([]u8)line
			break
		}
	}
	return child_problem(program, res, timeout)
}

// without_codes leaves out the terminal's control sequences, "ESC [ ... m".
without_codes :: proc(text: string) -> string {
	b := strings.builder_make(0, len(text))
	for i := 0; i < len(text); i += 1 {
		if strings.has_prefix(text[i:], "\x1b[") {
			i += 2
			for i < len(text) && (text[i] < 0x40 || text[i] > 0x7e) {
				i += 1
			}
			continue
		}
		strings.write_byte(&b, text[i])
	}
	return strings.to_string(b)
}

// count_changes adds up the lines "Indexed: 1 new, 2 updated, 3 unchanged, 0
// removed", one for each collection. known is false without any.
count_changes :: proc(printed: string) -> (changes: int, known: bool) {
	rest := printed
	for line in strings.split_lines_iterator(&rest) {
		if !strings.has_prefix(line, "Indexed: ") {
			continue
		}
		for part in strings.split(line[len("Indexed: "):], ", ") {
			words := strings.fields(part)
			if len(words) != 2 {
				return 0, false
			}
			number, ok := strconv.parse_int(words[0], 10)
			if !ok {
				return 0, false
			}
			if words[1] != "unchanged" {
				changes += number
			}
		}
		known = true
	}
	return
}

// left_without finds the line about chunks that got no embedding, and the
// indented ones after it that name the notes: qmd embed exits with 0 all the
// same.
left_without :: proc(printed: string) -> string {
	rest := without_codes(printed)
	found := make([dynamic]string)
	for line in strings.split_lines_iterator(&rest) {
		if strings.contains(line, "still failed") || (len(found) > 0 && strings.has_prefix(line, "  ")) {
			append(&found, strings.trim_space(sanitize(line)))
		}
	}
	if len(found) == 0 {
		return ""
	}
	return strings.concatenate({PASSAGES_LEFT, strings.join(found[:], "; ")})
}

// embeds_elsewhere says whether qmd embed left the work to another process that
// embeds already, somebody's own qmd embed perhaps. Then it did not ask the
// server, and exits with 0.
embeds_elsewhere :: proc(printed: string) -> bool {
	rest := without_codes(printed)
	for line in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(line, "Another embed process is already running") {
			return true
		}
	}
	return false
}

write_qmd_config :: proc(c: Search_Config, env: Environment, vault: string, vault_fd: linux.Fd, state: string, errf: ^os.File) -> string {
	wiki, why := read_config(vault_fd)
	if why != "" {
		return why
	}
	text: string
	if text, why = qmd_config_text(c, wiki.areas, vault); why != "" {
		return why
	}
	dir: string
	if dir, why = qmd_config_dir(env); why != "" {
		return why
	}
	path := state_file_path(dir, "index.yml")
	there, there_why := read_config_file(path)
	if there_why != "" && os.exists(path) {
		return fmt.tprintf("%s: %s", path, there_why)
	}
	// qmd writes the file anew in its own form, so what this tool wrote last is
	// in the state directory, without the contexts it took over.
	last, last_why := read_config_file(state_file_path(state, LAST_CONFIG_NAME))
	if there_why == "" {
		if last_why == "" && last == text {
			return ""
		}
		if last_why != "" && indexes_elsewhere(there, vault, c.raw.? or_else vault) {
			return fmt.tprintf("%s is not from this tool: move it away", path)
		}
	}
	contexts, told := contexts_of(there, text)
	with_contexts: string
	if with_contexts, why = qmd_config_text(c, wiki.areas, vault, contexts); why == "" {
		why = make_state(dir)
	}
	if why == "" {
		why = make_state(state)
	}
	if why == "" {
		why = replace_state(dir, "index.yml", with_contexts)
	}
	if why == "" && (contexts.global != "" || len(contexts.collections) > 0) {
		dropped: string
		if dropped, why = drop_unreadable(c, dir, state, with_contexts, text); dropped != "" {
			told = dropped
		}
	}
	if why == "" && told != "" {
		warn_err(errf, "a new index.yml for qmd: %s", told)
	}
	if why == "" {
		why = replace_state(state, LAST_CONFIG_NAME, text)
	}
	return why
}

// drop_unreadable asks qmd to load its new configuration. A context that
// somebody wrote in a form that qmd does not write may keep it from that; then
// the file becomes the one without them, the other is kept in the state
// directory, and told says so. qmd can fail for other reasons, a locked database
// for one. So the contexts go only when qmd loads the file without them, and
// else they stay and why is the reason, for the next run to try again.
drop_unreadable :: proc(c: Search_Config, dir, state, with_contexts, without: string) -> (told, why: string) {
	loads :: proc(qmd: string) -> (why: string, failed: bool) {
		loaded := run_child({qmd, "context", "list"}, nil, LOAD_TIMEOUT, MAX_PRINTED)
		failed = loaded.start_error == "" && !loaded.timed_out && !loaded.too_much && loaded.exit_code != 0
		return qmd_problem("qmd context list", loaded, LOAD_TIMEOUT), failed
	}
	cannot, failed := loads(c.qmd)
	if !failed {
		return "", cannot
	}
	if why = replace_state(state, REFUSED_CONFIG_NAME, with_contexts); why != "" {
		return "", why
	}
	if why = replace_state(dir, "index.yml", without); why != "" {
		return "", why
	}
	if still, _ := loads(c.qmd); still != "" {
		if why = replace_state(dir, "index.yml", with_contexts); why == "" {
			why = remove_state(state, REFUSED_CONFIG_NAME)
		}
		if why == "" {
			why = still
		}
		return "", why
	}
	return fmt.tprintf(
			"dropped the contexts, because qmd reads the file only without them: %s; the file with them is %s",
			cannot,
			state_file_path(state, REFUSED_CONFIG_NAME),
		),
		""
}

qmd_config_dir :: proc(env: Environment) -> (dir, why: string) {
	if strings.has_prefix(env.config_home, "/") {
		return strings.concatenate({env.config_home, "/qmd"}), ""
	}
	if env.home == "" {
		return "", "there is no directory for qmd's configuration: set XDG_CONFIG_HOME or HOME"
	}
	return strings.concatenate({env.home, "/.config/qmd"}), ""
}

// indexes_elsewhere says whether one of the collections in a configuration is
// of another directory than the vault and the conversations. Without any it is the one that qmd
// leaves when it is run before the first refresh.
indexes_elsewhere :: proc(config, vault, raw: string) -> bool {
	rest := config
	for line in strings.split_lines_iterator(&rest) {
		entry := strings.trim_space(line)
		if !strings.has_prefix(entry, "path:") {
			continue
		}
		path := strings.trim(entry[len("path:"):], " \"'")
		if path != vault && path != raw {
			return true
		}
	}
	return false
}

// The contexts that a person added with "qmd context add": texts about all
// notes, about a collection or about a part of one, which qmd shows with what it
// finds. Each is held as the lines it takes in index.yml, so that nothing here
// has to know how YAML writes a text.
Contexts :: struct {
	global:      string,
	collections: map[string]string,
}

// contexts_of finds the contexts in the configuration that is there, for the
// new one, new_text. told is "" without any, and else says which are kept and
// which belong to no collection of the new one. qmd writes one key per line, two
// spaces deeper with each level; other depths are read as well.
contexts_of :: proc(there, new_text: string) -> (found: Contexts, told: string) {
	lines := strings.split(strings.trim_suffix(there, "\n"), "\n")
	kept := make([dynamic]string)
	dropped := make([dynamic]string)
	for at := 0; at < len(lines); {
		block := yaml_block(lines[at:])
		at += len(block)
		switch key, holds := yaml_key(block); {
		case key == "global_context" && holds:
			found.global = yaml_moved(block, 0)
		case key == "collections":
			for i := 1; i < len(block); {
				collection := yaml_block(block[i:])
				i += len(collection)
				name, _ := yaml_key(collection)
				for j := 1; j < len(collection); {
					entry := yaml_block(collection[j:])
					j += len(entry)
					if entry_key, entry_holds := yaml_key(entry); entry_key != "context" || !entry_holds {
						continue
					}
					if strings.contains(new_text, strings.concatenate({"\n  ", name, ":\n"})) {
						found.collections[name] = yaml_moved(entry, 4)
						append(&kept, name)
					} else {
						append(&dropped, one_row(sanitize(name)))
					}
				}
			}
		}
	}
	parts := make([dynamic]string)
	of_collections := fmt.tprintf("the contexts of %s", strings.join(kept[:], ", "))
	switch {
	case found.global != "" && len(kept) > 0:
		append(&parts, fmt.tprintf("kept the global context and %s", of_collections))
	case found.global != "":
		append(&parts, "kept the global context")
	case len(kept) > 0:
		append(&parts, fmt.tprintf("kept %s", of_collections))
	}
	if len(dropped) > 0 {
		append(&parts, fmt.tprintf("dropped the contexts of %s: there is no such collection any more", strings.join(dropped[:], ", ")))
	}
	return found, strings.join(parts[:], "; ")
}

// yaml_block is the first of the lines with the deeper ones after it, and the
// empty ones, which can end a text. A remark at its end is not of it.
yaml_block :: proc(lines: []string) -> []string {
	depth := yaml_depth(lines[0])
	end := 1
	for line, i in lines[1:] {
		if strings.trim_space(line) == "" {
			end += 1 if end == i + 1 else 0
			continue
		}
		if yaml_depth(line) > depth {
			end = i + 2
		} else if !strings.has_prefix(strings.trim_space(line), "#") {
			break
		}
	}
	return lines[:end]
}

yaml_depth :: proc(line: string) -> int {
	return len(line) - len(strings.trim_left(line, " "))
}

// yaml_key is the key in a block's first line, and whether it holds anything.
yaml_key :: proc(block: []string) -> (key: string, holds: bool) {
	line := strings.trim_space(block[0])
	colon := strings.index_byte(line, ':')
	if colon < 0 {
		return "", false
	}
	value := strings.trim_space(line[colon + 1:])
	empty := [?]string{"{}", `""`, "''", "null", "~"}
	holds = !has_string(empty[:], value) && (value != "" || len(strings.trim_space(strings.join(block[1:], ""))) > 0)
	return strings.trim(strings.trim_space(line[:colon]), `"'`), holds
}

// yaml_moved is a block as text, moved to begin at depth.
yaml_moved :: proc(block: []string, depth: int) -> string {
	was := yaml_depth(block[0])
	b := strings.builder_make()
	for line in block {
		if strings.trim_space(line) != "" {
			for _ in was ..< depth {
				strings.write_byte(&b, ' ')
			}
		}
		strings.write_string(&b, line[clamp(was - depth, 0, yaml_depth(line)):])
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

DRAWINGS_AND_COPIES :: `"**/*.excalidraw.md", "**/*conflicted copy*"`

qmd_config_text :: proc(c: Search_Config, areas: []string, vault: string, contexts := Contexts{}) -> (text, why: string) {
	for value in ([?]string{vault, c.embed, c.rerank.? or_else "", c.expand.? or_else "", c.raw.? or_else ""}) {
		if strings.contains_any(value, "\"\\") || has_control(value) {
			return "", fmt.tprintf("%q cannot be in qmd's configuration", value)
		}
	}
	searched := make([dynamic]string)
	append(&searched, ..areas)
	append(&searched, ..c.also)
	all := make([dynamic]string)
	append(&all, ..searched[:])
	append(&all, ..c.records)
	for folder in all {
		// A comma parts two patterns, and the rest has a meaning in one.
		if strings.contains_any(folder, "\"\\,*?[]{}()!+@|") {
			return "", fmt.tprintf("the folder %q cannot be searched: its name would be a pattern", folder)
		}
	}

	b := strings.builder_make()
	strings.write_string(&b, QMD_HEADER)
	strings.write_string(&b, contexts.global)
	fmt.sbprintf(&b, "models:\n  embed: \"%s\"\n", c.embed)
	if model, given := c.rerank.?; given {
		fmt.sbprintf(&b, "  rerank: \"%s\"\n", model)
	}
	if model, given := c.expand.?; given {
		fmt.sbprintf(&b, "  generate: \"%s\"\n", model)
	}
	// left_out are the patterns of what another collection holds, each with a
	// comma after it.
	collection :: proc(b: ^strings.Builder, name, vault, pattern, left_out: string, contexts: Contexts, default := false) {
		fmt.sbprintf(b, "  %s:\n    path: \"%s\"\n    pattern: \"%s\"\n", name, vault, pattern)
		fmt.sbprintf(b, "    ignore: [%s%s]\n", left_out, DRAWINGS_AND_COPIES)
		if !default {
			strings.write_string(b, "    includeByDefault: false\n")
		}
		strings.write_string(b, contexts.collections[name])
	}
	patterns :: proc(folders: []string, below: string) -> string {
		list := make([]string, len(folders))
		for folder, i in folders {
			list[i] = strings.concatenate({folder, below})
		}
		return strings.join(list, ",")
	}
	strings.write_string(&b, "collections:\n")
	LEAVE_OUT_ARCHIVES :: `"**/archive/**", `
	LEAVE_OUT_REPORTS :: `"**/reports/**", `
	collection(&b, "wiki", vault, patterns(searched[:], "/**/*.md"), LEAVE_OUT_ARCHIVES + LEAVE_OUT_REPORTS, contexts, true)
	collection(&b, "archive", vault, patterns(all[:], "/**/archive/**/*.md"), "", contexts)
	collection(&b, "reports", vault, patterns(all[:], "/**/reports/**/*.md"), LEAVE_OUT_ARCHIVES, contexts)
	collection(&b, "log", vault, "Log/**/*.md", "", contexts)
	if len(c.records) > 0 {
		collection(&b, "records", vault, patterns(c.records, "/**/*.md"), LEAVE_OUT_ARCHIVES + LEAVE_OUT_REPORTS, contexts)
	}
	if raw, given := c.raw.?; given {
		collection(&b, "raw", raw, "**/*.md", "", contexts)
	}
	return strings.to_string(b), ""
}

// ---------------------------------------------------------------------------
// search

parse_question :: proc(args: []string) -> (q: Question, problem: string) {
	q.number = DEFAULT_NUMBER
	collections := make([dynamic]string)
	i := 0
	options: for ; i < len(args); i += 1 {
		switch args[i] {
		case "--":
			i += 1
			break options
		case "--json":
			q.json = true
		case "-n", "-c":
			if i + 1 >= len(args) {
				return {}, fmt.tprintf("%s needs a value", args[i])
			}
			i += 1
			if args[i - 1] == "-n" {
				ok: bool
				q.number, ok = strconv.parse_int(args[i], 10)
				if !ok || q.number < 1 || q.number > MAX_NUMBER {
					return {}, fmt.tprintf("-n takes a number from 1 to %d, not %s", MAX_NUMBER, args[i])
				}
				continue
			}
			known := COLLECTIONS
			if !has_string(known[:], args[i]) {
				return {}, fmt.tprintf("there is no collection %s", args[i])
			}
			append(&collections, args[i])
		case:
			if strings.has_prefix(args[i], "-") {
				return {}, fmt.tprintf("unknown option %s", args[i])
			}
			break options
		}
	}
	if len(collections) == 0 {
		append(&collections, "wiki")
	}
	q.collections = collections[:]

	// A short question is all keywords, for it may be a name, and no name is
	// found by meaning. In a longer one only a word with a digit is: host7.
	asked := strings.fields(strings.join(args[i:], " "))
	q.name = strings.join(asked, " ")
	short := len(asked) <= SHORT_WORDS
	words := make([dynamic]string)
	keywords := make([dynamic]string)
	for word in asked {
		// qmd takes a word after a dash as one to leave out, and refuses it.
		bare := strings.trim_left(word, "-")
		if bare == "" {
			continue
		}
		append(&words, bare)
		keyword := strings.trim_right_proc(strings.trim_left_proc(bare, is_mark), is_mark)
		if keyword != "" && !strings.contains_rune(keyword, '"') && (short || strings.index_proc(keyword, unicode.is_digit) >= 0) {
			append(&keywords, keyword)
		}
	}
	if len(words) == 0 {
		return {}, "search needs a question"
	}
	q.text = strings.join(words[:], " ")
	q.keywords = strings.join(keywords[:], " ")
	return q, ""
}

// is_mark says whether r is neither a letter nor a digit.
is_mark :: proc(r: rune) -> bool {
	return !unicode.is_letter(r) && !unicode.is_number(r)
}

search_notes :: proc(p: Parsed, env: Environment, out, errf: ^os.File) -> int {
	c, why := read_search_config(p.search)
	dir: string
	if why == "" {
		dir, why = qmd_config_dir(env)
	}
	if why == "" && !os.exists(state_file_path(dir, "index.yml")) {
		why = "there is no search index yet: refresh makes it"
	}
	if why != "" {
		warn_err(errf, "%s", why)
		return 1
	}
	q := p.question
	document := strings.concatenate({"vec: ", q.text})
	if model, given := c.model.?; given {
		started := time.tick_now()
		text, no_text := guess(model, q.name)
		told: string
		if no_text == "" {
			// qmd gives twice the weight to the keywords' notes, and to the first
			// line's when there are none: here the guess. It does not expand a
			// question with such lines by its own model.
			document = strings.concatenate({"hyde: ", text, "\n", document})
			told = fmt.tprintf("model %.1f s", time.duration_seconds(time.tick_since(started)))
		} else {
			told = strings.concatenate({"plain: ", no_text})
		}
		if why = log_search(p, env, told, q.name); why != "" {
			warn_err(errf, "%s", why)
		}
	}
	if q.keywords != "" {
		document = strings.concatenate({document, "\nlex: ", q.keywords})
	}
	// All it can give, to find a note by its name among them.
	number := q.number if q.json else MAX_NUMBER
	args := make([dynamic]string)
	append(&args, c.qmd, "query", document, "--no-rerank", "--json", "-n", fmt.tprintf("%d", number))
	for name in q.collections {
		append(&args, "-c", name)
	}
	res := run_child(args[:], nil, QUERY_TIMEOUT, MAX_PRINTED)
	if why = qmd_problem("qmd query", res, QUERY_TIMEOUT); why != "" {
		warn_err(errf, "%s", why)
		return 1
	}
	if q.json {
		fmt.fprint(out, string(res.stdout))
		return 0
	}
	paths, known := found_paths(string(res.stdout))
	if !known {
		warn_err(errf, "qmd query did not say what it found")
		return 1
	}
	found := make([dynamic]string)
	for path in paths {
		_, name := split_note_path(path)
		if strings.equal_fold(stem_of(name), q.name) {
			inject_at(&found, 0, path)
		} else {
			append(&found, path)
		}
	}
	for path in found[:min(len(found), q.number)] {
		fmt.fprintln(out, path)
	}
	return 0
}

// found_paths reads the notes from what qmd query --json prints, a list of
// objects whose "file" is "qmd://COLLECTION/PATH". known is false for anything
// else. qmd's --files is shorter, but there a context follows the path after a
// comma, and both may hold any character.
found_paths :: proc(printed: string) -> (paths: []string, known: bool) {
	value, err := json.parse_string(printed, .JSON, true)
	list, is_list := value.(json.Array)
	if err != nil || !is_list {
		return nil, false
	}
	paths = make([]string, len(list))
	for item, i in list {
		note, _ := item.(json.Object)
		file, _ := note["file"].(json.String)
		address := strings.trim_prefix(file, "qmd://")
		slash := strings.index_byte(address, '/')
		if len(address) == len(file) || slash < 0 {
			return nil, false
		}
		paths[i] = address[slash + 1:]
	}
	return paths, true
}
