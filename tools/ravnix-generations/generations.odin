// The generations of the system profile: what is there, and what stays.
package ravnix_generations

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sys/linux"

PROFILES :: "/nix/var/nix/profiles"
RUNNING :: "/run/current-system"
BOOTED :: "/run/booted-system"

NEWEST :: 4 // how many of the newest systems stay
WEEKS :: 4 // how many weeks keep their best system
WEEK :: 7 * 24 * 60 * 60

Generation :: struct {
	number: int,
	path:   string, // the system's store path
	time:   i64, // when its link was made, in seconds since 1970
}

Verdict :: struct {
	using gen: Generation,
	why:       string, // why it stays; "" when it goes
}

profile_path :: proc(env: ^Env) -> string {
	return strings.concatenate({env.root, PROFILES, "/system"})
}

// read_generations reads the generations of the system profile, the oldest
// first, and the number of the one the profile points to.
read_generations :: proc(env: ^Env) -> (gens: []Generation, current: int, why: Why) {
	dir := strings.concatenate({env.root, PROFILES})
	files, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil {
		return nil, 0, fmt.aprintf("cannot list %s: %s", dir, os.error_string(err))
	}
	list := make([dynamic]Generation)
	for file in files {
		number, ok := link_number(file.name)
		if !ok {
			continue
		}
		link := strings.concatenate({dir, "/", file.name})
		path, lerr := os.read_link(link, context.allocator)
		stat: linux.Stat
		serr := linux.lstat(strings.clone_to_cstring(link), &stat)
		if lerr != nil || serr != .NONE {
			return nil, 0, fmt.aprintf("cannot read the link %s", link)
		}
		append(&list, Generation{number, path, i64(stat.mtime.time_sec)})
	}
	slice.sort_by(list[:], proc(a, b: Generation) -> bool {return a.number < b.number})

	target, perr := os.read_link(profile_path(env), context.allocator)
	if perr == nil {
		number, ok := link_number(target[strings.last_index_byte(target, '/') + 1:])
		if _, found := find_generation(list[:], number); ok && found {
			return list[:], number, nil
		}
	}
	return nil, 0, fmt.aprintf("%s points to no generation", profile_path(env))
}

find_generation :: proc(gens: []Generation, number: int) -> (gen: Generation, found: bool) {
	for g in gens {
		if g.number == number {
			return g, true
		}
	}
	return
}

// link_number is the number of a generation's link, system-N-link.
link_number :: proc(name: string) -> (number: int, ok: bool) {
	PREFIX, SUFFIX :: "system-", "-link"
	if len(name) <= len(PREFIX) + len(SUFFIX) || !strings.has_prefix(name, PREFIX) || !strings.has_suffix(name, SUFFIX) {
		return
	}
	return parse_number(name[len(PREFIX):len(name) - len(SUFFIX)])
}

// parse_number reads a generation's number as Nix writes it: digits only, no
// zero in front.
parse_number :: proc(text: string) -> (number: int, ok: bool) {
	if len(text) == 0 || len(text) > 9 || text[0] == '0' {
		return
	}
	for c in transmute([]u8)text {
		if c < '0' || c > '9' {
			return 0, false
		}
		number = number * 10 + int(c - '0')
	}
	return number, true
}

// system_of is the system that link (RUNNING or BOOTED) stands for. A
// specialisation has no generation of its own, so it stands for the newest
// system that has it.
system_of :: proc(env: ^Env, link: string) -> (path: string, why: Why) {
	full := strings.concatenate({env.root, link})
	target, err := os.read_link(full, context.allocator)
	if err != nil {
		return "", fmt.aprintf("cannot read the link %s: %s", full, os.error_string(err))
	}
	gens, _ := read_generations(env) or_return
	for g in gens {
		if g.path == target {
			return target, nil
		}
	}
	#reverse for g in gens {
		dir := strings.concatenate({env.root, g.path, "/specialisation"})
		files, derr := os.read_all_directory_by_path(dir, context.allocator)
		if derr != nil {
			continue // most systems have none
		}
		for file in files {
			special, lerr := os.read_link(strings.concatenate({dir, "/", file.name}), context.allocator)
			if lerr == nil && special == target {
				return g.path, nil
			}
		}
	}
	return target, nil
}

// decide says of every generation, the oldest first, whether it stays and
// why. gens are sorted, the oldest first.
//
// A system that is several generations counts once, as its newest, or as the
// one the profile points to, which Nix does not delete. What stays: that
// one, the running and the booted system, the NEWEST newest, and of each of
// the last WEEKS weeks the one with the most hours, the newest at a tie.
decide :: proc(gens: []Generation, current: int, running, booted: string, state: State, now: i64) -> []Verdict {
	verdicts := make([]Verdict, len(gens))
	stay :: proc(v: ^Verdict, why: string) {
		v.why = why if v.why == "" else strings.concatenate({v.why, ", ", why})
	}

	index := make(map[string]int) // the generation that stands for a system
	for g, i in gens {
		verdicts[i].gen = g
		index[g.path] = i
	}
	for g, i in gens {
		if g.number == current {
			index[g.path] = i
			stay(&verdicts[i], "current")
		}
	}
	if i, ok := index[running]; ok {
		stay(&verdicts[i], "running")
	}
	if i, ok := index[booted]; ok {
		stay(&verdicts[i], "booted")
	}

	seen := make(map[string]struct{})
	best: [WEEKS]int
	best = -1
	#reverse for g in gens {
		if g.path in seen {
			continue
		}
		seen[g.path] = {}
		i := index[g.path]
		if len(seen) <= NEWEST {
			stay(&verdicts[i], "one of the newest")
		}
		// A clock that was ahead makes a date in the future: this week.
		week := max(now - gens[i].time, 0) / WEEK
		if week < WEEKS && (best[week] < 0 || state[g.path].hours > state[gens[best[week]].path].hours) {
			best[week] = i
		}
	}
	for i, week in best {
		if i >= 0 {
			hours := state[gens[i].path].hours
			stay(
				&verdicts[i],
				fmt.aprintf("%d h, the most of week %d", hours, week + 1) if hours > 0 else fmt.aprintf("the newest of week %d", week + 1),
			)
		}
	}
	return verdicts
}
