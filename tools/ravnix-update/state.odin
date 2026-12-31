// The state file and the lock in the state directory
// ($XDG_STATE_HOME/ravnix/update/): where a run stands, so the next one
// can resume it, and the flock that keeps two runs apart.
package ravnix_update

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:sys/linux"

STATE_FILE :: "state.json"
LOCK_FILE :: "state.lock"

Step :: enum {
	Preflight,
	Bump,
	Baselines,
	Build,
	Merge,
	Pin,
	Ask,
}

State :: struct {
	step:       Step,
	branch:     string,
	pr:         int,
	pushed_sha: string,
	pushed_at:  i64,
	// When bump last updated the inputs on branch, in seconds since 1970.
	// 0, as in the state of an older tool, counts as long ago.
	bumped_at:  i64,
	// merged is set once GitHub took the merge of pr, so a resume only
	// brings main up.
	merged:     bool,
	// merging is set while main is merged into branch: a merge that a Ctrl-C
	// left under way is then this tool's, and a resume takes it back.
	merging:    bool,
	// The files the tool is about to write, saved before the first write and
	// empty once they are committed, found unchanged or taken back: what a
	// Ctrl-C leaves changed is then this tool's, and a resume takes it back.
	writing:    []string,
	// The pin commits this tool made on the private main and has not pushed:
	// only the others are asked about before a push.
	pins:       []string,
	// The summary of step 4 as it was printed, for step 7 to show again,
	// also after a resume.
	summary:    string,
	log:        string,
}

// state_dir is $XDG_STATE_HOME/ravnix/update, or the same under
// ~/.local/state.
state_dir :: proc(allocator := context.allocator) -> string {
	base := os.get_env("XDG_STATE_HOME", allocator)
	if base == "" {
		base, _ = filepath.join({os.get_env("HOME", allocator), ".local", "state"}, allocator)
	}
	dir, _ := filepath.join({base, "ravnix", "update"}, allocator)
	return dir
}

// load_state reads the state of dir; found is false when there is none. The
// error is "" when it is fine.
load_state :: proc(dir: string, allocator := context.allocator) -> (st: State, found: bool, err: string) {
	path, _ := filepath.join({dir, STATE_FILE}, context.temp_allocator)
	data, rerr := os.read_entire_file(path, context.temp_allocator)
	if rerr != nil {
		if rerr == os.General_Error.Not_Exist {
			return {}, false, ""
		}
		return {}, false, fmt.aprintf("cannot read %s: %s", path, os.error_string(rerr), allocator = allocator)
	}
	if uerr := json.unmarshal(data, &st, allocator = allocator); uerr != nil {
		return {}, false, fmt.aprintf("%s: bad JSON: %v", path, uerr, allocator = allocator)
	}
	return st, true, ""
}

// save_state writes the state of dir, making dir.
save_state :: proc(dir: string, st: State) -> bool {
	data, err := json.marshal(st, {pretty = true, use_enum_names = true}, context.temp_allocator)
	return err == nil && write_whole(dir, STATE_FILE, data)
}

// write_whole writes data beside the file name in dir and moves it over, so a
// reader, or a crash, never sees half of it.
write_whole :: proc(dir, name: string, data: []byte) -> bool {
	if e := os.make_directory_all(dir); e != nil && e != os.General_Error.Exist {
		return false
	}
	path, _ := filepath.join({dir, name}, context.temp_allocator)
	tmp := fmt.tprintf("%s.tmp", path)
	if os.write_entire_file(tmp, data) != nil {
		_ = os.remove(tmp)
		return false
	}
	if os.rename(tmp, path) != nil {
		_ = os.remove(tmp)
		return false
	}
	return true
}

// clear_state removes the state of dir, once a run is done; none is fine.
clear_state :: proc(dir: string) -> bool {
	path, _ := filepath.join({dir, STATE_FILE}, context.temp_allocator)
	err := os.remove(path)
	return err == nil || err == os.General_Error.Not_Exist
}

// take_run_lock takes the flock of dir, making dir. A nil file is a
// status: 75 when another run holds the lock, 1 when it cannot be opened.
// The lock lasts as long as the file is open.
take_run_lock :: proc(dir: string) -> (lock: ^os.File, status: int) {
	if e := os.make_directory_all(dir); e != nil && e != os.General_Error.Exist {
		return nil, EXIT_STOP
	}
	path, _ := filepath.join({dir, LOCK_FILE}, context.temp_allocator)
	f, err := os.open(path, {.Read, .Write, .Create})
	if err != nil {
		return nil, EXIT_STOP
	}
	for {
		e := linux.flock(linux.Fd(os.fd(f)), {.EX, .NB})
		if e == .EINTR {
			continue
		}
		if e != .NONE {
			_ = os.close(f)
			return nil, EXIT_LOCKED
		}
		return f, EXIT_OK
	}
}
