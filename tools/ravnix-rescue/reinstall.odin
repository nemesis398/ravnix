// ravnix-rescue reinstall: erase, install, restore. ravnix-second-disk does
// the first, with huginn's disk built in: the checks, what it shows and the
// question are the ones of the second disk.
package ravnix_rescue

import "core:fmt"

reinstall :: proc(c: Config, env: Env, o: Options) -> int {
	fmt.fprintfln(
		env.out,
		"This erases huginn's disk, installs %s from %s and restores %s.\nIt asks before each stage. The first is the disk.\n",
		c.host,
		c.flake,
		c.home,
	)
	// Its exit status means the same here, and it leaves the new file systems
	// mounted.
	if code := execute(env, c.erase, env.stdin); code != 0 {
		return code if code > 0 else 4
	}
	lock, locked := take_lock(env)
	if !locked {
		close_huginn(c, env, true)
		return 4
	}
	defer drop_lock(lock)

	install := []string {
		c.nixos_install,
		"--root",
		c.mount_point,
		"--flake",
		fmt.aprintf("%s#%s", c.flake, c.host),
		"--no-root-password",
		"--no-channel-copy",
	}
	fmt.fprintln(env.out, "\nThe installation needs the network. nmtui on another console (Alt+F2) connects a Wi-Fi.")
	for {
		if !ask_yes(env, fmt.aprintf("Install %s now? [y/N] ", c.host)) {
			say(env, "the new disk is empty and open at %s. To install it by hand:", c.mount_point)
			for part, i in install {
				fmt.fprint(env.errf, " " if i > 0 else "  ", part, sep = "")
			}
			fmt.fprintln(env.errf)
			return 4
		}
		if execute(env, install) == 0 {
			break
		}
		say(env, "nixos-install failed")
	}

	restoring: for {
		from, ok := ask(env, fmt.aprintf("\nRestore %s from the backup: local, nas, or no? ", c.home))
		if !ok {
			say(env, "%s is installed, without its home, and open at %s", c.host, c.mount_point)
			return 4
		}
		switch from {
		case "no":
			break restoring
		case "local", "nas":
			command := []string{env.self, "--config", o.config, "restore", "--from", from, "--path", c.home, "--to", c.mount_point}
			if execute(env, command, env.stdin) == 0 {
				break restoring
			}
		}
	}

	if !close_huginn(c, env, true) {
		return 4
	}
	fmt.fprintfln(
		env.out,
		`
%s is installed. The firmware's old entry for it points nowhere now. This
makes a new one:

  efibootmgr --create --disk %s --part 1 --label %s --loader '\EFI\systemd\systemd-bootx64.efi'

An account without a password in the configuration needs one before the first
boot: ravnix-rescue open --rw, then nixos-enter --root %s -c 'passwd NAME'.`,
		c.host,
		c.device,
		c.host,
		c.mount_point,
	)
	return 0
}
