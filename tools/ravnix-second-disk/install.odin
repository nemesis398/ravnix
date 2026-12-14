// What ravnix-second-disk install-rescue does: the checks format makes, that
// the disk has the layout and the system is a rescue system for this very
// disk, then the one program that installs it, and the stamp.
package ravnix_second_disk

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:time"

// The file in a rescue system that names the disk it is for (hosts/rescue).
RESCUE_DISK :: "/etc/ravnix/rescue-disk"

install_rescue :: proc(c: Config, env: Env) -> int {
	if code := may_start(c, env); code != 0 {
		return code
	}
	lock, locked := take_lock(env)
	if !locked {
		return 1
	}
	defer {
		linux.flock(lock, {.UN})
		linux.close(lock)
	}

	data, err := os.read_entire_file(strings.concatenate({c.system, RESCUE_DISK}), context.allocator)
	if err != nil {
		return refuse(env, 1, "%s is no rescue system: it has no %s", c.system, RESCUE_DISK[1:])
	}
	if disk := strings.trim_space(string(data)); disk != c.device {
		return refuse(env, 1, "%s is the rescue system for %q, and this disk is %s", c.system, disk, c.device)
	}
	if code := check_disk(c, env); code != 0 {
		return code
	}
	for p, i in c.partitions {
		label, ok := lsblk(env, "-dno", "PARTLABEL", fmt.aprintf("%s-part%d", c.device, i + 1))
		if !ok || strings.trim_space(label) != p.label {
			return refuse(env, 1, "partition %d of the disk is not %s: run ravnix-second-disk format first", i + 1, p.label)
		}
	}

	fmt.fprintfln(env.out, "Installing the rescue system on %s, serial %s. Its passphrase opens the partition.", c.model, c.serial)
	process, serr := os.process_start(
		{command = {c.install_program, c.system}, env = {"LC_ALL=C.UTF-8"}, stdin = env.stdin, stdout = env.out, stderr = env.errf},
	)
	if serr != nil {
		return refuse(env, 1, "cannot start %s: %s", c.install_program, os.error_string(serr))
	}
	state, werr := os.process_wait(process)
	if werr != nil || !state.exited || state.exit_code != 0 {
		fmt.fprintfln(
			env.errf,
			"ravnix-second-disk: the installation failed (exit %d). No other disk was touched: run the command again.",
			state.exit_code,
		)
		return 4
	}
	if why := write_stamp(env.stamp, time.now()); why != "" {
		fmt.fprintfln(env.errf, "ravnix-second-disk: the rescue system is installed, but its date is not: %s", why)
		return 4
	}
	fmt.fprintln(env.out, "\nThe rescue system is installed.")
	return 0
}

// write_stamp puts the time into path at once, readable for everybody: the
// user's ravnix-update reads it. The directory, which an owner may have made
// for root alone, gets the mode for that too. It returns what went wrong, or
// "".
write_stamp :: proc(path: string, now: time.Time) -> string {
	new_path := strings.concatenate({path, ".new"})
	dir, _ := os.split_path(path)
	if err := os.make_directory_all(dir, os.perm(0o755)); err != nil && err != .Exist {
		return fmt.aprintf("cannot make %s: %s", dir, os.error_string(err))
	}
	if err := os.chmod(dir, os.perm(0o755)); err != nil {
		return fmt.aprintf("cannot change %s: %s", dir, os.error_string(err))
	}
	if err := os.write_entire_file(new_path, fmt.aprintf("%d\n", time.time_to_unix(now))); err != nil {
		return fmt.aprintf("cannot write %s: %s", new_path, os.error_string(err))
	}
	if err := os.chmod(new_path, os.perm(0o644)); err != nil {
		return fmt.aprintf("cannot change %s: %s", new_path, os.error_string(err))
	}
	if err := os.rename(new_path, path); err != nil {
		return fmt.aprintf("cannot write %s: %s", path, os.error_string(err))
	}
	return ""
}
