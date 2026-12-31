// Step 6: pin the private flake on the merged ravnix, build every host of
// it and push its main. Muninn's Claude Code timer pushes to the same main
// twice a day, so a refused push gets one more round: the tool drops its
// own unpushed pin commit and pins again; nobody else's commit is touched, and
// none is pushed before the user has seen it.
package ravnix_update

import "core:fmt"
import "core:slice"
import "core:strings"

// pin updates the private flake's ravnix input, builds the hosts as the
// pin locks them, commits flake.lock and pushes main. A lock that does not
// move is nothing to pin. False is a stop.
pin :: proc(r: ^Runner) -> bool {
	private := r.cfg.private_checkout
	remote := remote_url(r, private)
	for attempt in 0 ..< 2 {
		base_res, bok := step_run(r, "find origin/main", git(private, "rev-parse", "origin/main"))
		if !bok {
			stop(r, .Pin, fmt.tprintf("cannot read origin/main in %s", private), base_res)
			return false
		}
		base := strings.clone(strings.trim_space(string(base_res.stdout)), context.temp_allocator)

		progress_text(r, "updating the ravnix pin")
		key_line(r, "update of the private flake's ravnix pin", remote)
		mark_writing(r, "flake.lock")
		if res, ok := step_run(r, "update the ravnix input", {argv = {"nix", "flake", "update", "ravnix"}, dir = private, may_ask = true}); !ok {
			stop_taking_back(r, .Pin, "nix flake update ravnix fails in the private flake", res, private, "flake.lock")
			return false
		}
		// The lock alone: an edit made beside it during the build is no pin.
		sres, sok := step_run(r, "look for a moved lock", git(private, "status", "--porcelain", "--untracked-files=no", "--", "flake.lock"))
		if !sok {
			stop_taking_back(r, .Pin, "git status fails in the private checkout", sres, private, "flake.lock")
			return false
		}
		if strings.trim_space(string(sres.stdout)) == "" {
			done_writing(r)
			pushed, ok := push_ahead(r, remote)
			switch {
			case !ok:
			case pushed == 1:
				progress_end(r, "1 commit pushed")
			case pushed > 1:
				progress_end(r, fmt.tprintf("%d commits pushed", pushed))
			case:
				progress_end(r, "nothing to pin")
			}
			return ok
		}
		if failed, res := build_private_hosts(r); failed != "" {
			left := take_back(r, private, "flake.lock")
			stop(r, .Pin, fmt.tprintf("%s does not build on the pinned ravnix%s", failed, left if left != "" else "; the pin was taken back; nix flake update ravnix brings it back"), res, waiting_hint(r))
			return false
		}
		subject, rev, serr := pin_subject(r)
		if serr != "" {
			stop_taking_back(r, .Pin, serr, {}, private, "flake.lock")
			return false
		}
		if !unlock_to_sign(r, .Pin, private, "flake.lock") {
			return false
		}
		if res, ok := step_run(r, "commit the pin", git(private, "commit", "-m", subject, "--", "flake.lock")); !ok {
			stop_taking_back(r, .Pin, "cannot commit flake.lock in the private checkout", res, private, "flake.lock")
			return false
		}
		keep_pin(r, subject)
		done_writing(r)
		tip, listed := may_push(r)
		if !listed {
			return false
		}
		progress_text(r, "pushing")
		key_line(r, "push of the pin", remote)
		pres, pushed := step_run(r, "push main", push_main(private, tip))
		if pushed {
			progress_end(r, fmt.tprintf("ravnix %s pinned and pushed", short_rev(rev)))
			return true
		}
		if !strings.contains(output_of(pres), "rejected") {
			stop(r, .Pin, "git push origin main fails in the private checkout", pres)
			return false
		}
		// Only our own unpushed pin commit goes: its subject is the pin's
		// and its parent is the origin/main we started from. After the second
		// refusal too, or main and its remote went apart for the next run.
		lres, lok := step_run(r, "look at HEAD", git(private, "log", "-1", "--format=%s%n%P"))
		fields := strings.split_lines(strings.trim_space(string(lres.stdout)), context.temp_allocator)
		if !lok || len(fields) != 2 || fields[0] != subject || fields[1] != base {
			stop(r, .Pin, fmt.tprintf("the push was refused and HEAD of %s is not the pin commit, so nothing is reset", private), pres)
			return false
		}
		// --keep refuses rather than lose an edit made meanwhile.
		if res, ok := step_run(r, "drop our pin commit", git(private, "reset", "--keep", "origin/main")); !ok {
			stop(r, .Pin, "cannot drop the pin commit", res)
			return false
		}
		if attempt == 1 {
			stop(r, .Pin, "the private main moved again during the retry; our pin commit is dropped, run ravnix-update again", pres)
			return false
		}
		key_line(r, "fetch of the private checkout", remote)
		if res, ok := step_run(r, "fetch", git(private, "fetch", "origin")); !ok {
			stop(r, .Pin, "git fetch origin fails in the private checkout", res)
			return false
		}
		if res, ok := step_run(r, "fast-forward main", git(private, "merge", "--ff-only", "origin/main")); !ok {
			stop(r, .Pin, "cannot fast-forward main in the private checkout", res)
			return false
		}
	}
	return false
}

