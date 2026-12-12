// One run: rclone up, then each host in turn, then rclone down and the
// report. A host's failure never stops the next host (README.md, "A run").
package ravnix_restic_job

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sys/linux"
import "core:time"

Job :: struct {
	cfg:           Config,
	env:           Env,
	opts:          Options,
	out, err:      ^os.File,
	// check: no copy, no forget, no ledger write, no push.
	check:         bool,
	// RESTIC_JOB_PRUNE=on: --prune, else --dry-run.
	armed:         bool,
	restic:        string,
	rclone:        string,
	retention:     string,
	internxt_pass: string,
	// rest:http+unix://SOCK:/, once rclone listens.
	internxt:      string,
	// Internxt's chunker polynomial, read once per run.
	ix_poly:       string,
	ix_poly_read:  bool,
}

// What became of one host. failure is "" when every step passed; stale is
// "" when its newest snapshot is young enough. Both are short, for the
// report.
Host_Result :: struct {
	host:    string,
	failure: string,
	stale:   string,
}

Snapshot :: struct {
	id:       string,
	original: string,
	hostname: string,
	time:     string,
}

// The limit of restic's and ravnix-retention's output.
MAX_OUTPUT :: 64 << 20
RETRY_LOCK :: "30m"
CONNECTIONS :: "rest.connections=4"

run_job :: proc(job: ^Job) -> int {
	if job.check {
		fmt.fprintln(job.out, "ravnix-restic-job: check: no copy, no forget, no ledger write")
	} else if job.armed {
		fmt.fprintln(job.out, "ravnix-restic-job: run, pruning for real (RESTIC_JOB_PRUNE=on)")
	} else {
		fmt.fprintln(job.out, "ravnix-restic-job: run, prune as a dry run (RESTIC_JOB_PRUNE is not on)")
	}
	results := make([]Host_Result, len(job.cfg.hosts))
	// The free space comes first, and rclone about has ended before rclone
	// serve starts: both may write rclone.conf.
	free := check_free_space(job)
	blocked := free.state == .Below_Min || free.state == .Unreadable || free.state == .Stopped
	server: Server
	why: string
	if !blocked {
		server, why = serve_start(job.rclone, job.cfg.internxt_remote, job.env.tmp, job.opts)
	}
	if free.state == .Stopped || (why != "" && stop_requested(job.opts.stop_fd)) {
		for h, i in job.cfg.hosts {
			results[i] = {host = h, failure = "not run (stopped)"}
		}
	} else if blocked {
		fmt.fprintfln(job.err, "ravnix-restic-job: %s, so no host runs", free.why)
		for h, i in job.cfg.hosts {
			results[i] = {host = h, failure = free.failure}
		}
	} else if why != "" {
		fmt.fprintfln(job.err, "ravnix-restic-job: Internxt cannot be reached, so no host runs: %s", why)
		for h, i in job.cfg.hosts {
			results[i] = {host = h, failure = "internxt unreachable"}
		}
	} else {
		if free.state == .Low {
			fmt.fprintfln(job.err, "ravnix-restic-job: warning: %s", free.why)
		}
		job.internxt = strings.concatenate({"rest:http+unix://", server.sock, ":/"})
		for h, i in job.cfg.hosts {
			if stop_requested(job.opts.stop_fd) {
				results[i] = {host = h, failure = "not run (stopped)"}
				continue
			}
			results[i] = run_host(job, h)
		}
		serve_stop(&server, job.opts)
	}

	// A stop ends the run with its report and a failure, also when it came
	// after the last host's last step.
	stopped := stop_requested(job.opts.stop_fd)
	if stopped {
		fmt.fprintln(job.err, "ravnix-restic-job: stopped by SIGTERM or SIGINT: the running restic was asked to end with SIGINT, which removes its lock; a lock it left is removed by the next run's unlock")
	}
	items := make([dynamic]string, len(results), len(results) + 1)
	hosts_ok := !stopped
	for r, i in results {
		items[i] = report_item(r)
		hosts_ok &&= r.failure == "" && r.stale == ""
	}
	// Low on space: the hosts ran, the exit is theirs, the push is down.
	all_ok := hosts_ok
	if free.state == .Low {
		append(&items, fmt.aprintf("internxt low: %d GiB free", free.free_gib))
		all_ok = false
	}
	msg := strings.join(items[:], ", ")
	if stopped {
		msg = strings.concatenate({"stopped: ", msg})
	}
	fmt.fprintfln(job.out, "ravnix-restic-job: %s: %s", "check" if job.check else "report", msg)
	if !job.check {
		push_report(job, "up" if all_ok else "down", msg)
	}
	return 0 if hosts_ok else 1
}

