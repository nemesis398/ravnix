// Step 4: build every host of the private flake against the branch and
// say what changes: the inputs that moved, kernel and NVIDIA driver of each
// host old and new, and how its closure grows or shrinks. "Old" is what the
// private flake builds as it is locked now, before the pin.
package ravnix_update

import "core:fmt"
import "core:strconv"
import "core:strings"

// The NVIDIA driver's version, or "none" where the driver is off or the
// option is absent; applied to config.hardware.
NVIDIA_VERSION :: `h: if h.nvidia.enabled or false then h.nvidia.package.version else "none"`

Host_Summary :: struct {
	host:                   string,
	old_kernel, new_kernel: string,
	old_nvidia, new_nvidia: string,
	// The old toplevel is in this machine's store; only then is there a
	// closure difference.
	old_on_machine:         bool,
	// The size change of the closure and how many packages changed, as
	// "+1.0 MiB in 2 packages"; "" when the old closure is not here.
	closure:                string,
}

Summary :: struct {
	changes: []Input_Change,
	hosts:   []Host_Summary,
}

// build_hosts builds each configured host with ravnix overridden by the
// checkout, and collects the summary. A host that does not build is a stop
// at Build; then it is false.
build_hosts :: proc(r: ^Runner) -> (s: Summary, ok: bool) {
	ravnix := r.cfg.ravnix_checkout
	private := r.cfg.private_checkout
	override := fmt.aprintf("git+file:%s", ravnix)
	s.changes, _ = moved_inputs(r)
	// The private flake fetches its homelab input over SSH from its own
	// remote's host when it is not in the store yet.
	key_line(r, "build of the hosts in the private flake", remote_url(r, private))
	hosts := make([dynamic]Host_Summary)
	// The first eval of the private flake may fetch an input over SSH.
	first_eval := true
	for host in r.cfg.hosts {
		h := Host_Summary{host = host}
		ref :: proc(private, host, attr: string) -> string {
			return fmt.aprintf("%s#nixosConfigurations.%s.config.%s", private, host, attr)
		}
		toplevel := ref(private, host, "system.build.toplevel")
		kernel := ref(private, host, "boot.kernelPackages.kernel.version")
		hardware := ref(private, host, "hardware")

		progress_text(r, fmt.tprintf("%s: reading the old version", host))
		old_path := ""
		defer first_eval = false
		if res, eok := step_run(r, fmt.tprintf("evaluate the old %s", host), {argv = {"nix", "eval", "--raw", toplevel}, dir = private, may_ask = first_eval}); eok {
			old_path = strings.clone(strings.trim_space(string(res.stdout)))
		}
		progress_text(r, fmt.tprintf("%s: comparing versions", host))
		if old_path != "" {
			_, h.old_on_machine = step_run(r, fmt.tprintf("look for the old %s", host), {argv = {"nix", "path-info", old_path}, dir = private})
		}
		h.old_kernel = eval_text(r, {"nix", "eval", "--raw", kernel}, private)
		h.new_kernel = eval_text(r, {"nix", "eval", "--raw", "--override-input", "ravnix", override, kernel}, private)
		h.old_nvidia = eval_text(r, {"nix", "eval", "--raw", hardware, "--apply", NVIDIA_VERSION}, private)
		h.new_nvidia = eval_text(r, {"nix", "eval", "--raw", "--override-input", "ravnix", override, hardware, "--apply", NVIDIA_VERSION}, private)

		progress_text(r, fmt.tprintf("%s: building", host))
		res, bok := step_run(r, fmt.tprintf("build %s", host), {argv = {"nix", "build", "--no-link", "--print-out-paths", "--override-input", "ravnix", override, toplevel}, dir = private})
		new_path := strings.trim_space(string(res.stdout))
		if !bok || new_path == "" {
			stop(r, .Build, fmt.tprintf("%s does not build on the branch %s", host, r.state.branch), res)
			return s, false
		}
		new_path = strings.clone(new_path)
		if h.old_on_machine {
			progress_text(r, fmt.tprintf("%s: comparing the closures", host))
			// The whole difference goes to the log; the summary keeps the sum.
			if dres, dok := step_run(r, fmt.tprintf("compare the closures of %s", host), {argv = {"nix", "store", "diff-closures", old_path, new_path}, dir = private}); dok {
				h.closure = closure_change(string(dres.stdout))
			} else {
				h.closure = "not compared"
			}
		}
		append(&hosts, h)
	}
	s.hosts = hosts[:]
	progress_end(r, fmt.tprintf("%s build", and_list(r.cfg.hosts)))
	return s, true
}

