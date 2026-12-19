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

Config :: struct {
	areas:   []string,
	closed:  []string, // paths in the vault
	counted: []Counted,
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
	if why = keys_problem(object, {"areas", "closed", "counted"}); why != "" {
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
		if problem := folder_problem(area); problem != "" {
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
	c.counted, why = counted_list(object)
	return c, why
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