Free_State :: enum {
	// No limit is set, and rclone about was not asked.
	Skipped,
	Ok,
	// Below warn_free_gib; the hosts run.
	Low,
	Below_Min,
	Unreadable,
	Stopped,
}

Free_Space :: struct {
	state:    Free_State,
	free_gib: int,
	// For the log: what is wrong, a sentence that fits before ", so no host
	// runs".
	why:      string,
	// For the report: what each host is said to have.
	failure:  string,
}

GIB :: 1 << 30
// rclone about --json is a few lines.
MAX_ABOUT :: 1 << 20

// check_free_space asks `rclone about REMOTE: --json` how much Internxt has
// free, when min_free_gib or warn_free_gib is set, and waits for rclone to
// end (a call over the short timeout is interrupted), since rclone serve
// starts next and both may write rclone.conf. A free space below a limit is
// compared in bytes, so a byte short of the minimum is below it.
check_free_space :: proc(job: ^Job) -> (res: Free_Space) {
	min_gib, warn_gib := job.cfg.min_free_gib, job.cfg.warn_free_gib
	if min_gib == 0 && warn_gib == 0 {
		return
	}
	unreadable :: proc(format: string, args: ..any) -> Free_Space {
		return {state = .Unreadable, why = fmt.aprintf(format, ..args), failure = "internxt free space unreadable"}
	}
	if stop_requested(job.opts.stop_fd) {
		return {state = .Stopped}
	}
	remote := job.cfg.internxt_remote
	colon := strings.index_byte(remote, ':')
	if colon <= 0 {
		return unreadable("the free space of Internxt cannot be read: internxt_remote %q has no REMOTE: part", remote)
	}
	cmd := run_child({job.rclone, "about", remote[:colon + 1], "--json"}, nil, job.opts.short_timeout, MAX_ABOUT, stop = job.opts.stop_fd, grace = job.opts.stop_grace)
	switch {
	case cmd.start_error != "":
		return unreadable("the free space of Internxt cannot be read: %s cannot start: %s", job.rclone, cmd.start_error)
	case cmd.stopped:
		return {state = .Stopped}
	case cmd.timed_out:
		return unreadable("the free space of Internxt cannot be read: rclone about did not finish within %v", job.opts.short_timeout)
	case cmd.too_much:
		return unreadable("the free space of Internxt cannot be read: rclone about printed more than %d KiB", MAX_ABOUT >> 10)
	case cmd.exit_code != 0:
		return unreadable("the free space of Internxt cannot be read: rclone about exited with %d:\n%s", cmd.exit_code, strings.trim_space(string(cmd.stderr)))
	}
	value, err := json.parse_string(string(cmd.stdout), parse_integers = true)
	if err != nil {
		return unreadable("the free space of Internxt cannot be read: rclone about did not print JSON (%v)", err)
	}
	obj, is_obj := value.(json.Object)
	n, is_int := obj["free"].(json.Integer)
	if !is_obj || !is_int || n < 0 {
		return unreadable("the free space of Internxt cannot be read: rclone about's JSON has no whole number in free")
	}
	res.free_gib = int(n / GIB)
	switch {
	case min_gib > 0 && n < i64(min_gib) * GIB:
		res.state = .Below_Min
		res.why = fmt.aprintf("Internxt has %d GiB free, below the minimum of %d GiB (min_free_gib)", res.free_gib, min_gib)
		res.failure = fmt.aprintf("internxt below %d GiB free", min_gib)
	case warn_gib > 0 && n < i64(warn_gib) * GIB:
		res.state = .Low
		res.why = fmt.aprintf("Internxt has %d GiB free, below the warning line of %d GiB (warn_free_gib)", res.free_gib, warn_gib)
	case:
		res.state = .Ok
	}
	return
}