// moved_inputs is the lock difference of the checkout's HEAD against main;
// ok is false when it cannot be read (no change is an empty list and ok), and
// the summary then lists no inputs.
moved_inputs :: proc(r: ^Runner) -> (changes: []Input_Change, ok: bool) {
	dir := r.cfg.ravnix_checkout
	old, ook := step_run(r, "read main's lock", git(dir, "show", "main:flake.lock"))
	new, nok := step_run(r, "read the branch's lock", git(dir, "show", "HEAD:flake.lock"))
	if !ook || !nok {
		return nil, false
	}
	list, err := lock_diff(old.stdout, new.stdout)
	if err != "" {
		log_line(r, fmt.tprintf("cannot compare the locks: %s\n", err))
		return nil, false
	}
	return list, true
}

// remote_url is the URL of the checkout's main remote, "" when it has none.
remote_url :: proc(r: ^Runner, dir: string) -> string {
	remote := main_remote(r, dir)
	res, ok := step_run(r, "find the remote's URL", git(dir, "remote", "get-url", remote))
	if !ok {
		return ""
	}
	return strings.trim_space(string(res.stdout))
}

// eval_text is what a nix eval --raw prints, "?" when it fails; it only
// informs the summary, the build decides.
eval_text :: proc(r: ^Runner, argv: []string, dir: string) -> string {
	res, ok := step_run(r, "evaluate a version", {argv = argv, dir = dir})
	text := strings.trim_space(string(res.stdout))
	if !ok || text == "" {
		return "?"
	}
	return strings.clone(text)
}

// closure_change sums what nix store diff-closures prints: one line per
// package, its size change last ("+12.3 KiB"), colored on a terminal.
// diff-closures prints no total, so the total is this sum.
closure_change :: proc(diff: string) -> string {
	kib: f64
	packages := 0
	rest := diff
	for raw in strings.split_lines_iterator(&rest) {
		line := strings.trim_space(strip_ansi(raw))
		if line == "" {
			continue
		}
		packages += 1
		cut := max(strings.last_index(line, ", "), strings.last_index(line, ": "))
		if cut < 0 {
			continue
		}
		words := strings.fields(line[cut + 2:], context.temp_allocator)
		if len(words) != 2 {
			continue
		}
		n, nok := strconv.parse_f64(words[0])
		if !nok {
			continue
		}
		switch words[1] {
		case "KiB":
			kib += n
		case "MiB":
			kib += n * 1024
		case "GiB":
			kib += n * 1024 * 1024
		case "TiB":
			kib += n * 1024 * 1024 * 1024
		}
	}
	if packages == 0 {
		return strings.clone("unchanged")
	}
	size: string
	switch a := abs(kib); {
	case a >= 1024 * 1024:
		size = fmt.tprintf("%+.1f GiB", kib / (1024 * 1024))
	case a >= 1024:
		size = fmt.tprintf("%+.1f MiB", kib / 1024)
	case:
		size = fmt.tprintf("%+.1f KiB", kib)
	}
	return fmt.aprintf("%s in %d package%s", size, packages, "" if packages == 1 else "s")
}

// strip_ansi drops the terminal's color sequences (ESC [ ... letter).
strip_ansi :: proc(s: string) -> string {
	if strings.index_byte(s, 0x1b) < 0 {
		return s
	}
	b := strings.builder_make(context.temp_allocator)
	i := 0
	for i < len(s) {
		if s[i] == 0x1b && i + 1 < len(s) && s[i + 1] == '[' {
			j := i + 2
			for j < len(s) && !((s[j] >= 'A' && s[j] <= 'Z') || (s[j] >= 'a' && s[j] <= 'z')) {
				j += 1
			}
			i = j + 1
			continue
		}
		strings.write_byte(&b, s[i])
		i += 1
	}
	return strings.to_string(b)
}

// summary_text is the moved inputs and one line per host, in the temp allocator.
summary_text :: proc(s: Summary) -> string {
	b := strings.builder_make(context.temp_allocator)
	if len(s.changes) == 0 {
		strings.write_string(&b, "Inputs: none moved\n")
	} else {
		strings.write_string(&b, "Inputs:\n")
		for c in s.changes {
			fmt.sbprintfln(&b, "  %s", format_change(c))
		}
	}
	for h in s.hosts {
		closure := fmt.tprintf("closure %s", h.closure) if h.old_on_machine else "old closure not on this machine"
		fmt.sbprintfln(&b, "%s: kernel %s -> %s, nvidia %s -> %s, %s", h.host, h.old_kernel, h.new_kernel, h.old_nvidia, h.new_nvidia, closure)
	}
	return strings.to_string(b)
}
