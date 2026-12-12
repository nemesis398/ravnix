// The config file, JSON (README.md, "The config"), and the checks of its
// names that refuse a run before any host.
package ravnix_restic_job

import "core:encoding/json"
import "core:fmt"
import "core:io"
import "core:os"
import "core:strings"

Config :: struct {
	hosts:           []string,
	estate_names:    []string,
	data_dir:        string,
	state_dir:       string,
	secrets_dir:     string,
	internxt_remote: string,
	retention:       string,
	stale_hours:     int,
	// The free space Internxt must keep and the line below which the run
	// warns, in GiB; 0 is no limit (README.md, "The free space").
	min_free_gib:    int,
	warn_free_gib:   int,
}

DEFAULT_STALE_HOURS :: 48
MAX_CONFIG_BYTES :: 1 << 20
// restic and hostnames stop well short of this.
MAX_NAME :: 253
MAX_FREE_GIB :: 1 << 20

KEYS :: [?]string{"hosts", "estate_names", "data_dir", "state_dir", "secrets_dir", "internxt_remote", "retention", "stale_hours", "min_free_gib", "warn_free_gib"}

// read_config reads and checks the config at path. why is "" when it is
// fine, else what is wrong, naming the key.
read_config :: proc(path: string) -> (cfg: Config, why: string) {
	data, rwhy := read_bounded(path, MAX_CONFIG_BYTES)
	if rwhy != "" {
		return cfg, rwhy
	}
	value, err := json.parse_string(string(data), parse_integers = true)
	if err != nil {
		return cfg, fmt.aprintf("%s is not JSON (%v)", path, err)
	}
	obj, is_obj := value.(json.Object)
	if !is_obj {
		return cfg, fmt.aprintf("%s is not a JSON object", path)
	}
	known := KEYS
	for key in obj {
		found := false
		for k in known {
			found ||= k == key
		}
		if !found {
			return cfg, fmt.aprintf("%s: unknown key %q; the keys are %s", path, key, strings.join(known[:], ", "))
		}
	}
	ok: bool
	if cfg.hosts, why = names(obj, "hosts"); why != "" {
		return cfg, fmt.aprintf("%s: %s", path, why)
	}
	if cfg.estate_names, why = names(obj, "estate_names"); why != "" {
		return cfg, fmt.aprintf("%s: %s", path, why)
	}
	fields := [?]struct {
		key:  string,
		into: ^string,
		what: string,
	} {
		{"data_dir", &cfg.data_dir, "a directory"},
		{"state_dir", &cfg.state_dir, "a directory"},
		{"secrets_dir", &cfg.secrets_dir, "a directory"},
		{"internxt_remote", &cfg.internxt_remote, "an rclone remote, as REMOTE:PATH"},
		{"retention", &cfg.retention, "the path of ravnix-retention"},
	}
	for field in fields {
		v, present := obj[field.key]
		if !present {
			return cfg, fmt.aprintf("%s: %s is missing", path, field.key)
		}
		field.into^, ok = v.(json.String)
		if !ok || field.into^ == "" || strings.contains_rune(field.into^, 0) {
			return cfg, fmt.aprintf("%s: %s must be %s, as a string that is not empty", path, field.key, field.what)
		}
	}
	cfg.stale_hours = DEFAULT_STALE_HOURS
	if v, present := obj["stale_hours"]; present {
		n, is_int := v.(json.Integer)
		if !is_int || n <= 0 || n > 24 * 365 {
			return cfg, fmt.aprintf("%s: stale_hours must be a whole number of hours, from 1 to 8760", path)
		}
		cfg.stale_hours = int(n)
	}
	limits := [?]struct {
		key:  string,
		into: ^int,
	}{{"min_free_gib", &cfg.min_free_gib}, {"warn_free_gib", &cfg.warn_free_gib}}
	for limit in limits {
		if v, present := obj[limit.key]; present {
			n, is_int := v.(json.Integer)
			if !is_int || n < 0 || n > MAX_FREE_GIB {
				return cfg, fmt.aprintf("%s: %s must be a whole number of GiB, from 0 to %d", path, limit.key, MAX_FREE_GIB)
			}
			limit.into^ = int(n)
		}
	}
	if cfg.warn_free_gib != 0 && cfg.warn_free_gib < cfg.min_free_gib {
		return cfg, fmt.aprintf("%s: warn_free_gib (%d) is below min_free_gib (%d), so the warning would never come before the stop; give a larger one, or 0 for none", path, cfg.warn_free_gib, cfg.min_free_gib)
	}
	return cfg, ""
}