report_item :: proc(r: Host_Result) -> string {
	switch {
	case r.failure != "" && r.stale != "":
		return strings.concatenate({r.host, " ", r.failure, " and ", r.stale})
	case r.failure != "":
		return strings.concatenate({r.host, " ", r.failure})
	case r.stale != "":
		return strings.concatenate({r.host, " ", r.stale})
	}
	return strings.concatenate({r.host, " ok"})
}

// run_host runs one host's steps, in the README's order, until one fails.
run_host :: proc(job: ^Job, host: string) -> (r: Host_Result) {
	r.host = host
	fail :: proc(job: ^Job, r: ^Host_Result, short: string, format: string, args: ..any) -> Host_Result {
		r.failure = "stopped" if stop_requested(job.opts.stop_fd) else short
		fmt.fprintf(job.err, "ravnix-restic-job: %s: ", r.host)
		fmt.fprintfln(job.err, format, ..args)
		return r^
	}
	repo := strings.concatenate({job.cfg.data_dir, "/", host})
	pass := strings.concatenate({job.cfg.secrets_dir, "/", host, ".pass"})
	ledger := strings.concatenate({job.cfg.state_dir, "/copied/", host})
	nas := []string{"-r", repo, "--password-file", pass}
	ix := []string{"-r", job.internxt, "-o", CONNECTIONS, "--password-file", job.internxt_pass}
	fmt.fprintfln(job.out, "== %s", host)

	if !os.is_dir(repo) {
		return fail(job, &r, "no repository", "its repository %s is not a directory", repo)
	}
	if !os.is_file(pass) {
		return fail(job, &r, "no password file", "its password file %s is not a file", pass)
	}

	// A restic that was killed leaves its lock, which on the shared Internxt
	// repository would block every later copy and the other machines'
	// backups. unlock without --remove-all removes only stale locks: one
	// that is not refreshed, or whose process on this machine is gone; a
	// live run's lock stays. A failed unlock is a warning: the steps below
	// wait for a lock with --retry-lock, and fail on their own. check
	// removes nothing.
	if !job.check {
		if _, ok := restic(job, host, cat(nas, {"unlock"}), job.opts.short_timeout); !ok {
			fmt.fprintfln(job.err, "ravnix-restic-job: %s: warning: the stale locks of its NAS repository were not removed; the run goes on", host)
		}
		if _, ok := restic(job, host, cat(ix, {"unlock"}), job.opts.short_timeout); !ok {
			fmt.fprintfln(job.err, "ravnix-restic-job: %s: warning: the stale locks of the Internxt repository were not removed; the run goes on", host)
		}
	}

	// The NAS's snapshots: the originals of the host's copies, and its age.
	listed, ok := restic(job, host, cat(nas, {"snapshots", "--json", "--retry-lock", RETRY_LOCK}), job.opts.short_timeout)
	if !ok {
		return fail(job, &r, "nas unreadable", "its snapshots on the NAS cannot be listed")
	}
	on_nas, why := parse_snapshots(listed)
	if why != "" {
		return fail(job, &r, "nas unreadable", "restic's list of its NAS snapshots %s", why)
	}
	r.stale = staleness(job, on_nas, host)

	// The chunker polynomials.
	if !job.ix_poly_read {
		job.ix_poly_read = true
		text, read := restic(job, host, cat(ix, {"cat", "config", "--json"}), job.opts.short_timeout)
		if read {
			job.ix_poly, why = parse_polynomial(text)
			if why != "" {
				fmt.fprintfln(job.err, "ravnix-restic-job: the Internxt repository's config %s", why)
			}
		}
	}
	if job.ix_poly == "" {
		return fail(job, &r, "internxt unreadable", "the Internxt repository's chunker polynomial cannot be read")
	}
	text, read := restic(job, host, cat(nas, {"cat", "config", "--json"}), job.opts.short_timeout)
	if !read {
		return fail(job, &r, "nas unreadable", "its repository's config cannot be read")
	}
	poly: string
	if poly, why = parse_polynomial(text); why != "" {
		return fail(job, &r, "nas unreadable", "its repository's config %s", why)
	}
	if poly != job.ix_poly {
		return fail(job, &r, "chunker polynomial differs", "its repository's chunker polynomial %s differs from the Internxt repository's %s, so a copy would store every snapshot again in full; make a new repository with --copy-chunker-params (README.md, \"Checking the chunker parameters\")", poly, job.ix_poly)
	}

	// The ledger check.
	keys := make(map[string]struct{})
	for s in on_nas {
		keys[original_of(s)] = {}
	}
	before, listed_ok := list_internxt(job, host, ix)
	if !listed_ok {
		return fail(job, &r, "internxt unreadable", "its snapshots on Internxt cannot be listed")
	}
	recorded, exists, lwhy := read_ledger(ledger)
	if lwhy != "" {
		return fail(job, &r, "ledger unreadable", "%s; restore it from the backup of the state directory", lwhy)
	}
	if !exists {
		if len(before) > 0 {
			return fail(job, &r, "no ledger", "Internxt holds %d snapshots of %s, and there is no ledger %s to say this job copied them, so another machine may be using the name. Either restore %s from the backup of the state directory; or, once you have checked that every one of them is this host's, write their ids into it, one per line (restic snapshots --host %s --json on the Internxt repository); or give this host another name", len(before), host, ledger, ledger, host)
		}
		if job.check {
			fmt.fprintfln(job.out, "%s: no ledger and nothing on Internxt: a run starts an empty ledger", host)
		} else {
			if why = write_ledger(job.cfg.state_dir, host, {}); why != "" {
				return fail(job, &r, "ledger write failed", "%s", why)
			}
			fmt.fprintfln(job.out, "%s: started an empty ledger %s", host, ledger)
		}
	} else if s, found := foreign_snapshot(before, recorded, keys); found {
		return fail(job, &r, "foreign snapshot", "the Internxt snapshot %s of %s (taken %s, original %s) is not in the ledger %s and is no copy of a snapshot on the NAS: another machine is using the name %s; nothing is copied or pruned for it", short(s.id), host, s.time, short(s.original) if s.original != "" else "none", ledger, host)
	}

	nas_flags, ix_flags: []string
	if job.check {
		if nas_flags, why = retention_flags(job, "nas", host); why != "" {
			return fail(job, &r, "retention failed", "%s", why)
		}
		if ix_flags, why = retention_flags(job, "internxt", host); why != "" {
			return fail(job, &r, "retention failed", "%s", why)
		}
		return r
	}

	// Copy first, then the ledger, and only then a prune.
	fmt.fprintfln(job.out, "%s: copying to Internxt", host)
	if _, ok = restic(job, host, cat(ix, {"copy", "--retry-lock", RETRY_LOCK, "--from-repo", repo, "--from-password-file", pass, "--host", host}), job.opts.long_timeout, show = true); !ok {
		return fail(job, &r, "copy failed", "the copy to Internxt failed; nothing is pruned")
	}
	// The NAS again: a backup that landed after the first listing has been
	// copied too, and its copy's original is in this list, not the first.
	listed, ok = restic(job, host, cat(nas, {"snapshots", "--json", "--retry-lock", RETRY_LOCK}), job.opts.short_timeout)
	if !ok {
		return fail(job, &r, "nas unreadable", "its snapshots on the NAS cannot be listed after the copy; nothing is pruned")
	}
	now_on_nas: []Snapshot
	if now_on_nas, why = parse_snapshots(listed); why != "" {
		return fail(job, &r, "nas unreadable", "restic's list of its NAS snapshots after the copy %s; nothing is pruned", why)
	}
	for s in now_on_nas {
		keys[original_of(s)] = {}
	}
	after: []Snapshot
	if after, listed_ok = list_internxt(job, host, ix); !listed_ok {
		return fail(job, &r, "internxt unreadable", "its snapshots on Internxt cannot be listed after the copy; nothing is pruned")
	}
	// The same rule after the copy: a snapshot that came in under the name
	// meanwhile is no copy of this job's, and must not enter the ledger.
	if s, found := foreign_snapshot(after, recorded, keys); found {
		return fail(job, &r, "foreign snapshot", "the Internxt snapshot %s of %s (taken %s, original %s) appeared during the copy, is not in the ledger %s and is no copy of a snapshot on the NAS: another machine is using the name %s; the ledger is not written and nothing is pruned", short(s.id), host, s.time, short(s.original) if s.original != "" else "none", ledger, host)
	}
	next := next_ledger(after)
	if why = write_ledger(job.cfg.state_dir, host, next); why != "" {
		return fail(job, &r, "ledger write failed", "%s; nothing is pruned", why)
	}

	if nas_flags, why = retention_flags(job, "nas", host); why != "" {
		return fail(job, &r, "retention failed", "%s; nothing is pruned", why)
	}
	if ix_flags, why = retention_flags(job, "internxt", host); why != "" {
		return fail(job, &r, "retention failed", "%s; nothing is pruned", why)
	}
	mode := "--prune" if job.armed else "--dry-run"
	fmt.fprintfln(job.out, "%s: forget on the NAS (%s)", host, mode)
	if _, ok = restic(job, host, cat(nas, {"forget", "--retry-lock", RETRY_LOCK}, nas_flags, {mode}), job.opts.long_timeout, show = true); !ok {
		return fail(job, &r, "nas prune failed", "the forget on the NAS failed")
	}
	fmt.fprintfln(job.out, "%s: forget on Internxt (%s)", host, mode)
	if _, ok = restic(job, host, cat(ix, {"forget", "--retry-lock", RETRY_LOCK}, ix_flags, {mode}), job.opts.long_timeout, show = true); !ok {
		return fail(job, &r, "internxt prune failed", "the forget on Internxt failed")
	}
	return r
}