// keep_pin notes the pin commit just made as this tool's own, for done_writing
// to save. It is the one checked out, with the pin's subject: the tip of main may
// be somebody else's by now. One that is not noted is asked about.
keep_pin :: proc(r: ^Runner, subject: string) {
	res, ok := step_run(r, "find the pin commit", git(r.cfg.private_checkout, "log", "-1", "--format=%H %s"))
	tip, _, title := strings.partition(strings.trim_space(string(res.stdout)), " ")
	if !ok || title != subject {
		return
	}
	own := make([]string, len(r.state.pins) + 1)
	copy(own, r.state.pins)
	own[len(r.state.pins)] = strings.clone(tip)
	r.state.pins = own
}

// may_push lists the commits that a push of the private main would bring to its
// remote and that this tool did not make, a fix of Claude's among them, and asks
// whether they go too. None is a yes without a question. Only a yes pushes;
// anything else, and the end of input, is a stop, and then ok is false. tip is
// the commit of main that the list ends at: the caller pushes that one, so a
// commit made after the list stays local.
may_push :: proc(r: ^Runner) -> (tip: string, ok: bool) {
	private := r.cfg.private_checkout
	found, tres := branch_tip(r, private, "main")
	// An empty source in the refspec would delete the remote's main.
	if found == "" {
		stop(r, .Pin, fmt.tprintf("cannot read main in %s, so nothing is pushed", private), tres)
		return "", false
	}
	tip = strings.clone(found, context.temp_allocator)
	res, listed := step_run(r, "list what would be pushed", git(private, "log", "--reverse", "--format=%H %h %s", fmt.tprintf("origin/main..%s", tip)))
	if !listed {
		stop(r, .Pin, fmt.tprintf("cannot list the commits of main that origin/main lacks in %s, so nothing is pushed", private), res)
		return "", false
	}
	list := strings.builder_make(context.temp_allocator)
	others := 0
	rest := string(res.stdout)
	for line in strings.split_lines_iterator(&rest) {
		sha, _, shown := strings.partition(line, " ")
		if sha == "" || slice.contains(r.state.pins, sha) {
			continue
		}
		others += 1
		fmt.sbprintf(&list, "  %s\n", shown)
	}
	if others == 0 {
		return tip, true
	}
	say(r, fmt.tprintf("ravnix-update: the private main has %d commits that this tool did not make:\n%s", others, strings.to_string(list)))
	if yes, _ := ask_yes(r, "Push these commits too? [y/N] ", "the private main has commits of others, answer whether to push them too"); yes {
		return tip, true
	}
	stop(r, .Pin, fmt.tprintf("the commits of others on main in %s were not confirmed, so nothing is pushed", private), {}, "push or drop them, or start ravnix-update again and answer y")
	return "", false
}

// push_main pushes the commit tip, not the branch: main may have grown since.
push_main :: proc(private, tip: string) -> Cmd {
	return git(private, "push", "origin", fmt.tprintf("%s:main", tip))
}

// push_ahead pushes a private main that the lock left alone but that is
// ahead of its remote: a fix Claude committed there during a stop. The
// hosts are built first, as before any push. A refusal is a stop; nothing of
// it is reset. pushed is how many commits went; false is a stop.
push_ahead :: proc(r: ^Runner, remote: string) -> (pushed: int, ok: bool) {
	private := r.cfg.private_checkout
	ahead, res, counted := count_commits(r, private, "origin/main..main")
	if !counted {
		stop(r, .Pin, fmt.tprintf("cannot compare main with origin/main in %s", private), res)
		return 0, false
	}
	if ahead == 0 {
		say(r, "ravnix-update: the private flake already pins this ravnix; nothing to push\n")
		return 0, true
	}
	say(r, fmt.tprintf("ravnix-update: the private flake already pins this ravnix; its main is %d commits ahead, building and pushing them\n", ahead))
	if failed, bres := build_private_hosts(r); failed != "" {
		stop(r, .Pin, fmt.tprintf("%s does not build on the private main; its commits are not pushed", failed), bres, waiting_hint(r))
		return 0, false
	}
	tip, listed := may_push(r)
	if !listed {
		return 0, false
	}
	progress_text(r, "pushing")
	key_line(r, "push of the private main", remote)
	if pres, pok := step_run(r, "push main", push_main(private, tip)); !pok {
		stop(r, .Pin, fmt.tprintf("git push origin main fails in %s; the commits stay, push them by hand", private), pres)
		return 0, false
	}
	return ahead, true
}

