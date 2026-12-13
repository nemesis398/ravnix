// The titles of the boot entries.
//
// NixOS's builder names an entry nixos-<hash of its first content>.conf and
// writes it only when no file of that name is there. So a title that was
// changed stays, under the same name, and loader.conf's default still points
// at it. systemd-boot sorts by sort-key, machine-id and version, never by
// title.
package ravnix_generations

import "base:intrinsics"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sys/linux"
import "core:sys/posix"
import "core:time"
import "core:unicode"
import "core:unicode/utf8"

// switch-to-configuration holds this lock (flock) from before the builder
// until the switch is done, and ends at once when it cannot have it.
SWITCH_DIR :: "/run/nixos"
SWITCH_LOCK :: SWITCH_DIR + "/switch-to-configuration.lock"

CHANGE_WIDTH :: 40
HOURS_PROVEN :: 24 // from here on, a system has worked

// systemd-boot reads only *.conf, and the builder removes only
// nixos-*.conf, so neither sees this one.
ENTRY_TMP :: "ravnix-generations.tmp"

// Parsed is what the titles need of an entry: where its title line is, and
// what it starts.
Parsed :: struct {
	from, to: int, // the title line, without its line break
	number:   int,
	init:     string,
}

// Entry is one entry that gets a title, and the columns of it.
Entry :: struct {
	name:         string,
	data:         string,
	using parsed: Parsed,
	columns:      [4]string, // host and status, date, change, kernel
}

// titles rewrites the title line of every entry that is a generation of this
// host. Without a state there is nothing to say that the plain titles do
// not, and with a broken one nothing is touched.
//
// Outside the builder it first waits for a switch to end: the builder removes
// entries, and a title written at that moment would bring one back.
titles :: proc(env: ^Env, in_builder: bool) -> int {
	_, found, why := load_state(env)
	if why == nil && !found {
		return 0
	}
	if why == nil {
		why = set_titles(env) if in_builder else set_titles_alone(env)
	}
	if why != nil {
		complain(env, "the titles of the boot menu are not set: %s", why)
		return 1
	}
	return 0
}

set_titles_alone :: proc(env: ^Env) -> (why: Why) {
	// Before the state's lock, which the builder's call needs to end.
	lock := lock_switch(env) or_return
	defer linux.close(lock)
	return set_titles(env)
}

// lock_switch takes the lock of a switch, which the caller closes, and waits
// for it as long as env.patience.
lock_switch :: proc(env: ^Env) -> (lock: linux.Fd, why: Why) {
	dir := strings.concatenate({env.root, SWITCH_DIR})
	if !os.is_directory(dir) {
		// No switch since the machine started.
		if err := os.make_directory_all(dir, os.perm(0o755)); err != nil && err != .Exist {
			return -1, fmt.aprintf("cannot make %s: %s", dir, os.error_string(err))
		}
	}
	path := strings.concatenate({env.root, SWITCH_LOCK})
	fd, e := linux.open(strings.clone_to_cstring(path), {.RDWR, .CREAT, .CLOEXEC, .NOFOLLOW}, {.IRUSR, .IWUSR})
	if e != .NONE {
		return -1, fmt.aprintf("cannot open %s: %v", path, e)
	}
	start := time.tick_now()
	for {
		e = linux.flock(fd, {.EX, .NB})
		if e == .NONE {
			return fd, nil
		}
		if e != .EINTR && e != .EWOULDBLOCK {
			linux.close(fd)
			return -1, fmt.aprintf("cannot lock %s: %v", path, e)
		}
		if time.tick_since(start) >= env.patience {
			linux.close(fd)
			return -1, fmt.aprintf("a switch is still running after %v; it holds %s", env.patience, path)
		}
		time.sleep(50 * time.Millisecond)
	}
}

set_titles :: proc(env: ^Env) -> (why: Why) {
	lock := lock_state(env) or_return
	defer linux.close(lock)
	state, _ := load_state(env) or_return
	gens, current := read_generations(env) or_return

	dir := strings.concatenate({env.esp, "/loader/entries"})
	files, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil {
		return fmt.aprintf("cannot list %s: %s", dir, os.error_string(err))
	}
	entries := make([dynamic]Entry)
	for file in files {
		if file.type != .Regular || !strings.has_prefix(file.name, "nixos-") || !strings.has_suffix(file.name, ".conf") {
			continue
		}
		path := strings.concatenate({dir, "/", file.name})
		data, rerr := os.read_entire_file(path, context.allocator)
		if rerr != nil {
			return fmt.aprintf("cannot read %s: %s", path, os.error_string(rerr))
		}
		e := Entry {
			name = file.name,
			data = string(data),
		}
		ok: bool
		if e.parsed, ok = parse_entry(e.data); !ok {
			continue
		}
		gen := find_generation(gens, e.number) or_continue
		if e.init != strings.concatenate({gen.path, "/init"}) {
			continue
		}
		system := state[gen.path]
		e.columns = {
			status_text(env.host, gen.number == current, system.hours),
			date_text(gen.time),
			change_text(system.note),
			kernel_text(env, gen.path),
		}
		append(&entries, e)
	}
	slice.sort_by(entries[:], proc(a, b: Entry) -> bool {return a.number < b.number})

	width: [4]int
	for e in entries {
		for text, i in e.columns {
			width[i] = max(width[i], utf8.rune_count(text))
		}
	}
	changed := false
	defer if changed {
		// As the builder does it: FAT has no journal.
		sync_filesystem(dir)
	}
	// What an earlier run may have left when the power went.
	linux.unlink(strings.clone_to_cstring(strings.concatenate({dir, "/", ENTRY_TMP})))
	for e in entries {
		line := strings.concatenate({"title ", title_text(e.columns, width)})
		if e.data[e.from:e.to] == line {
			continue
		}
		data := strings.concatenate({e.data[:e.from], line, e.data[e.to:]})
		replace_file(dir, e.name, ENTRY_TMP, transmute([]u8)data, 0o644, false) or_return
		changed = true
	}
	return nil
}