cat :: proc(parts: ..[]string) -> []string {
	return slice.concatenate(parts)
}

short :: proc(id: string) -> string {
	return id[:min(len(id), 8)]
}

// original_of is what restic copy records as the original of a copy of s:
// s's own original when s is a copy itself, else its id.
original_of :: proc(s: Snapshot) -> string {
	return s.original if s.original != "" else s.id
}

// restic runs restic with args and returns its standard output. A failure
// is printed with restic's own words. show prints its output as well.
restic :: proc(job: ^Job, host: string, args: []string, timeout: time.Duration, show := false) -> (out: string, ok: bool) {
	what := args[len(args) - 1]
	for a in args {
		if a == "cat" || a == "snapshots" || a == "copy" || a == "forget" || a == "unlock" {
			what = a
			break
		}
	}
	if stop_requested(job.opts.stop_fd) {
		fmt.fprintfln(job.err, "ravnix-restic-job: %s: restic %s not started: the run is stopping", host, what)
		return "", false
	}
	command := cat({job.restic}, args)
	res := run_child(command, nil, timeout, MAX_OUTPUT, stop = job.opts.stop_fd, grace = job.opts.stop_grace)
	if show {
		_, _ = os.write(job.out, res.stdout)
	}
	// How it was ended, when it was: asked with SIGINT, and maybe killed.
	ended := "asked to end with SIGINT"
	if res.killed {
		ended = fmt.aprintf("asked to end with SIGINT, and killed when it had not %v later", job.opts.stop_grace)
	}
	switch {
	case res.start_error != "":
		fmt.fprintfln(job.err, "ravnix-restic-job: %s: restic %s cannot start: %s", host, what, res.start_error)
	case res.stopped:
		fmt.fprintfln(job.err, "ravnix-restic-job: %s: restic %s was stopped by SIGTERM or SIGINT: %s", host, what, ended)
	case res.timed_out:
		fmt.fprintfln(job.err, "ravnix-restic-job: %s: restic %s did not finish within %v: %s", host, what, timeout, ended)
	case res.too_much:
		fmt.fprintfln(job.err, "ravnix-restic-job: %s: restic %s printed more than %d MiB: %s", host, what, MAX_OUTPUT >> 20, ended)
	case res.exit_code != 0:
		fmt.fprintfln(job.err, "ravnix-restic-job: %s: restic %s exited with %d:\n%s", host, what, res.exit_code, strings.trim_space(string(res.stderr)))
	case:
		if show && len(res.stderr) > 0 {
			_, _ = os.write(job.err, res.stderr)
		}
		return string(res.stdout), true
	}
	return "", false
}

