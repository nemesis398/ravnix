// The configuration, which the module ravnix.ask writes.
package ask

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import "core:unicode"
import "core:unicode/utf8"

CONFIG_PATH :: "/etc/xdg/ravnix/ask.json"

// The programs of every host that runs ask. default.nix sets them to store
// paths; a bare name is looked up on PATH.
CURL :: #config(CURL, "curl")
TIMEOUT :: #config(TIMEOUT, "timeout") // of coreutils

Config :: struct {
	wiki:       string, // the program ravnix-wiki
	search:     string, // its configuration of the search
	vault:      string,
	model_url:  string, // without /v1, and always on this machine
	searx:      Maybe(string), // the program that asks SearXNG
	open:       string, // the program that opens a link
	// Only the tests and the bench set these.
	nvidia_smi: string,
	journalctl: string,
	refresh:    time.Duration, // the limit of a refresh before a search; 0: none is made
	silence:    time.Duration, // how long the model may say nothing
	think:      bool, // whether the model thinks before it answers
}

read_config :: proc(path: string) -> (c: Config, why: string) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		return {}, fmt.tprintf("%s: %s", path, os.error_string(err))
	}
	if c, why = parse_config(string(data)); why != "" {
		return {}, fmt.tprintf("%s: %s", path, why)
	}
	return c, ""
}

parse_config :: proc(text: string) -> (c: Config, why: string) {
	if !utf8.valid_string(text) {
		return {}, "it is not UTF-8"
	}
	value, err := json.parse_string(text, .JSON, true)
	object, is_object := value.(json.Object)
	if err != nil || !is_object {
		return {}, "it holds no JSON object"
	}
	known := []string{"wiki", "search", "vault", "modelUrl", "searx", "open", "nvidiaSmi", "journalctl", "refreshMs", "silenceMs", "think"}
	keys: for key in object {
		for name in known {
			if key == name {
				continue keys
			}
		}
		return {}, fmt.tprintf("there is no key %q", key)
	}
	c.wiki = text_field(object, "wiki", &why)
	c.search = text_field(object, "search", &why)
	c.vault = text_field(object, "vault", &why)
	c.model_url = strings.trim_right(text_field(object, "modelUrl", &why), "/")
	c.open = text_field(object, "open", &why)
	if _, is_null := object["searx"].(json.Null); !is_null {
		c.searx = text_field(object, "searx", &why)
	}
	c.nvidia_smi = text_field(object, "nvidiaSmi", &why) if "nvidiaSmi" in object else "nvidia-smi"
	c.journalctl = text_field(object, "journalctl", &why) if "journalctl" in object else "journalctl"
	c.refresh = duration_field(object, "refreshMs", 5 * time.Second, &why)
	// The unit of the server may take two minutes to start.
	c.silence = duration_field(object, "silenceMs", 150 * time.Second, &why)
	c.think = bool_field(object, "think", false, &why)
	if why == "" && !is_on_this_machine(c.model_url) {
		why = "modelUrl is not http://127.0.0.1:PORT, and the notes stay on this machine"
	}
	return c, why
}

is_on_this_machine :: proc(url: string) -> bool {
	START :: "http://127.0.0.1:"
	if !strings.has_prefix(url, START) || len(url) > len(START) + len("65535") {
		return false
	}
	port := 0
	for c in transmute([]u8)url[len(START):] {
		if c < '0' || c > '9' {
			return false
		}
		port = port * 10 + int(c - '0')
	}
	return port >= 1 && port <= 65535
}

// text_field and duration_field read one key, and give its problem to why
// when it is the first.
text_field :: proc(object: json.Object, key: string, why: ^string) -> string {
	text, is_text := object[key].(json.String)
	if why^ == "" && (!is_text || strings.trim_space(text) == "" || strings.index_proc(text, unicode.is_control) >= 0) {
		why^ = fmt.tprintf("%s is not plain text on one line", key)
	}
	return text
}

duration_field :: proc(object: json.Object, key: string, default: time.Duration, why: ^string) -> time.Duration {
	if key not_in object {
		return default
	}
	number, is_whole := object[key].(json.Integer)
	if why^ == "" && (!is_whole || number < 0 || number > 600_000) {
		why^ = fmt.tprintf("%s is no whole number from 0 to 600000", key)
	}
	return time.Duration(number) * time.Millisecond
}

bool_field :: proc(object: json.Object, key: string, default: bool, why: ^string) -> bool {
	if key not_in object {
		return default
	}
	value, is_bool := object[key].(json.Boolean)
	if why^ == "" && !is_bool {
		why^ = fmt.tprintf("%s is not true or false", key)
	}
	return bool(value)
}
