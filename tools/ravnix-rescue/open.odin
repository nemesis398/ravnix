// ravnix-rescue open: huginn's LUKS volume and its file systems, and the lock
// and the guard that reinstall uses too.
package ravnix_rescue

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"

open_huginn :: proc(c: Config, env: Env, rw: bool) -> int {
	lock, locked := take_lock(env)
	if !locked {
		return 1
	}
	defer drop_lock(lock)

	mapping := strings.concatenate({env.mapper, "/", c.mapping})
	if _, e := os.lstat(mapping, context.allocator); e != .Not_Exist {
		return refuse(env, 1, "%s is open already. To close it: %s", mapping, closing(c))
	}
	if code := find_disk(c, env); code != 0 {
		return code
	}

	command := make([dynamic]string)
	append(&command, c.cryptsetup, "open")
	if !rw {
		append(&command, "--readonly")
	}
	append(&command, c.partition, c.mapping)
	if execute(env, command[:], env.stdin) != 0 {
		return refuse(env, 1, "cryptsetup did not open %s", c.partition)
	}
	if err := os.make_directory_all(c.mount_point); err != nil && err != .Exist {
		close_huginn(c, env, false)
		return refuse(env, 1, "cannot make %s: %s", c.mount_point, os.error_string(err))
	}
	// The root is the first. Without another one, what is there can still be
	// looked at and repaired.
	missing := make([dynamic]string)
	for m, i in c.mounts {
		options := m.options
		if !rw {
			// btrfs would otherwise write its log into the file system, or
			// fail, since the volume is read-only, after a crash.
			options = strings.concatenate({options, ",ro", ",rescue=nologreplay" if m.type == "btrfs" else ""})
		}
		target := strings.concatenate({c.mount_point, m.target})
		if execute(env, {c.mount, "-t", m.type, "-o", options, m.source, target}) == 0 {
			continue
		}
		say(env, "cannot mount %s at %s", m.source, target)
		if i == 0 {
			close_huginn(c, env, false)
			return 4 if rw else refuse(env, 1, "huginn's root file system cannot be mounted")
		}
		append(&missing, target)
	}
	if len(missing) > 0 {
		fmt.fprintfln(env.out, "Left out, since it cannot be mounted: %s", strings.join(missing[:], ", "))
	}
	fmt.fprintfln(env.out, "huginn is at %s, %s. To close it:\n\n  %s\n", c.mount_point, "writable" if rw else "read-only", closing(c))
	return 0
}

// closing is the command that undoes open.
closing :: proc(c: Config) -> string {
	return fmt.aprintf("umount -R %s && cryptsetup close %s", c.mount_point, c.mapping)
}

// close_huginn undoes open, and says so when it cannot.
close_huginn :: proc(c: Config, env: Env, mounted: bool) -> bool {
	if mounted && execute(env, {c.umount, "-R", c.mount_point}) != 0 || execute(env, {c.cryptsetup, "close", c.mapping}) != 0 {
		say(env, "huginn's disk is still open. To close it: %s", closing(c))
		return false
	}
	return true
}

// find_disk asks the guard for huginn's disk, which must be the very one whose
// partitions are built in. It returns 0, or the exit status after it has said
// why not.
find_disk :: proc(c: Config, env: Env) -> int {
	state, out, errout, err := os.process_exec(
		{command = {c.guard, "--model", c.model, "--serial", c.serial, "--print-device"}, env = {"LC_ALL=C"}},
		context.allocator,
	)
	if err != nil {
		return refuse(env, 1, "cannot run the disk guard %s: %s", c.guard, os.error_string(err))
	}
	code := state.exit_code if state.exited else -1
	if code != 0 {
		fmt.fprint(env.errf, string(errout))
	}
	switch code {
	case 0:
	case 2:
		return refuse(env, 2, "huginn's disk is in use. If it is open, close it: %s", closing(c))
	case:
		return refuse(env, 1, "the disk guard did not find huginn's disk (exit %d)", code)
	}
	if device := strings.trim_suffix(string(out), "\n"); device != c.device {
		return refuse(env, 1, "the disk guard found %q, and huginn's disk is %s", device, c.device)
	}
	return 0
}

// take_lock takes the lock of the install. The descriptor stays open in the
// programs this one starts, so the lock holds until the last of them has
// ended.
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
		refuse(env, 1, "the lock %s is held: another command works on a disk", env.lock)
		return
	}
	return fd, true
}

drop_lock :: proc(fd: linux.Fd) {
	linux.flock(fd, {.UN})
	linux.close(fd)
}