names :: proc(obj: json.Object, key: string) -> (out: []string, why: string) {
	v, present := obj[key]
	if !present {
		return nil, fmt.aprintf("%s is missing", key)
	}
	arr, is_arr := v.(json.Array)
	if !is_arr {
		return nil, fmt.aprintf("%s must be a list of names", key)
	}
	out = make([]string, len(arr))
	for item, i in arr {
		s, is_str := item.(json.String)
		if !is_str {
			return nil, fmt.aprintf("%s must be a list of names, and item %d is not a string", key, i + 1)
		}
		out[i] = s
	}
	return out, ""
}

// check_names refuses a host name that is not a plain name, the name
// internxt, a host named twice, and a host that is one of the estate's own
// names (README.md, "The
// hosts it knows"). why is "" when the names are fine.
check_names :: proc(cfg: ^Config) -> (why: string) {
	for h in cfg.hosts {
		if w := check_name(h); w != "" {
			return fmt.aprintf("hosts: %s", w)
		}
	}
	for h in cfg.hosts {
		if h == "internxt" {
			return "the host name internxt is refused: its password file would be secrets_dir/internxt.pass, the Internxt repository's"
		}
	}
	for h, i in cfg.hosts {
		for other in cfg.hosts[:i] {
			if other == h {
				return fmt.aprintf("%s is listed twice in hosts: two machines under one name would be pruned as one", h)
			}
		}
	}
	for h in cfg.hosts {
		for e in cfg.estate_names {
			if e == h {
				return fmt.aprintf("%s is one of the estate's own names (estate_names): another job backs up under it into the Internxt repository", h)
			}
		}
	}
	return ""
}

// check_name says what is wrong with a host name, "" when nothing: it names
// a file and a directory and goes into restic's arguments, so it is letters,
// digits, dots, dashes and underscores, not starting with a dot or a dash.
check_name :: proc(name: string) -> string {
	if name == "" {
		return "a host name is empty"
	}
	if len(name) > MAX_NAME {
		return fmt.aprintf("the host name %.20q... is longer than %d bytes", name, MAX_NAME)
	}
	if name[0] == '.' || name[0] == '-' {
		return fmt.aprintf("the host name %q starts with %c", name, name[0])
	}
	for c in transmute([]u8)name {
		switch c {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '.', '-', '_':
		case:
			return fmt.aprintf("the host name %q holds a character other than letters, digits, '.', '-' and '_'", name)
		}
	}
	return ""
}

// read_bounded reads the file at path, up to limit bytes: a larger one, or
// one that never ends (a device), is refused once the limit is passed.
read_bounded :: proc(path: string, limit: int) -> (data: []u8, why: string) {
	f, err := os.open(path)
	if err != nil {
		return nil, fmt.aprintf("cannot read %s: %s", path, os.error_string(err))
	}
	defer os.close(f)
	buf := make([]u8, limit + 1)
	n := 0
	for n < len(buf) {
		got, rerr := os.read(f, buf[n:])
		n += got
		if rerr == io.Error.EOF || (rerr == nil && got == 0) {
			break
		}
		if rerr != nil {
			return nil, fmt.aprintf("cannot read %s: %s", path, os.error_string(rerr))
		}
	}
	if n > limit {
		return nil, fmt.aprintf("%s is larger than %d KiB", path, limit / 1024)
	}
	return buf[:n], ""
}