list_internxt :: proc(job: ^Job, host: string, ix: []string) -> ([]Snapshot, bool) {
	text, ok := restic(job, host, cat(ix, {"snapshots", "--json", "--retry-lock", RETRY_LOCK, "--host", host}), job.opts.short_timeout)
	if !ok {
		return nil, false
	}
	snaps, why := parse_snapshots(text)
	if why != "" {
		fmt.fprintfln(job.err, "ravnix-restic-job: %s: restic's list of its Internxt snapshots %s", host, why)
		return nil, false
	}
	// --host already filters; a snapshot of another name never counts.
	out := make([dynamic]Snapshot)
	for s in snaps {
		if s.hostname == host {
			append(&out, s)
		}
	}
	return out[:], true
}

// parse_snapshots reads restic snapshots --json. why is "" when it can.
parse_snapshots :: proc(text: string) -> (snaps: []Snapshot, why: string) {
	value, err := json.parse_string(text)
	if err != nil {
		return nil, fmt.aprintf("is not JSON (%v)", err)
	}
	arr, is_arr := value.(json.Array)
	if !is_arr {
		return nil, "is not a JSON list"
	}
	snaps = make([]Snapshot, len(arr))
	for v, i in arr {
		obj, is_obj := v.(json.Object)
		if !is_obj {
			return nil, "holds an item that is not an object"
		}
		s := &snaps[i]
		s.id, _ = obj["id"].(json.String)
		s.original, _ = obj["original"].(json.String)
		s.hostname, _ = obj["hostname"].(json.String)
		s.time, _ = obj["time"].(json.String)
		if !is_id(s.id) || (s.original != "" && !is_id(s.original)) {
			return nil, "holds a snapshot without a full id"
		}
	}
	return snaps, ""
}

