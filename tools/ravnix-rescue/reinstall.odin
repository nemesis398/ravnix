// ravnix-rescue reinstall: pick the backup, erase, install, restore.
// ravnix-second-disk does the erasing, with huginn's disk built in: the checks,
// what it shows and the question are the ones of the second disk.
package ravnix_rescue

import "core:fmt"
import "core:strings"

// What has to be typed to erase the disk with no backup to restore.
WITHOUT_BACKUP :: "erase without a backup"

Backup :: struct {
	repo:     Repository,
	snapshot: Snapshot,
}

Pick :: enum {
	Picked,
	// The answer was no.
	None,
	// It said why, and can be asked again.
	Failed,
	// There are no more answers, or the process cannot go on.
	Ended,
}

reinstall :: proc(c: Config, env: Env) -> int {
	// ravnix-second-disk looks again, with the lock. This only spares whoever
	// has to close the disk first all the questions about the backup.
	if code := find_disk(c, env); code != 0 {
		return code
	}
	fmt.fprintfln(
		env.out,
		"This erases huginn's disk, installs %s from %s and restores %s.\nIt asks before each stage, and first for the backup. A backup on the NAS and the\ninstallation need the network: nmtui on another console (Alt+F2) connects a Wi-Fi.",
		c.host,
		c.flake,
		c.home,
	)
	// Before the disk is erased, since there is no way back after it.
	backup, pick := pick_backup(c, env)
	for pick != .Picked {
		sentence := ""
		if pick != .Ended {
			ok: bool
			sentence, ok = ask(
				env,
				fmt.aprintf(
					"\nNo backup is open, and what is in %s now would be lost. To go on all the same,\ntype \"%s\"; Enter asks for the backup again: ",
					c.home,
					WITHOUT_BACKUP,
				),
			)
			if !ok {
				pick = .Ended
			}
		}
		if pick == .Ended {
			return refuse(env, 1, "there is no backup to restore")
		}
		if sentence == WITHOUT_BACKUP {
			break
		}
		backup, pick = pick_backup(c, env)
	}
	with_backup := pick == .Picked
	if with_backup {
		fmt.fprintfln(env.out, "\n%s will be restored from the backup of %s.\n", c.home, describe(backup.snapshot))
	}

	// Its exit status means the same here, and it leaves the new file systems
	// mounted.
	if code := execute(env, c.erase, env.stdin); code != 0 {
		return code if code > 0 else 4
	}
	env := env
	env.erased = true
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
	for {
		if !ask_yes(env, fmt.aprintf("\nInstall %s now? [y/N] ", c.host)) {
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

	restored := false
	restoring: for with_backup {
		answer, ok := ask(
			env,
			fmt.aprintf("\nRestore %s from the backup of %s now: yes, no, or another? ", c.home, describe(backup.snapshot)),
		)
		switch answer {
		case "yes", "y":
			code: int
			code, ok = restore_home(c, env, &backup)
			restored = code == 0
		case "no":
			break restoring
		case "another":
			other, picked := pick_backup(c, env)
			if picked == .Picked {
				backup = other
			}
			ok = picked != .Ended
		}
		if !ok {
			say(env, "%s is installed, without its home, and open at %s", c.host, c.mount_point)
			return 4
		}
		if restored {
			break
		}
	}

	if !close_huginn(c, env, true) {
		return 4
	}
	if !restored {
		fmt.fprintfln(
			env.out,
			"\n%s is not restored. To do it later: ravnix-rescue open --rw, then\nravnix-rescue restore --path %s --to %s --overwrite --from local or nas.",
			c.home,
			c.home,
			c.mount_point,
		)
	}
	built := "the one in\n/etc/ravnix/flake"
	if c.flake_date != "" {
		built = strings.concatenate({"last changed on\n", c.flake_date})
	}
	fmt.fprintfln(
		env.out,
		`
%s is installed. The firmware's old entry for it points nowhere now. This
makes a new one:

  efibootmgr --create --disk %s --part 1 --label %s --loader '\EFI\systemd\systemd-bootx64.efi'

An account without a password in the configuration needs one before the first
boot: ravnix-rescue open --rw, then nixos-enter --root %s -c 'passwd NAME'.

Its configuration is from the day the rescue system was built, %s. Update it after the first boot.

Outside the home, files that were only on the old disk are not restored. Among
them is /var/lib/ravnix with the passwords of both backups, whose runs fail
until each is stored again, as ravnix.backup.local.passwordFile and
ravnix.backup.nas.secretsFile say.`,
		c.host,
		c.device,
		c.host,
		c.mount_point,
		built,
	)
	return 0
}

// pick_backup asks where the backup is and which one, and reads so much of it
// that it is sure to be there and to have the home.
pick_backup :: proc(c: Config, env: Env) -> (backup: Backup, pick: Pick) {
	from: string
	for from != "local" && from != "nas" {
		ok: bool
		if from, ok = ask(env, fmt.aprintf("\nRestore %s from the backup: local, nas, or no? ", c.home)); !ok {
			return backup, .Ended
		}
		if from == "no" {
			return backup, .None
		}
	}
	code: int
	if backup.repo, code = open_repository(c, env, from); code == 0 {
		backup.snapshot, code = pick_snapshot(c, env, backup.repo)
	}
	pick = .Picked if code == 0 else .Failed
	// What follows mounts the new disk, for everyone to see.
	if !leave_backup(env, &backup.repo) {
		pick = .Ended
	}
	return
}

pick_snapshot :: proc(c: Config, env: Env, repo: Repository) -> (snapshot: Snapshot, code: int) {
	if !list_snapshots(c, env, repo) {
		return snapshot, refuse(env, 1, UNREADABLE)
	}
	id, ok := ask(env, "Which one, by its ID? [latest] ")
	if !ok {
		return snapshot, refuse(env, 1, "there is no answer")
	}
	if id == "" {
		id = LATEST
	}
	if !is_snapshot(id) {
		return snapshot, refuse(env, 1, "%q is no ID of a backup", id)
	}
	why: string
	if snapshot, why = find_snapshot(c, env, repo, id, c.home); why != "" {
		return snapshot, refuse(env, 1, "%s", why)
	}
	return
}

// restore_home overwrites: the home is new, and what is in it can only be what
// an earlier try left half-written. It is not ok when the process cannot go on.
restore_home :: proc(c: Config, env: Env, backup: ^Backup) -> (code: int, ok: bool) {
	if backup.repo.local {
		code = mount_backup(c, env, &backup.repo)
	}
	if code == 0 {
		code = restore_snapshot(c, env, backup.repo, backup.snapshot, c.home, c.mount_point, true)
	}
	return code, leave_backup(env, &backup.repo)
}