// parse_entry reads an entry. ok is false when it is not one that the
// builder writes for a generation: not exactly one title and one version, or
// not one init.
parse_entry :: proc(data: string) -> (p: Parsed, ok: bool) {
	n_title, n_version, n_init := 0, 0, 0
	for at := 0; at < len(data); {
		end := strings.index_byte(data[at:], '\n')
		end = len(data) if end < 0 else at + end
		words := data[at:end]
		key, _ := strings.fields_iterator(&words)
		switch key {
		case "title":
			n_title += 1
			p.from, p.to = at, end
		case "version":
			n_version += 1
			p.number = parse_number(strings.trim_space(words)) or_return
		case "options":
			for word in strings.fields_iterator(&words) {
				if strings.has_prefix(word, "init=") {
					n_init += 1
					p.init = word[len("init="):]
				}
			}
		}
		at = end + 1
	}
	return p, n_title == 1 && n_version == 1 && n_init == 1
}

status_text :: proc(host: string, current: bool, hours: i64) -> string {
	if hours >= HOURS_PROVEN {
		days := hours / 24
		return fmt.aprintf("%s, worked %d %s", host, days, "day" if days == 1 else "days")
	}
	return host if current else strings.concatenate({host, ", before"})
}

// date_text is a time as "2026-12-03 21:49", in local time, always 16 long
// (blank when there is none).
date_text :: proc(seconds: i64) -> string {
	t := posix.time_t(seconds)
	tm: posix.tm
	if posix.localtime_r(&t, &tm) == nil {
		return "                "
	}
	digits :: proc(b: []u8, n: i32) {
		b[0], b[1] = '0' + u8(n / 10), '0' + u8(n % 10)
	}
	year := i32(tm.tm_year) + 1900
	b := make([]u8, 16)
	copy(b, "0000-00-00 00:00")
	digits(b[0:], year / 100)
	digits(b[2:], year % 100)
	digits(b[5:], i32(tm.tm_mon) + 1)
	digits(b[8:], i32(tm.tm_mday))
	digits(b[11:], i32(tm.tm_hour))
	digits(b[14:], i32(tm.tm_min))
	return string(b)
}

// change_text is a note as a title shows it, at most CHANGE_WIDTH characters.
change_text :: proc(text: string) -> string {
	clean := clean_text(text)
	if utf8.rune_count(clean) <= CHANGE_WIDTH {
		return clean
	}
	return strings.concatenate({clean[:utf8.rune_offset(clean, CHANGE_WIDTH - 1)], "…"})
}

// clean_text is text on one line: control characters and line breaks become
// spaces, so it can never add a line to an entry, and bytes that are no
// UTF-8 become U+FFFD.
clean_text :: proc(text: string) -> string {
	b := strings.builder_make(0, len(text))
	for c in text {
		is_break := unicode.is_control(c) || c == '\u2028' || c == '\u2029'
		strings.write_rune(&b, ' ' if is_break else c)
	}
	return strings.trim_space(strings.to_string(b))
}

// kernel_text is the kernel that the label of a system's boot.json names,
// "Linux 7.3.8", or "" when it names none.
kernel_text :: proc(env: ^Env, path: string) -> string {
	data, err := os.read_entire_file(strings.concatenate({env.root, path, "/boot.json"}), context.allocator)
	if err != nil {
		return ""
	}
	value, jerr := json.parse(data)
	if jerr != nil {
		return ""
	}
	root, _ := value.(json.Object)
	spec, _ := root["org.nixos.bootspec.v1"].(json.Object)
	label, _ := spec["label"].(json.String)
	from := strings.last_index(label, "(Linux ")
	if from < 0 {
		return ""
	}
	rest := label[from + 1:]
	end := strings.index_byte(rest, ')')
	return clean_text(rest[:end]) if end > 0 else ""
}

// title_text puts the columns side by side, each as wide as the widest of
// its kind. A column that nobody fills is left out.
title_text :: proc(columns: [4]string, width: [4]int) -> string {
	b := strings.builder_make()
	for text, i in columns {
		if width[i] == 0 {
			continue
		}
		if i > 0 {
			strings.write_string(&b, "  ")
		}
		strings.write_string(&b, text)
		for _ in utf8.rune_count(text) ..< width[i] {
			strings.write_byte(&b, ' ')
		}
	}
	return strings.trim_right_space(strings.to_string(b))
}

sync_filesystem :: proc(dir: string) {
	fd, e := linux.open(strings.clone_to_cstring(dir), {.DIRECTORY, .CLOEXEC})
	if e == .NONE {
		intrinsics.syscall(linux.SYS_syncfs, uintptr(fd))
		linux.close(fd)
	}
}