parse_polynomial :: proc(text: string) -> (poly: string, why: string) {
	value, err := json.parse_string(text)
	if err != nil {
		return "", fmt.aprintf("is not JSON (%v)", err)
	}
	obj, is_obj := value.(json.Object)
	if !is_obj {
		return "", "is not a JSON object"
	}
	poly, _ = obj["chunker_polynomial"].(json.String)
	if poly == "" {
		return "", "has no chunker_polynomial"
	}
	return poly, ""
}

// staleness is "" when the host's newest snapshot on the NAS is at most
// stale_hours old, else what the report says.
staleness :: proc(job: ^Job, snaps: []Snapshot, host: string) -> string {
	now := job.opts.now if job.opts.now != {} else time.now()
	newest: time.Time
	found := false
	for s in snaps {
		if s.hostname != host {
			continue
		}
		t, consumed := time.rfc3339_to_time_utc(s.time)
		if consumed == 0 {
			continue
		}
		if !found || time.diff(newest, t) > 0 {
			newest, found = t, true
		}
	}
	if !found {
		return "no snapshot"
	}
	age := time.diff(newest, now)
	if age > time.Duration(job.cfg.stale_hours) * time.Hour {
		return fmt.aprintf("stale %dh", int(age / time.Hour))
	}
	return ""
}

