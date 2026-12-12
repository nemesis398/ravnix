// A machine in a directory: a system profile with its generations, systems
// with a boot.json, the links of /run, and an ESP with the entries that
// NixOS's builder writes. The command runs on it in this process.
package ravnix_generations_tests

import "core:crypto/hash"
import "core:encoding/hex"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:testing"
import "core:time"
import tool ".."

// 2026-12-12 14:56:39 UTC, the "now" of every test.
NOW :: 1797087399
DAY :: 24 * 60 * 60

@(init)
use_utc :: proc "contextless" () {
	posix.setenv("TZ", "UTC0", true)
}

World :: struct {
	t:     ^testing.T,
	arena: ^virtual.Arena,
	root:  string,
	runs:  int,
	// How long the command waits for a switch.
	patience: time.Duration,
}

Ran :: struct {
	code:     int,
	out, err: string,
}

world_make :: proc(t: ^testing.T, arena: ^virtual.Arena) -> World {
	_ = virtual.arena_init_growing(arena)
	context.allocator = virtual.arena_allocator(arena)
	root, err := os.make_directory_temp("", "generations-test-*", context.allocator)
	testing.expect_value(t, err, nil)
	w := World{t, arena, root, 0, time.Minute}
	for dir in ([]string{tool.PROFILES, "/nix/store", "/run", "/boot/loader/entries", tool.STATE_DIR}) {
		testing.expect_value(t, os.make_directory_all(at(&w, dir)), nil)
	}
	return w
}

world_destroy :: proc(w: ^World) {
	os.remove_all(w.root)
	virtual.arena_destroy(w.arena)
}

at :: proc(w: ^World, path: string) -> string {
	return strings.concatenate({w.root, path})
}

store :: proc(name: string) -> string {
	return strings.concatenate({"/nix/store/", name})
}

write :: proc(w: ^World, path, text: string) {
	testing.expect_value(w.t, os.write_entire_file(at(w, path), text), nil)
}

read :: proc(w: ^World, path: string) -> string {
	data, _ := os.read_entire_file(at(w, path), context.allocator)
	return string(data)
}

link :: proc(w: ^World, target, path: string) {
	os.remove(at(w, path))
	testing.expect_value(w.t, os.symlink(target, at(w, path)), nil)
}

// system makes a system in the store whose label names a kernel.
system :: proc(w: ^World, name, kernel: string) {
	if os.exists(at(w, store(name))) {
		return
	}
	testing.expect_value(w.t, os.make_directory(at(w, store(name))), nil)
	write(
		w,
		fmt.aprintf("%s/boot.json", store(name)),
		fmt.aprintf(`{{"org.nixos.bootspec.v1": {{"label": "NixOS 27.05 (Linux %s)"}}}}`, kernel),
	)
}

// generation makes a generation of a system, with the date of its link.
generation :: proc(w: ^World, number: int, name: string, date: i64) {
	path := fmt.aprintf("%s/system-%d-link", tool.PROFILES, number)
	link(w, store(name), path)
	times := [2]posix.timespec{{tv_sec = posix.time_t(date)}, {tv_sec = posix.time_t(date)}}
	r := posix.utimensat(posix.AT_FDCWD, strings.clone_to_cstring(at(w, path)), &times, {.SYMLINK_NOFOLLOW})
	testing.expect_value(w.t, r, posix.result.OK)
}

// point sets the generation that the profile points to.
point :: proc(w: ^World, number: int) {
	link(w, fmt.aprintf("system-%d-link", number), tool.PROFILES + "/system")
}

run_links :: proc(w: ^World, running, booted: string) {
	link(w, store(running), tool.RUNNING)
	link(w, store(booted), tool.BOOTED)
}

plain_title :: proc(number: int) -> string {
	return fmt.aprintf("NixOS (Generation %d NixOS 27.05, built on 2026-12-12)", number)
}

// after_title is all of an entry but its first line.
after_title :: proc(number: int, name: string) -> string {
	return fmt.aprintf(
		"\nversion %d\nlinux /EFI/nixos/k.efi\ninitrd /EFI/nixos/i.efi\noptions init=%s/init loglevel=3\nmachine-id 0123\nsort-key nixos",
		number,
		store(name),
	)
}

// entry writes what the builder writes: the name is the hash of the content,
// and the last line has no line break. It returns the file's path.
entry :: proc(w: ^World, number: int, name: string) -> string {
	return raw_entry(w, fmt.aprintf("title %s%s", plain_title(number), after_title(number, name)))
}

raw_entry :: proc(w: ^World, text: string) -> string {
	digest := hash.hash_string(.SHA256, text, context.allocator)
	name, _ := hex.encode(digest, context.allocator)
	path := fmt.aprintf("/boot/loader/entries/nixos-%s.conf", string(name))
	write(w, path, text)
	return path
}

title :: proc(w: ^World, path: string) -> string {
	text := read(w, path)
	end := strings.index_byte(text, '\n')
	return strings.trim_prefix(text[:max(end, 0)], "title ")
}

state :: proc(w: ^World, text: string) {
	write(w, tool.STATE_DIR + "/generations.json", text)
}

// run runs the command on the world, as the host alpha.
run :: proc(w: ^World, args: ..string) -> Ran {
	return run_with(w, remove_links, ..args)
}

run_with :: proc(w: ^World, delete_generations: proc(profile: string, numbers: []int) -> tool.Why, args: ..string) -> Ran {
	w.runs += 1
	out_path, err_path := at(w, fmt.aprintf("/out%d", w.runs)), at(w, fmt.aprintf("/err%d", w.runs))
	out, _ := os.create(out_path)
	errf, _ := os.create(err_path)
	r: Ran
	r.code = tool.run(
		args,
		tool.Env{root = w.root, host = "alpha", now = NOW, out = out, errf = errf, patience = w.patience, delete = delete_generations},
	)
	os.close(out)
	os.close(errf)
	out_data, _ := os.read_entire_file(out_path, context.allocator)
	err_data, _ := os.read_entire_file(err_path, context.allocator)
	r.out, r.err = string(out_data), string(err_data)
	return r
}

// remove_links stands in for nix-env --delete-generations.
remove_links :: proc(profile: string, numbers: []int) -> tool.Why {
	for n in numbers {
		if os.remove(fmt.aprintf("%s-%d-link", profile, n)) != nil {
			return "cannot remove"
		}
	}
	return nil
}

refuse :: proc(profile: string, numbers: []int) -> tool.Why {
	return "the store is away"
}

// numbers lists the generations that are there.
numbers :: proc(w: ^World) -> string {
	env := tool.Env {
		root = w.root,
	}
	gens, _, why := tool.read_generations(&env)
	testing.expect_value(w.t, why, nil)
	b := strings.builder_make()
	for g, i in gens {
		fmt.sbprintf(&b, "%s%d", " " if i > 0 else "", g.number)
	}
	return strings.to_string(b)
}
