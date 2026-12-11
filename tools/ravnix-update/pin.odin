// Step 6: pin the private flake on the merged ravnix, build every host of
// it and push its main. Muninn's Claude Code timer pushes to the same main
// twice a day, so a refused push gets one more round: the tool drops its
// own unpushed pin commit and pins again; nobody else's commit is touched.
package ravnix_update

import "core:fmt"
import "core:strconv"
import "core:strings"

// pin updates the private flake's ravnix input, builds the hosts as the
// pin locks them, commits flake.lock and pushes main. A lock that does not
// move is nothing to pin. False is a stop.
pin :: proc(r: ^Runner) -> bool {
	private := r.cfg.private_checkout
	host := remote_host(r, private)
	for attempt in 0 ..< 2 {
		base_res, bok := step_run(r, "find origin/main", git(private, "rev-parse", "origin/main"))
		if !bok {
			stop(r, .Pin, fmt.tprintf("cannot read origin/main in %s", private), base_res)
			return false
		}
		base := strings.clone(strings.trim_space(string(base_res.stdout)), context.temp_allocator)

		key_line(r, "update of the private flake's ravnix pin", host)
		if res, ok := step_run(r, "update the ravnix input", {argv = {"nix", "flake", "update", "ravnix"}, dir = private}); !ok {
			stop(r, .Pin, "nix flake update ravnix fails in the private flake", res)
			return false
		}
		sres, sok := step_run(r, "look for a moved lock", git(private, "status", "--porcelain", "--untracked-files=no"))
		if !sok {
			stop(r, .Pin, "git status fails in the private checkout", sres)
			return false
		}
		if strings.trim_space(string(sres.stdout)) == "" {
			return push_ahead(r, host)
		}
		if !build_private_hosts(r) {
			return false
		}
		subject, serr := pin_subject(r)
		if serr != "" {
			stop(r, .Pin, serr, {})
			return false
		}
		if res, ok := step_run(r, "commit the pin", git(private, "commit", "-m", subject, "--", "flake.lock")); !ok {
			stop(r, .Pin, "cannot commit flake.lock in the private checkout", res)
			return false
		}
		key_line(r, "push of the pin", host)
		pres, pushed := step_run(r, "push main", git(private, "push", "origin", "main"))
		if pushed {
			return true
		}
		if !strings.contains(output_of(pres), "rejected") {
			stop(r, .Pin, "git push origin main fails in the private checkout", pres)
			return false
		}
		if attempt == 1 {
			stop(r, .Pin, "the private main moved again during the retry; run ravnix-update again", pres)
			return false
		}
		// Only our own unpushed pin commit goes: its subject is the pin's
		// and its parent is the origin/main we started from.
		lres, lok := step_run(r, "look at HEAD", git(private, "log", "-1", "--format=%s%n%P"))
		fields := strings.split_lines(strings.trim_space(string(lres.stdout)), context.temp_allocator)
		if !lok || len(fields) != 2 || fields[0] != subject || fields[1] != base {
			stop(r, .Pin, fmt.tprintf("the push was refused and HEAD of %s is not the pin commit, so nothing is reset", private), pres)
			return false
		}
		if res, ok := step_run(r, "drop our pin commit", git(private, "reset", "--hard", "origin/main")); !ok {
			stop(r, .Pin, "cannot drop the pin commit", res)
			return false
		}
		key_line(r, "fetch of the private checkout", host)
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

// push_ahead pushes a private main that the lock left alone but that is
// ahead of its remote: a fix Claude committed there during a stop. A
// refusal is a stop; nothing of it is reset. False is a stop.
push_ahead :: proc(r: ^Runner, host: string) -> bool {
	private := r.cfg.private_checkout
	res, ok := step_run(r, "count the commits to push", git(private, "rev-list", "--count", "origin/main..main"))
	ahead, counted := strconv.parse_int(strings.trim_space(string(res.stdout)), 10)
	if !ok || !counted {
		stop(r, .Pin, fmt.tprintf("cannot compare main with origin/main in %s", private), res)
		return false
	}
	if ahead == 0 {
		hwrite(r.hooks, "ravnix-update: the private flake already pins this ravnix; nothing to push\n")
		return true
	}
	hwrite(r.hooks, fmt.tprintf("ravnix-update: the private flake already pins this ravnix; its main is %d commits ahead, pushing them\n", ahead))
	key_line(r, "push of the private main", host)
	if pres, pok := step_run(r, "push main", git(private, "push", "origin", "main")); !pok {
		stop(r, .Pin, fmt.tprintf("git push origin main fails in %s; the commits stay, push them by hand", private), pres)
		return false
	}
	return true
}

// pin_subject is the commit subject: the pinned ravnix revision (staged
// lock), the inputs the run bumped and today's date.
pin_subject :: proc(r: ^Runner) -> (subject, err: string) {
	private := r.cfg.private_checkout
	if _, ok := step_run(r, "stage the lock", git(private, "add", "flake.lock")); !ok {
		return "", "cannot stage flake.lock in the private checkout"
	}
	res, ok := step_run(r, "read the new lock", git(private, "show", ":flake.lock"))
	if !ok {
		return "", "cannot read the staged flake.lock in the private checkout"
	}
	inputs, lerr := read_lock(res.stdout, context.temp_allocator)
	if lerr != "" {
		return "", fmt.tprintf("cannot read the private flake.lock: %s", lerr)
	}
	rev := ""
	for i in inputs {
		if i.name == "ravnix" {
			rev = i.rev
		}
	}
	if rev == "" {
		return "", "the private flake.lock has no ravnix input"
	}
	y, m, d := date_now(r)
	return fmt.aprintf("chore(flake): pin ravnix %s, %s of %04d-%02d-%02d", short_rev(rev), and_list(r.cfg.inputs), y, m, d), ""
}

// build_private_hosts builds each host of the private flake as it is
// locked now, with no override: the pin holds the merged ravnix, so this is
// what the hosts get. False is a stop.
build_private_hosts :: proc(r: ^Runner) -> bool {
	private := r.cfg.private_checkout
	for host in r.cfg.hosts {
		attr := fmt.tprintf(".#nixosConfigurations.%s.config.system.build.toplevel", host)
		if res, ok := step_run(r, fmt.tprintf("build %s", host), {argv = {"nix", "build", "--no-link", attr}, dir = private}); !ok {
			stop(r, .Pin, fmt.tprintf("%s does not build on the pinned ravnix", host), res)
			return false
		}
	}
	return true
}