// retention_flags runs ravnix-retention for one target. why is "" when it
// gave flags that name the host.
retention_flags :: proc(job: ^Job, target, host: string) -> (flags: []string, why: string) {
	if stop_requested(job.opts.stop_fd) {
		return nil, "ravnix-retention not started: the run is stopping"
	}
	res := run_child({job.retention, "flags", "--target", target, "--host", host}, nil, job.opts.short_timeout, MAX_OUTPUT, stop = job.opts.stop_fd, grace = job.opts.stop_grace)
	switch {
	case res.start_error != "":
		return nil, fmt.aprintf("%s cannot start: %s", job.retention, res.start_error)
	case res.stopped:
		return nil, fmt.aprintf("%s was stopped by SIGTERM or SIGINT", job.retention)
	case res.timed_out || res.too_much:
		return nil, fmt.aprintf("%s did not finish", job.retention)
	case res.exit_code != 0:
		return nil, fmt.aprintf("ravnix-retention flags --target %s exited with %d: %s", target, res.exit_code, strings.trim_space(string(res.stderr)))
	}
	flags = strings.fields(string(res.stdout))
	// A forget without --host HOST on the shared repository would reach
	// every machine's snapshots, and a second selector another machine's;
	// so exactly one, --host HOST, in that form (-H is --host's short form).
	selectors, named := 0, false
	for f, i in flags {
		switch {
		case f == "--host":
			selectors += 1
			named = i + 1 < len(flags) && flags[i + 1] == host
		case strings.has_prefix(f, "--host="), strings.has_prefix(f, "-H"):
			selectors += 2
		}
	}
	if selectors == 1 && named {
		return flags, ""
	}
	return nil, fmt.aprintf("ravnix-retention flags --target %s must give exactly one host selector, --host %s, and gave: %q", target, host, strings.trim_space(string(res.stdout)))
}

// is_id says whether s is a full snapshot id: 64 lowercase hex digits.
is_id :: proc(s: string) -> bool {
	if len(s) != 64 {
		return false
	}
	for c in transmute([]u8)s {
		switch c {
		case '0' ..= '9', 'a' ..= 'f':
		case:
			return false
		}
	}
	return true
}

// read_ledger reads state_dir/copied/HOST: one full id per line. exists is
// false when there is no such file; why is "" when it reads.
read_ledger :: proc(path: string) -> (ids: map[string]struct{}, exists: bool, why: string) {
	ids = make(map[string]struct{})
	if !os.exists(path) {
		return ids, false, ""
	}
	data, rwhy := read_bounded(path, 64 << 20)
	if rwhy != "" {
		return ids, true, rwhy
	}
	for line, n in strings.split_lines(string(data)) {
		l := strings.trim_space(line)
		if l == "" {
			continue
		}
		if !is_id(l) {
			return ids, true, fmt.aprintf("the ledger %s has a line %d that is no snapshot id", path, n + 1)
		}
		ids[l] = {}
	}
	return ids, true, ""
}

// foreign_snapshot is the first of the host's Internxt snapshots that is
// neither in the ledger nor a copy of a snapshot on the NAS (keys: the
// originals of the NAS's snapshots); found is false when there is none.
foreign_snapshot :: proc(listed: []Snapshot, recorded, keys: map[string]struct{}) -> (s: Snapshot, found: bool) {
	for x in listed {
		if !(x.id in recorded || (x.original != "" && x.original in keys)) {
			return x, true
		}
	}
	return {}, false
}

// next_ledger is the ledger after a copy: the ids of the host's Internxt
// snapshots, sorted. The caller has checked that foreign_snapshot finds
// none among them, so this is the old ledger, plus the copies of the NAS's
// snapshots, minus what Internxt no longer lists.
next_ledger :: proc(listed: []Snapshot) -> []string {
	out := make([dynamic]string)
	for s in listed {
		append(&out, s.id)
	}
	slice.sort(out[:])
	// restic lists an id once; a repeat would be a fault of the listing.
	uniq := slice.unique(out[:])
	return uniq
}

