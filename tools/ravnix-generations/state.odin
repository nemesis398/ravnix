// The state: what changed in a system and how many hours it worked, by its
// store path, in /var/lib/ravnix/generations.json:
//
//   {"systems": {"<store path>": {"note": "…", "hours": N}}}
package ravnix_generations

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"

STATE_DIR :: "/var/lib/ravnix"
STATE_NAME :: "generations.json"
MAX_HOURS :: 1_000_000_000

System :: struct {
	note:  string `json:"note"`,
	hours: i64 `json:"hours"`,
}

State :: map[string]System

// load_state reads the state. A missing file is an empty state with found
// false. why says that the file is there and cannot be used; broken is true
// when that is for what it holds, so a new one can take its place.
load_state :: proc(env: ^Env) -> (state: State, found: bool, why: Why) {
	state, found, _, why = load_state_file(env)
	return
}

load_state_file :: proc(env: ^Env) -> (state: State, found, broken: bool, why: Why) {
	path := strings.concatenate({env.root, STATE_DIR, "/", STATE_NAME})
	data, err := os.read_entire_file(path, context.allocator)
	if err == .Not_Exist {
		return
	}
	found = true
	if err != nil {
		return nil, true, false, fmt.aprintf("cannot read %s: %s", path, os.error_string(err))
	}
	ok: bool
	if state, ok = parse_state(data); !ok {
		return nil, true, true, fmt.aprintf("%s is %s", path, "empty" if len(data) == 0 else "broken")
	}
	return
}

parse_state :: proc(data: []u8) -> (state: State, ok: bool) {
	value, err := json.parse(data, parse_integers = true)
	if err != nil {
		return
	}
	root := value.(json.Object) or_return
	systems := root["systems"].(json.Object) or_return
	result := make(State)
	for path, v in systems {
		fields := v.(json.Object) or_return
		s: System
		if text, has := fields["note"]; has {
			s.note = text.(json.String) or_return
		}
		if hours, has := fields["hours"]; has {
			s.hours = hours.(json.Integer) or_return
			if s.hours < 0 || s.hours > MAX_HOURS {
				return
			}
		}
		result[path] = s
	}
	return result, true
}

save_state :: proc(env: ^Env, state: State) -> (why: Why) {
	data, err := json.marshal(
		struct {
			systems: State `json:"systems"`,
		}{state},
		{pretty = true, use_spaces = true, spaces = 2, sort_maps_by_key = true},
	)
	if err != nil {
		return fmt.aprintf("cannot write the state as JSON: %v", err)
	}
	dir := strings.concatenate({env.root, STATE_DIR})
	// Everyone may read it: prune --dry-run needs no root.
	return replace_file(dir, STATE_NAME, STATE_NAME + ".tmp", data, 0o644, true)
}

// change_state gives the system at path a note, unless it is "", and more
// hours. A broken file is moved aside and a new one started.
change_state :: proc(env: ^Env, path, text: string, hours: i64) -> (why: Why) {
	lock := lock_state(env) or_return
	defer linux.close(lock)
	state, _, broken, lwhy := load_state_file(env)
	if broken {
		file := strings.concatenate({env.root, STATE_DIR, "/", STATE_NAME})
		aside := strings.concatenate({file, ".broken"})
		if err := os.rename(file, aside); err != nil {
			return fmt.aprintf("%s, and it cannot be moved aside: %s", lwhy, os.error_string(err))
		}
		complain(env, "%s; it is now %s, and a new one starts", lwhy, aside)
	} else if lwhy != nil {
		return lwhy
	}
	if state == nil {
		state = make(State)
	}
	s := state[path]
	if text != "" {
		s.note = text
	}
	s.hours = min(s.hours + hours, MAX_HOURS)
	state[path] = s
	return save_state(env, state)
}

// forget_systems removes the systems that are no generation any more.
forget_systems :: proc(env: ^Env) -> (why: Why) {
	lock := lock_state(env) or_return
	defer linux.close(lock)
	gens, _ := read_generations(env) or_return
	state, _ := load_state(env) or_return
	left := make(State)
	for g in gens {
		if s, ok := state[g.path]; ok {
			left[g.path] = s
		}
	}
	if len(left) == len(state) {
		return nil
	}
	return save_state(env, left)
}

// lock_state makes the state's directory and waits for its lock, which the
// caller closes. It is also held while titles are written. Only root opens
// the lock file, so nobody else can hold up a switch.
lock_state :: proc(env: ^Env) -> (lock: linux.Fd, why: Why) {
	dir := strings.concatenate({env.root, STATE_DIR})
	if !os.is_directory(dir) {
		if err := os.make_directory_all(dir, os.perm(0o755)); err != nil && err != .Exist {
			return -1, fmt.aprintf("cannot make %s: %s", dir, os.error_string(err))
		}
	}
	path := strings.concatenate({dir, "/generations.lock"})
	fd, e := linux.open(strings.clone_to_cstring(path), {.RDWR, .CREAT, .CLOEXEC, .NOFOLLOW}, {.IRUSR, .IWUSR})
	if e != .NONE {
		return -1, fmt.aprintf("cannot open %s: %v", path, e)
	}
	for {
		e = linux.flock(fd, {.EX})
		if e == .NONE {
			return fd, nil
		}
		if e != .EINTR {
			linux.close(fd)
			return -1, fmt.aprintf("cannot lock %s: %v", path, e)
		}
	}
}

// replace_file writes data to dir/name by way of dir/tmp, so that name holds
// the old content or the new one and nothing else, whenever the power goes.
// why is nil or what failed; then name is as it was and tmp is gone.
replace_file :: proc(dir, name, tmp: string, data: []u8, mode: u32, set_mode: bool) -> (why: Why) {
	from := strings.clone_to_cstring(strings.concatenate({dir, "/", tmp}))
	to := strings.clone_to_cstring(strings.concatenate({dir, "/", name}))
	fd, e := linux.open(from, {.WRONLY, .CREAT, .TRUNC, .CLOEXEC, .NOFOLLOW}, transmute(linux.Mode)mode)
	if e != .NONE {
		return fmt.aprintf("cannot write %s: %v", from, e)
	}
	for rest := data; len(rest) > 0 && e == .NONE; {
		n: int
		n, e = linux.write(fd, rest)
		if e == .EINTR {
			e = .NONE
			continue
		}
		rest = rest[max(n, 0):]
	}
	if e == .NONE && set_mode {
		e = linux.fchmod(fd, transmute(linux.Mode)mode)
	}
	if e == .NONE {
		e = linux.fsync(fd)
	}
	if ce := linux.close(fd); e == .NONE {
		e = ce
	}
	if e == .NONE {
		e = linux.rename(from, to)
	}
	if e != .NONE {
		linux.unlink(from)
		return fmt.aprintf("cannot write %s: %v", to, e)
	}
	return nil
}