// pin_subject is the commit subject: the pinned ravnix revision (staged
// lock), the inputs of ravnix that moved between the old pin and the new
// one, and today's date. The inputs are the lock difference of ravnix's own
// flake.lock at the two revisions; when one is not in the checkout, none is
// named. rev is the new revision.
pin_subject :: proc(r: ^Runner) -> (subject, rev, err: string) {
	private := r.cfg.private_checkout
	// Before the stage: HEAD still holds the old pin.
	old_rev := ""
	if ores, ook := step_run(r, "read the old lock", git(private, "show", "HEAD:flake.lock")); ook {
		if inputs, oerr := read_lock(ores.stdout, context.temp_allocator); oerr == "" {
			old, _ := find_input(inputs, "ravnix")
			old_rev = old.rev
		}
	}
	if _, ok := step_run(r, "stage the lock", git(private, "add", "flake.lock")); !ok {
		return "", "", "cannot stage flake.lock in the private checkout"
	}
	res, ok := step_run(r, "read the new lock", git(private, "show", ":flake.lock"))
	if !ok {
		return "", "", "cannot read the staged flake.lock in the private checkout"
	}
	inputs, lerr := read_lock(res.stdout, context.temp_allocator)
	if lerr != "" {
		return "", "", fmt.tprintf("cannot read the private flake.lock: %s", lerr)
	}
	ravnix, _ := find_input(inputs, "ravnix")
	rev = strings.clone(ravnix.rev)
	if rev == "" {
		return "", "", "the private flake.lock has no ravnix input"
	}
	y, m, d := date_now(r)
	what := fmt.tprintf("ravnix %s", short_rev(rev))
	if names := moved_in_ravnix(r, old_rev, rev); len(names) > 0 {
		what = fmt.tprintf("%s, %s", what, and_list(names))
	}
	return fmt.aprintf("chore(flake): pin %s of %04d-%02d-%02d", what, y, m, d), rev, ""
}

// moved_in_ravnix names the inputs that ravnix's flake.lock moved from old
// to new, and only those this tool bumps (r.cfg.inputs). It names none when
// either revision or its lock cannot be read.
moved_in_ravnix :: proc(r: ^Runner, old, new: string) -> []string {
	if old == "" || new == "" {
		return nil
	}
	ravnix := r.cfg.ravnix_checkout
	ores, ook := step_run(r, "read ravnix's old lock", git(ravnix, "show", fmt.tprintf("%s:flake.lock", old)))
	nres, nok := step_run(r, "read ravnix's new lock", git(ravnix, "show", fmt.tprintf("%s:flake.lock", new)))
	if !ook || !nok {
		return nil
	}
	changes, err := lock_diff(ores.stdout, nres.stdout, context.temp_allocator)
	if err != "" {
		return nil
	}
	names := make([]string, len(changes), context.temp_allocator)
	n := 0
	for c in changes {
		// ravnix may have moved other inputs by hand since the last pin.
		if slice.contains(r.cfg.inputs, c.name) {
			names[n] = c.name
			n += 1
		}
	}
	return names[:n]
}

// build_private_hosts builds each host of the private flake as it is
// locked now, with no override: the pin holds the merged ravnix, so this is
// what the hosts get. It returns the first host that does not build, "" when
// all do, and what its build printed.
build_private_hosts :: proc(r: ^Runner) -> (failed: string, res: Run_Result) {
	private := r.cfg.private_checkout
	for host in r.cfg.hosts {
		attr := fmt.tprintf(".#nixosConfigurations.%s.config.system.build.toplevel", host)
		progress_text(r, fmt.tprintf("building %s on the pinned ravnix", host))
		ok: bool
		if res, ok = step_run(r, fmt.tprintf("build %s", host), {argv = {"nix", "build", "--no-link", attr}, dir = private}); !ok {
			return host, res
		}
	}
	return "", {}
}