// write_ledger writes the ledger to a new file and renames it over the old
// one, so a stop leaves the old ledger or the new one, never half of one.
write_ledger :: proc(state_dir, host: string, ids: []string) -> (why: string) {
	dir := strings.concatenate({state_dir, "/copied"})
	if !os.is_dir(dir) {
		if err := os.make_directory(dir, {.Read_User, .Write_User, .Execute_User}); err != nil && !os.is_dir(dir) {
			return fmt.aprintf("cannot make %s: %s", dir, os.error_string(err))
		}
	}
	final := strings.concatenate({dir, "/", host})
	tmp := strings.concatenate({dir, "/.", host, ".new"})
	b := strings.builder_make()
	for id in ids {
		strings.write_string(&b, id)
		strings.write_byte(&b, '\n')
	}
	f, err := os.open(tmp, {.Write, .Create, .Trunc}, {.Read_User, .Write_User})
	if err != nil {
		return fmt.aprintf("cannot write %s: %s", tmp, os.error_string(err))
	}
	_, werr := os.write(f, b.buf[:])
	serr := linux.fsync(linux.Fd(os.fd(f)))
	os.close(f)
	if werr != nil || serr != .NONE {
		_ = os.remove(tmp)
		return fmt.aprintf("cannot write %s", tmp)
	}
	if err = os.rename(tmp, final); err != nil {
		_ = os.remove(tmp)
		return fmt.aprintf("cannot rename %s to %s: %s", tmp, final, os.error_string(err))
	}
	// The rename itself reaches the disk with the directory.
	if d, derr := os.open(dir); derr == nil {
		_ = linux.fsync(linux.Fd(os.fd(d)))
		os.close(d)
	}
	return ""
}

// push_report sends the run's status to the Uptime Kuma push URL in
// secrets_dir/kuma-push-url, when there is one, and says so when there is
// none. It runs on a stop too: curl's own limit bounds it. The URL reaches curl on its
// standard input, never in an argument, since its path is the monitor's
// secret. A push that fails is a warning, not a failed run.
push_report :: proc(job: ^Job, status, msg: string) {
	path := strings.concatenate({job.cfg.secrets_dir, "/kuma-push-url"})
	if !os.exists(path) {
		fmt.fprintfln(job.out, "ravnix-restic-job: no report to Uptime Kuma: there is no %s", path)
		return
	}
	warn :: proc(job: ^Job, format: string, args: ..any) {
		fmt.fprint(job.err, "ravnix-restic-job: warning: no report to Uptime Kuma: ")
		fmt.fprintfln(job.err, format, ..args)
	}
	data, why := read_bounded(path, 4096)
	if why != "" {
		warn(job, "%s", why)
		return
	}
	base := strings.trim_space(string(data))
	switch {
	case base == "":
		warn(job, "%s is empty", path)
		return
	case strings.contains_rune(base, '?') || strings.contains_rune(base, '#'):
		warn(job, "the URL in %s holds a query; give it without (no ?status=...)", path)
		return
	}
	for c in transmute([]u8)base {
		if c < 0x21 || c == 0x7f || c == '"' || c == '\\' {
			warn(job, "the URL in %s holds a blank, a quote, a backslash or a control character", path)
			return
		}
	}
	curl, found := find_program(job.env.path, "curl")
	if !found {
		warn(job, "curl is not on the PATH")
		return
	}
	url := strings.concatenate({base, "?status=", status, "&msg=", url_encode(msg), "&ping="})
	input := strings.concatenate({`url = "`, url, "\"\n"})
	res := run_child({curl, "--silent", "--show-error", "--fail", "--max-time", "30", "--config", "-"}, transmute([]u8)input, 60 * time.Second, 1 << 20)
	switch {
	case res.start_error != "":
		warn(job, "curl cannot start: %s", res.start_error)
	case res.timed_out || res.too_much:
		warn(job, "curl did not finish")
	case res.exit_code != 0:
		warn(job, "curl exited with %d: %s", res.exit_code, strings.trim_space(string(res.stderr)))
	case:
		fmt.fprintfln(job.out, "ravnix-restic-job: reported %s to Uptime Kuma", status)
	}
}

// url_encode escapes every byte but the unreserved ones of RFC 3986.
url_encode :: proc(s: string) -> string {
	HEX := "0123456789ABCDEF"
	b := strings.builder_make()
	for c in transmute([]u8)s {
		switch c {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '-', '.', '_', '~':
			strings.write_byte(&b, c)
		case:
			strings.write_byte(&b, '%')
			strings.write_byte(&b, HEX[c >> 4])
			strings.write_byte(&b, HEX[c & 15])
		}
	}
	return strings.to_string(b)
}
