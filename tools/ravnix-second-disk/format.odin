// What ravnix-second-disk format does: every check, the question, every check
// again, and then the one program that writes.
package ravnix_second_disk

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/linux"

// What sgdisk keeps free before the first partition and after the last: the
// first starts at 1 MiB, and the second copy of the table ends the disk.
TABLE_BYTES :: 2 << 20

Claim :: enum {
	Free,
	// Something holds the disk or a partition of it.
	Held,
	Unreadable,
}

// claim_device asks the kernel for the disk alone and lets go of it at once.
// The kernel refuses while any partition of the disk is mounted, is swap or
// carries a mapping, in whichever mount namespace: lsblk, which the guard
// reads, shows the mounts of its own namespace only, and a service that
// mounts the backup partition may well have one for itself. It reads nothing
// and writes nothing.
claim_device :: proc(device: string) -> Claim {
	fd, e := linux.open(strings.clone_to_cstring(device), {.EXCL, .CLOEXEC, .NONBLOCK})
	#partial switch e {
	case .NONE:
		linux.close(fd)
		return .Free
	case .EBUSY:
		return .Held
	}
	return .Unreadable
}

// may_start refuses what no run may do. It returns 0 or the exit status.
may_start :: proc(c: Config, env: Env) -> int {
	if strings.equal_fold(c.serial, c.system_serial) {
		return refuse(env, 1, "the serial %q is the one of the disk the laptop runs from", c.serial)
	}
	if env.uid != 0 {
		return refuse(env, 1, "this needs root: sudo ravnix-second-disk")
	}
	return 0
}

format :: proc(c: Config, env: Env) -> int {
	if code := may_start(c, env); code != 0 {
		return code
	}

	lock, locked := take_lock(env)
	if !locked {
		return 1
	}
	// Unlocked by name and not only closed: a child that is still there would
	// keep it.
	defer {
		linux.flock(lock, {.UN})
		linux.close(lock)
	}

	if code := check_disk(c, env); code != 0 {
		return code
	}
	if code := show_disk(c, env); code != 0 {
		return code
	}
	if c.dry_run {
		fmt.fprintln(env.out, "Dry run: nothing was written.")
		return 0
	}

	tail := c.serial[len(c.serial) - 4:]
	fmt.fprint(env.out, "To erase this disk, type the last four characters of its serial: ")
	answer, answered := read_line(env.stdin)
	if !answered || answer != tail {
		// The terminal has its newline from the answer, if there was one.
		if !answered {
			fmt.fprintln(env.out)
		}
		return refuse(env, 1, "these are not the last four characters of the serial")
	}
	// The question may have stood there for an hour.
	if code := check_disk(c, env); code != 0 {
		return code
	}
	return write_disk(c, env)
}

refuse :: proc(env: Env, code: int, format: string, args: ..any) -> int {
	fmt.fprint(env.errf, "ravnix-second-disk: refused: ")
	fmt.fprintf(env.errf, format, ..args)
	fmt.fprintln(env.errf, ". Nothing was written.")
	return code
}

// take_lock takes the lock of the install. The descriptor stays open in the
// programs this one starts, so the lock holds until the last of them has
// ended, even when this process is killed while the disk is written.
take_lock :: proc(env: Env) -> (fd: linux.Fd, ok: bool) {
	e: linux.Errno
	fd, e = linux.open(strings.clone_to_cstring(env.lock), {.RDWR, .CREAT, .NOFOLLOW}, {.IRUSR, .IWUSR})
	if e != .NONE {
		refuse(env, 1, "cannot open the lock file %s (%v)", env.lock, e)
		return
	}
	e = .EINTR
	for e == .EINTR {
		e = linux.flock(fd, {.EX, .NB})
	}
	if e != .NONE {
		linux.close(fd)
		refuse(env, 1, "the lock %s is held: an installation, ravnix-rescue or a run of the local backup is at work", env.lock)
		return
	}
	return fd, true
}

// check_disk asks the guard for the disk and the kernel whether it is free.
// It returns 0, or the exit status after it has said why not.
check_disk :: proc(c: Config, env: Env) -> int {
	state, out, errout, err := os.process_exec(
		{command = {c.guard, "--model", c.model, "--serial", c.serial, "--print-device"}, env = {"LC_ALL=C"}},
		context.allocator,
	)
	if err != nil {
		return refuse(env, 1, "cannot run the disk guard %s: %s", c.guard, os.error_string(err))
	}
	code := state.exit_code if state.exited else -1
	if code != 0 {
		// Its reason. On success it says what the next lines show anyway.
		fmt.fprint(env.errf, string(errout))
	}
	switch code {
	case 0:
	case 2:
		return refuse(env, 2, "the disk is in use. Unmount it and close what is open on it first")
	case:
		return refuse(env, 1, "the disk guard did not find the disk (exit %d)", code)
	}
	// The program that writes has the path built in, so the guard must have
	// found exactly that one.
	device := strings.trim_suffix(string(out), "\n")
	if device != c.device {
		return refuse(env, 1, "the disk guard found %q, and the layout is for %s", device, c.device)
	}
	switch env.claim(c.device) {
	case .Free:
	case .Held:
		return refuse(env, 2, "the disk is in use: the kernel does not give it out. Something has it mounted, perhaps a service for itself alone, or open")
	case .Unreadable:
		return refuse(env, 1, "cannot open %s", c.device)
	}
	// Another disk's volume of that name would get what is meant for this one.
	mapping := strings.concatenate({env.mapper, "/", c.mapping})
	if _, e := os.lstat(mapping, context.allocator); e != .Not_Exist {
		return refuse(env, 1, "%s exists: the new volume needs that name. Close it first", mapping)
	}
	return 0
}

