// What the vault says about itself: .ravnix-wiki.json at its root.
package ravnix_wiki

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:sys/linux"
import "core:unicode"
import "core:unicode/utf8"

CONFIG_NAME :: ".ravnix-wiki.json"

// A type of note that is counted in a hub's block instead of listed.
Counted :: struct {
	type: string,
	one:  string,
	many: string,
}

// A subject with a page of its own in Topics/.
Topic :: struct {
	name:     string,
	sentence: string, // what it is about, for the embedding server alone
	also:     []string, // the names of notes that are listed whatever their text
	not:      []string, // and of those that never are
}

Config :: struct {
	areas:   []string,
	closed:  []string, // paths in the vault
	counted: []Counted,
	listed:  []string, // root folders that are no areas, one line each in Index.md
	topics:  []Topic,
	// Why there are none, for the step topics alone: a wrong word there must not
	// stop the index and the hubs.
	topics_why: string,
}

// read_config gives the vault's configuration, or the reason there is none.
// A configuration that is wrong in one place is wrong as a whole: a list of
// closed folders that is half read would open the other half.
read_config :: proc(vault_fd: linux.Fd) -> (c: Config, why: string) {
	text, exists, problem := read_file_at(vault_fd, CONFIG_NAME, context.allocator)
	if problem != "" {
		return {}, fmt.tprintf("%s: %s", CONFIG_NAME, problem)
	}
	if !exists {
		return {}, fmt.tprintf("the vault has no %s", CONFIG_NAME)
	}
	if c, problem = parse_config(text); problem != "" {
		return {}, fmt.tprintf("%s: %s", CONFIG_NAME, problem)
	}
	return c, ""
}

parse_config :: proc(text: string) -> (c: Config, why: string) {
	if !utf8.valid_string(text) {
		return {}, "it is not UTF-8"
	}
	value, err := json.parse_string(text, .JSON)
	if err != nil {
		return {}, fmt.tprintf("it is no valid JSON (%v)", err)
	}
	object, is_object := value.(json.Object)
	if !is_object {
		return {}, "it holds no object"
	}
	if why = keys_problem(object, {"areas", "closed", "counted"}, {"topics", "listed"}); why != "" {
		return {}, why
	}
	if c.areas, why = string_list(object, "areas"); why != "" {
		return {}, why
	}
	if len(c.areas) == 0 {
		return {}, "areas names no folder"
	}
	for area, i in c.areas {
		if strings.contains_rune(area, '/') {
			return {}, fmt.tprintf("the area %q is not one folder name", area)
		}
		if problem := searched_root_problem(area); problem != "" {
			return {}, fmt.tprintf("the area %q: %s", area, problem)
		}
		if area == "Topics" || area == "Log" {
			return {}, fmt.tprintf("%s is no area: this tool writes there itself", area)
		}
		if has_string(c.areas[:i], area) {
			return {}, fmt.tprintf("the area %q is named twice", area)
		}
	}
	if c.closed, why = string_list(object, "closed"); why != "" {
		return {}, why
	}
	for folder in c.closed {
		parts := strings.split(folder, "/", context.temp_allocator)
		if len(parts) < 2 || !has_string(c.areas, parts[0]) {
			return {}, fmt.tprintf("the closed folder %q is not below an area", folder)
		}
		for part in parts {
			if problem := folder_problem(part); problem != "" {
				return {}, fmt.tprintf("the closed folder %q: %s", folder, problem)
			}
		}
	}
	if c.counted, why = counted_list(object); why != "" {
		return {}, why
	}
	if "listed" in object {
		if c.listed, why = listed_list(object, c.areas); why != "" {
			return {}, why
		}
	}
	if c.topics, why = topic_list(object); why != "" {
		c.topics, c.topics_why = nil, fmt.tprintf("%s: %s", CONFIG_NAME, why)
	}
	return c, ""
}

