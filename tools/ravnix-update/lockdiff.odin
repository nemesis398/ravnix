// The difference of two flake.lock files: which of the flake's own inputs
// moved, from which revision and day to which. Inputs of inputs and
// followed inputs do not count; they move with the ones that name them.
package ravnix_update

import "core:encoding/json"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:time"

Input_Change :: struct {
	name, old_rev, new_rev: string,
	old_date, new_date:     i64,
}

// Locked_Input is one top-level input as a lock pins it.
Locked_Input :: struct {
	name, rev: string,
	date:      i64,
}

// read_lock lists the top-level inputs of a flake.lock, sorted by name. A
// followed input (a path instead of a node's name) is left out. The error
// is "" when it is fine.
read_lock :: proc(data: []byte, allocator := context.allocator) -> (inputs: []Locked_Input, err: string) {
	value, perr := json.parse(data, parse_integers = true, allocator = context.temp_allocator)
	if perr != nil {
		return nil, fmt.aprintf("bad JSON: %v", perr, allocator = allocator)
	}
	top, _ := value.(json.Object)
	nodes, has_nodes := top["nodes"].(json.Object)
	root_name, has_root := top["root"].(json.String)
	if !has_nodes || !has_root {
		return nil, "not a flake.lock: no nodes or no root"
	}
	root, _ := nodes[root_name].(json.Object)
	root_inputs, _ := root["inputs"].(json.Object)
	list := make([dynamic]Locked_Input, allocator)
	for name, target in root_inputs {
		node_name, direct := target.(json.String)
		if !direct {
			continue
		}
		node, _ := nodes[node_name].(json.Object)
		locked, _ := node["locked"].(json.Object)
		rev, _ := locked["rev"].(json.String)
		if rev == "" {
			// A path or tarball input has no revision; its hash says it moved.
			rev, _ = locked["narHash"].(json.String)
		}
		date: i64
		#partial switch d in locked["lastModified"] {
		case json.Integer:
			date = d
		case json.Float:
			date = i64(d)
		}
		append(&list, Locked_Input{name = strings.clone(name, allocator), rev = strings.clone(rev, allocator), date = date})
	}
	slice.sort_by(list[:], proc(a, b: Locked_Input) -> bool {return a.name < b.name})
	return list[:], ""
}

// find_input is the input of that name in inputs; found is false when there
// is none.
find_input :: proc(inputs: []Locked_Input, name: string) -> (input: Locked_Input, found: bool) {
	for i in inputs {
		if i.name == name {
			return i, true
		}
	}
	return {}, false
}

// lock_diff lists the top-level inputs whose revision differs between the
// two locks, sorted by name. An input only one lock has counts as moved,
// from or to nothing. The error is "" when it is fine.
lock_diff :: proc(old, new: []byte, allocator := context.allocator) -> (changes: []Input_Change, err: string) {
	before, after: []Locked_Input
	if before, err = read_lock(old, allocator); err != "" {
		return nil, fmt.aprintf("old lock: %s", err, allocator = allocator)
	}
	if after, err = read_lock(new, allocator); err != "" {
		return nil, fmt.aprintf("new lock: %s", err, allocator = allocator)
	}
	list := make([dynamic]Input_Change, allocator)
	i, j := 0, 0
	for i < len(before) || j < len(after) {
		switch {
		case j >= len(after) || (i < len(before) && before[i].name < after[j].name):
			b := before[i]
			append(&list, Input_Change{name = b.name, old_rev = b.rev, old_date = b.date})
			i += 1
		case i >= len(before) || after[j].name < before[i].name:
			a := after[j]
			append(&list, Input_Change{name = a.name, new_rev = a.rev, new_date = a.date})
			j += 1
		case:
			b, a := before[i], after[j]
			if b.rev != a.rev {
				append(&list, Input_Change{name = a.name, old_rev = b.rev, new_rev = a.rev, old_date = b.date, new_date = a.date})
			}
			i += 1
			j += 1
		}
	}
	return list[:], ""
}

// short_rev is a revision as git shortens it, seven characters.
short_rev :: proc(rev: string) -> string {
	return rev[:min(len(rev), 7)]
}

// day_of is the UTC day of a Unix time, YYYY-MM-DD.
day_of :: proc(unix: i64, allocator := context.temp_allocator) -> string {
	y, m, d := time.date(time.unix(unix, 0))
	return fmt.aprintf("%04d-%02d-%02d", y, int(m), d, allocator = allocator)
}

// format_change is one change on one line: name, old day and revision,
// new day and revision; a side that is missing is "none".
format_change :: proc(c: Input_Change, allocator := context.temp_allocator) -> string {
	side :: proc(rev: string, date: i64) -> string {
		if rev == "" {
			return "none"
		}
		return fmt.tprintf("%s %s", day_of(date), short_rev(rev))
	}
	return fmt.aprintf("%s %s -> %s", c.name, side(c.old_rev, c.old_date), side(c.new_rev, c.new_date), allocator = allocator)
}