// show_disk prints the disk, what lies on it and what is to come, and refuses
// a disk too small for that.
show_disk :: proc(c: Config, env: Env) -> int {
	size, size_ok := lsblk(env, "-bdno", "SIZE", c.device)
	bytes, is_number := strconv.parse_i64_of_base(strings.trim_space(size), 10)
	if !size_ok || !is_number || bytes <= 0 {
		return refuse(env, 1, "lsblk does not say how large %s is", c.device)
	}
	table, table_ok := lsblk(env, "-o", "NAME,SIZE,TYPE,FSTYPE,LABEL,PARTLABEL", c.device)
	if !table_ok {
		return refuse(env, 1, "lsblk does not say what lies on %s", c.device)
	}

	needed: i64 = TABLE_BYTES
	rest := false
	for p in c.partitions {
		needed += p.bytes
		rest |= p.bytes == 0
	}
	fmt.fprintfln(env.out, "Model:   %s", c.model)
	fmt.fprintfln(env.out, "Serial:  %s", c.serial)
	fmt.fprintfln(env.out, "Size:    %.1f GB (%d bytes)", f64(bytes) / 1e9, bytes)
	fmt.fprintfln(env.out, "Path:    %s", c.device)
	fmt.fprintfln(env.out, "\nOn it now, all of which is lost:\n\n%s", strings.trim_right_space(table))
	fmt.fprintln(env.out, "\nWhat is written in its place:\n")
	for p in c.partitions {
		fmt.fprintfln(env.out, "  %s %s", p.label, p.size)
	}
	if bytes < needed {
		return refuse(env, 1, "the disk has %d bytes and the layout needs %d", bytes, needed)
	}
	if !rest {
		fmt.fprintfln(env.out, "  and %.1f GB unallocated", f64(bytes - needed) / 1e9)
	}
	fmt.fprintln(env.out)
	return 0
}

lsblk :: proc(env: Env, args: ..string) -> (text: string, ok: bool) {
	command := make([dynamic]string)
	append(&command, env.lsblk)
	append(&command, ..args)
	state, out, errout, err := os.process_exec({command = command[:], env = {"LC_ALL=C.UTF-8"}}, context.allocator)
	if err != nil {
		fmt.fprintfln(env.errf, "ravnix-second-disk: cannot run %s: %s", env.lsblk, os.error_string(err))
		return
	}
	if !state.exited || state.exit_code != 0 {
		fmt.fprint(env.errf, string(errout))
		return
	}
	return string(out), true
}

// read_line reads one line, byte by byte: what follows it, the passphrase, is
// for the program that formats. It is not ok when the input ends before the
// line does, or the line is longer than any answer.
read_line :: proc(f: ^os.File) -> (line: string, ok: bool) {
	if f == nil {
		return
	}
	buf := make([]u8, 64)
	n := 0
	for n < len(buf) {
		got, e := linux.read(linux.Fd(os.fd(f)), buf[n:n + 1])
		if e == .EINTR {
			continue
		}
		if e != .NONE || got == 0 {
			return
		}
		if buf[n] == '\n' {
			return strings.trim_space(string(buf[:n])), true
		}
		n += 1
	}
	return
}

// write_disk runs the program that erases the disk and writes the layout, on
// this terminal, since it asks for the passphrase. Nothing of the caller's
// environment reaches it: with IN_DISKO_TEST set, disko would take a
// passphrase everybody knows.
write_disk :: proc(c: Config, env: Env) -> int {
	fmt.fprintfln(env.out, "\nErasing %s.", c.device)
	process, serr := os.process_start(
		{command = {c.format_program}, env = {"LC_ALL=C.UTF-8"}, stdin = env.stdin, stdout = env.out, stderr = env.errf},
	)
	if serr != nil {
		return refuse(env, 1, "cannot start %s: %s", c.format_program, os.error_string(serr))
	}
	state, werr := os.process_wait(process)
	if werr != nil || !state.exited || state.exit_code != 0 {
		fmt.fprintfln(
			env.errf,
			"ravnix-second-disk: the formatting failed (exit %d). The disk is half written and no other disk was touched: run the command again.",
			state.exit_code,
		)
		return 4
	}
	if table, ok := lsblk(env, "-o", "NAME,SIZE,SERIAL,PARTLABEL", c.device); ok {
		fmt.fprintfln(env.out, "\nDone:\n\n%s", strings.trim_right_space(table))
	} else {
		fmt.fprintln(env.out, "\nDone.")
	}
	return 0
}