// keys_problem says which key is missing or unknown.
keys_problem :: proc(object: json.Object, keys: []string, optional: []string = nil) -> string {
	for key in keys {
		if key not_in object {
			return fmt.tprintf("the key %q is missing", key)
		}
	}
	first := ""
	if len(object) > len(keys) {
		for key in object {
			if !has_string(keys, key) && !has_string(optional, key) && (first == "" || key < first) {
				first = key
			}
		}
	}
	return fmt.tprintf("the key %q is unknown", first) if first != "" else ""
}

string_list :: proc(object: json.Object, key: string) -> (list: []string, why: string) {
	array, is_array := object[key].(json.Array)
	if !is_array {
		return nil, fmt.tprintf("%s is no list", key)
	}
	list = make([]string, len(array))
	for item, i in array {
		text, is_string := item.(json.String)
		if !is_string {
			return nil, fmt.tprintf("%s holds something that is no text", key)
		}
		list[i] = text
	}
	return list, ""
}

// listed_list reads the root folders that are no areas but have a line in the
// index. A folder is named as an area is, and nothing else.
listed_list :: proc(object: json.Object, areas: []string) -> (list: []string, why: string) {
	if list, why = string_list(object, "listed"); why != "" {
		return nil, why
	}
	for name, i in list {
		if strings.contains_rune(name, '/') {
			return nil, fmt.tprintf("the listed folder %q is not one folder name", name)
		}
		if problem := folder_problem(name); problem != "" {
			return nil, fmt.tprintf("the listed folder %q: %s", name, problem)
		}
		if name == "Topics" || name == "Log" {
			return nil, fmt.tprintf("%s is not to be listed: this tool writes there itself", name)
		}
		if has_string(areas, name) {
			return nil, fmt.tprintf("the listed folder %q is an area", name)
		}
		if has_string(list[:i], name) {
			return nil, fmt.tprintf("the folder %q is listed twice", name)
		}
	}
	return list, ""
}

counted_list :: proc(object: json.Object) -> (list: []Counted, why: string) {
	array, is_array := object["counted"].(json.Array)
	if !is_array {
		return nil, "counted is no list"
	}
	list = make([]Counted, len(array))
	for item, i in array {
		entry, is_object := item.(json.Object)
		if !is_object {
			return nil, "counted holds something that is no object"
		}
		if problem := keys_problem(entry, {"type", "one", "many"}); problem != "" {
			return nil, fmt.tprintf("counted: %s", problem)
		}
		words: [3]string
		for key, k in ([3]string{"type", "one", "many"}) {
			text, is_string := entry[key].(json.String)
			if !is_string || strings.trim_space(text) == "" {
				return nil, fmt.tprintf("counted: %s is no text", key)
			}
			// They go into a line of the block as they are.
			if has_control(text) || holds_comment(text) {
				return nil, fmt.tprintf("counted: %s is not plain text on one line", key)
			}
			words[k] = text
		}
		list[i] = Counted{type = words[0], one = words[1], many = words[2]}
		for earlier in list[:i] {
			if earlier.type == list[i].type {
				return nil, fmt.tprintf("the type %q is counted twice", earlier.type)
			}
		}
	}
	return list, ""
}

topic_list :: proc(object: json.Object) -> (list: []Topic, why: string) {
	value, given := object["topics"]
	if !given {
		return nil, ""
	}
	array, is_array := value.(json.Array)
	if !is_array {
		return nil, "topics is no list"
	}
	list = make([]Topic, len(array))
	for item, i in array {
		entry, is_object := item.(json.Object)
		if !is_object {
			return nil, "topics holds something that is no object"
		}
		if problem := keys_problem(entry, {"name", "sentence"}, {"also", "not"}); problem != "" {
			return nil, fmt.tprintf("topics: %s", problem)
		}
		topic: Topic
		for field in ([]struct {
				key: string,
				to:  ^string,
			}{{"name", &topic.name}, {"sentence", &topic.sentence}}) {
			text, is_string := entry[field.key].(json.String)
			if !is_string || strings.trim_space(text) == "" {
				return nil, fmt.tprintf("topics: %s is no text", field.key)
			}
			if has_control(text) || holds_comment(text) {
				return nil, fmt.tprintf("topics: %s is not plain text on one line", field.key)
			}
			field.to^ = text
		}
		// It is the name of the page, and stands in its frontmatter in quotes.
		if note_name_problem(strings.concatenate({topic.name, ".md"}), topic.name) != "" || strings.contains_rune(topic.name, '"') {
			return nil, fmt.tprintf("the topic %q is no name for a note", topic.name)
		}
		for field in ([]struct {
				key: string,
				to:  ^[]string,
			}{{"also", &topic.also}, {"not", &topic.not}}) {
			if field.key in entry {
				if field.to^, why = string_list(entry, field.key); why != "" {
					return nil, fmt.tprintf("the topic %s: %s", topic.name, why)
				}
			}
		}
		for list in ([2][]string{topic.also, topic.not}) {
			for name in list {
				// It goes into the log note as code when the note is gone.
				if note_name_problem(strings.concatenate({name, ".md"}), name) != "" || holds_comment(name) || strings.contains_rune(name, '`') {
					return nil, fmt.tprintf("the topic %s: %q is no name for a note", topic.name, name)
				}
			}
		}
		for name in topic.also {
			if has_string(topic.not, name) {
				return nil, fmt.tprintf("the topic %s names %q in also and in not", topic.name, name)
			}
		}
		for earlier in list[:i] {
			if earlier.name == topic.name {
				return nil, fmt.tprintf("the topic %q is named twice", topic.name)
			}
		}
		list[i] = topic
	}
	return list, ""
}

// folder_problem says why a folder's name cannot be part of a hub's path.
folder_problem :: proc(name: string) -> string {
	switch {
	case name == "":
		return "a folder's name is empty"
	case name[0] == '.':
		return "a folder's name starts with a dot"
	case name == ARCHIVE:
		return "it is in an archive"
	case strings.contains_rune(name, '/'):
		return "a folder's name holds a slash"
	case !utf8.valid_string(name):
		return "invalid UTF-8"
	case has_control(name):
		return "a control character"
	}
	return ""
}

// searched_root_problem is folder_problem for a folder at the vault's root that
// the collection wiki has. That one leaves out every folder named reports, and
// the collection reports wants one below such a root.
searched_root_problem :: proc(name: string) -> string {
	return "it is a folder of reports, whose notes no collection would have" if name == "reports" else folder_problem(name)
}

has_control :: proc(text: string) -> bool {
	for r in text {
		if unicode.is_control(r) {
			return true
		}
	}
	return false
}

// hub_shape_problem says why path cannot be a hub in any vault: it is not
// AREA/…/NAME/NAME.md.
hub_shape_problem :: proc(path: string) -> string {
	parts := strings.split(path, "/", context.temp_allocator)
	last := len(parts) - 1
	if last < 1 {
		return fmt.tprintf("%q is not an allowed path", path)
	}
	for part in parts[:last] {
		if problem := folder_problem(part); problem != "" {
			return fmt.tprintf("%q is not an allowed path: %s", path, problem)
		}
	}
	if problem := note_name_problem(parts[last], path); problem != "" {
		return problem
	}
	if stem_of(parts[last]) != parts[last - 1] {
		return fmt.tprintf("%q is not an allowed path: it is not the note of its folder", path)
	}
	return ""
}

// hub_path_problem says why a step may not write a block into path in this
// run's vault.
hub_path_problem :: proc(r: ^Run, path: string) -> string {
	if r.config_why != "" {
		return r.config_why
	}
	if problem := hub_shape_problem(path); problem != "" {
		return problem
	}
	if !has_string(r.config.areas, path[:strings.index_byte(path, '/')]) {
		return fmt.tprintf("%q is not an allowed path: it is in no area", path)
	}
	folder, _ := split_note_path(path)
	if is_closed(r.config, folder) {
		return fmt.tprintf("%q is not an allowed path: the folder is closed", path)
	}
	return ""
}

// is_closed says whether folder is a closed one or below one.
is_closed :: proc(c: Config, folder: string) -> bool {
	for closed in c.closed {
		if strings.has_prefix(folder, closed) && (len(folder) == len(closed) || folder[len(closed)] == '/') {
			return true
		}
	}
	return false
}
