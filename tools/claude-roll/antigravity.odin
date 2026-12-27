// Antigravity's update: the pin file the private flake holds and the two
// release manifests root fetches itself, the update's three steps for
// --product antigravity (README.md, "The update").
//
// Root never runs anything the user wrote. It reads the candidate pin file
// as the user, checks it against the deployed pin file and against the
// manifests it fetched itself, checks that the candidate changed the pin
// file alone, puts only the pin file into a copy of the deployed flake,
// builds, switches and hands the user's side the result. The user's side
// holds the remote's token and the signing key (prepare fetches the private
// flake and writes the candidate; finish commits the pin file alone onto
// the base commit, signed, and pushes).
package claude_roll

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

ANTIGRAVITY_ROOT_STATE :: "/var/lib/ravnix-antigravity-update"
ANTIGRAVITY_PREPARE_UNIT :: "ravnix-antigravity-update-prepare.service"
ANTIGRAVITY_FINISH_UNIT :: "ravnix-antigravity-update-finish.service"
DEFAULT_PINS_FILE :: "antigravity-pins.json"
DEFAULT_CLI_MANIFEST :: "https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_amd64.json"
DEFAULT_APP_MANIFEST :: "https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/manifest/latest-x64-linux.yml"
COMMIT_SUBJECT_ANTIGRAVITY :: "chore: update Antigravity to "

// A manifest larger than this is no manifest anyone wrote.
MAX_MANIFEST :: 1 << 20

// parse_cli_manifest reads the CLI's release manifest: a JSON object with
// version, url and sha512 (hex).
parse_cli_manifest :: proc(data: []byte, allocator: runtime.Allocator = context.allocator) -> (m: Manifest, err: string) {
	if len(data) == 0 {
		return m, "the CLI manifest is empty"
	}
	if len(data) > MAX_MANIFEST {
		return m, "the CLI manifest is larger than 1 MiB"
	}
	if !nesting_within(data, MAX_JSON_NESTING) {
		return m, "the CLI manifest nests deeper than 16 levels"
	}
	v, e := json.parse(data, .JSON, false, allocator)
	if e != .None {
		return m, fmt.aprintf("the CLI manifest is not JSON (%v)", e, allocator = allocator)
	}
	obj, is_obj := v.(json.Object)
	if !is_obj {
		return m, "the CLI manifest is not a JSON object"
	}
	field :: proc(obj: json.Object, key: string) -> string {
		s, _ := obj[key].(json.String)
		return s
	}
	m.version = field(obj, "version")
	m.url = field(obj, "url")
	m.sha512 = field(obj, "sha512")
	if m.version == "" {
		return m, "the CLI manifest has no version"
	}
	if !valid_version(m.version) {
		return m, fmt.aprintf("the CLI manifest's version %q is not a version", m.version, allocator = allocator)
	}
	if m.url == "" {
		return m, "the CLI manifest has no url"
	}
	if m.sha512 == "" {
		return m, "the CLI manifest has no sha512"
	}
	return m, ""
}

// A files[] entry of the App's YAML manifest.
Yaml_Entry :: struct {
	url:    string,
	sha512: string,
}

// parse_app_manifest reads the App's electron-updater manifest (YAML): the
// root's version, and the entry of files[] whose url ends in `.AppImage`, with
// its url and sha512 (base64). Only the flat shape electron-updater writes
// is read; anything else is refused.
parse_app_manifest :: proc(data: []byte, allocator: runtime.Allocator = context.allocator) -> (m: Manifest, err: string) {
	if len(data) == 0 {
		return m, "the App manifest is empty"
	}
	if len(data) > MAX_MANIFEST {
		return m, "the App manifest is larger than 1 MiB"
	}
	text := string(data)
	version := ""
	entries := make([dynamic]Yaml_Entry, allocator)
	in_files := false
	current := -1
	rest := text
	for raw in strings.split_iterator(&rest, "\n") {
		line := strings.trim_right(raw, "\r")
		trimmed := strings.trim_space(line)
		if trimmed == "" || strings.has_prefix(trimmed, "#") {
			continue
		}
		indented := line[0] == ' ' || line[0] == '\t'
		if !indented && !strings.has_prefix(trimmed, "-") {
			in_files = false
			key, value, ok := yaml_kv(trimmed)
			if !ok {
				continue
			}
			switch key {
			case "version":
				version = unquote(value)
			case "files":
				in_files = true
				current = -1
			}
			continue
		}
		if !in_files {
			continue
		}
		if strings.has_prefix(trimmed, "-") {
			append(&entries, {})
			current = len(entries) - 1
			item := strings.trim_space(trimmed[1:])
			if item != "" {
				if key, value, ok := yaml_kv(item); ok {
					yaml_entry_set(&entries[current], key, unquote(value))
				}
			}
		} else if current >= 0 {
			if key, value, ok := yaml_kv(trimmed); ok {
				yaml_entry_set(&entries[current], key, unquote(value))
			}
		}
	}
	if version == "" {
		return m, "the App manifest has no version"
	}
	if !valid_version(version) {
		return m, fmt.aprintf("the App manifest's version %q is not a version", version, allocator = allocator)
	}
	found := -1
	count := 0
	for entry, i in entries {
		if strings.has_suffix(entry.url, ".AppImage") {
			found = i
			count += 1
		}
	}
	if count == 0 {
		return m, "the App manifest lists no AppImage"
	}
	if count > 1 {
		return m, "the App manifest lists more than one AppImage"
	}
	image := entries[found]
	if image.url == "" {
		return m, "the AppImage's entry has no url"
	}
	if image.sha512 == "" {
		return m, "the AppImage's entry has no sha512"
	}
	return {version = version, url = image.url, sha512 = image.sha512}, ""
}

@(private = "file")
yaml_kv :: proc(trimmed: string) -> (key, value: string, ok: bool) {
	colon := strings.index_byte(trimmed, ':')
	if colon <= 0 {
		return "", "", false
	}
	key = strings.trim_space(trimmed[:colon])
	if key == "" {
		return "", "", false
	}
	for c in transmute([]byte)key {
		if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '_' || c == '-') {
			return "", "", false
		}
	}
	return key, strings.trim_space(trimmed[colon + 1:]), true
}

@(private = "file")
yaml_entry_set :: proc(e: ^Yaml_Entry, key, value: string) {
	switch key {
	case "url":
		e.url = value
	case "sha512":
		e.sha512 = value
	}
}

@(private = "file")
unquote :: proc(s: string) -> string {
	if len(s) >= 2 {
		if (s[0] == '"' && s[len(s) - 1] == '"') || (s[0] == '\'' && s[len(s) - 1] == '\'') {
			return s[1:len(s) - 1]
		}
	}
	return s
}

// format_pins writes the pin file JSON the update's prepare leaves and
// finish commits.
format_pins :: proc(p: Pins, allocator: runtime.Allocator = context.allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, `{"cli":{"version":`)
	write_json_string(&b, p.cli.version)
	strings.write_string(&b, `,"url":`)
	write_json_string(&b, p.cli.url)
	strings.write_string(&b, `,"sha512":`)
	write_json_string(&b, p.cli.sha512)
	strings.write_string(&b, `},"app":{"version":`)
	write_json_string(&b, p.app.version)
	strings.write_string(&b, `,"url":`)
	write_json_string(&b, p.app.url)
	strings.write_string(&b, `,"sha512":`)
	write_json_string(&b, p.app.sha512)
	strings.write_string(&b, "}}\n")
	return strings.to_string(b)
}

pins_equal :: proc(a, b: Pins) -> bool {
	return a.cli == b.cli && a.app == b.app
}

// store_name is a store path's name: what follows the 32-character hash
// and its dash, so `/nix/store/<hash>-antigravity-cli-1.5.32` gives
// `antigravity-cli-1.5.32`.
@(private = "file")
store_name :: proc(path: string) -> string {
	name := path
	if i := strings.last_index_byte(name, '/'); i >= 0 {
		name = name[i + 1:]
	}
	if len(name) > 33 && name[32] == '-' {
		return name[33:]
	}
	return name
}

@(private = "file")
closure_has_store_name :: proc(closure, want: string) -> bool {
	rest := closure
	for raw in strings.split_iterator(&rest, "\n") {
		line := strings.trim_space(raw)
		if line != "" && store_name(line) == want {
			return true
		}
	}
	return false
}

@(private = "file")
closure_has_store_prefix :: proc(closure, prefix: string) -> bool {
	rest := closure
	for raw in strings.split_iterator(&rest, "\n") {
		line := strings.trim_space(raw)
		if line != "" && strings.has_prefix(store_name(line), prefix) {
			return true
		}
	}
	return false
}

valid_pin_path :: proc(s: string) -> bool {
	if s == "" || len(s) > 200 || s[0] == '/' || s[0] == '-' {
		return false
	}
	rest := s
	for part in strings.split_iterator(&rest, "/") {
		if part == "" || part == "." || part == ".." {
			return false
		}
		for i in 0 ..< len(part) {
			c := part[i]
			if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '.' || c == '_' || c == '-') {
				return false
			}
		}
	}
	return true
}

@(private = "file")
parent_dir :: proc(path: string) -> string {
	i := strings.last_index_byte(path, '/')
	if i <= 0 {
		return ""
	}
	return path[:i]
}

// fetch_manifest reads one manifest with curl, https only, at most 1 MiB.
@(private = "file")
fetch_manifest :: proc(u: ^Updater, url: string) -> (body: []byte, ok: bool) {
	res := urun(u, {argv = {"curl", "--fail", "--silent", "--show-error", "--location", "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "10", "--max-time", "30", "--max-filesize", "1048576", "--", url}, timeout = LATEST_TIMEOUT})
	if !succeeded_update(res) {
		ulog(u, "cannot read the manifest from %s, so nothing was done; the next run tries again: %s", url, describe(res))
		return res.stdout, false
	}
	return res.stdout, true
}

@(private = "file")
fetch_cli_manifest :: proc(u: ^Updater, url: string) -> (m: Manifest, ok: bool) {
	body, got := fetch_manifest(u, url)
	if !got {
		return m, false
	}
	err := ""
	m, err = parse_cli_manifest(body, context.allocator)
	if err != "" {
		ulog(u, "the CLI manifest at %s cannot be read (%s), so nothing was done; the next run tries again", url, err)
		return m, false
	}
	return m, true
}

@(private = "file")
fetch_app_manifest :: proc(u: ^Updater, url: string) -> (m: Manifest, ok: bool) {
	body, got := fetch_manifest(u, url)
	if !got {
		return m, false
	}
	err := ""
	m, err = parse_app_manifest(body, context.allocator)
	if err != "" {
		ulog(u, "the App manifest at %s cannot be read (%s), so nothing was done; the next run tries again", url, err)
		return m, false
	}
	return m, true
}

// parse_range reads the two commit ids of the candidate's change: from the
// base (or the pushed commit's parent) to its tree.
@(private = "file")
parse_range :: proc(text: string) -> (from_oid, to_oid: string, err: string) {
	lines := make([dynamic]string, context.allocator)
	rest := text
	for raw in strings.split_iterator(&rest, "\n") {
		line := strings.trim_space(raw)
		if line != "" {
			append(&lines, line)
		}
	}
	if len(lines) != 2 {
		return "", "", "it does not say what it changed"
	}
	if !valid_commit(lines[0]) || !valid_commit(lines[1]) {
		return "", "", "it does not say what it changed (not commit ids)"
	}
	return lines[0], lines[1], ""
}

// is_exact_pin_file says whether diff-tree's output names nothing but the
// pin file (zero or one line).
@(private = "file")
only_pin_file :: proc(changed: string, pins: string) -> (others: string, ok: bool) {
	b := strings.builder_make()
	rest := changed
	for raw in strings.split_iterator(&rest, "\n") {
		line := strings.trim_space(raw)
		if line == "" || line == pins {
			continue
		}
		if strings.builder_len(b) > 0 {
			strings.write_string(&b, ", ")
		}
		strings.write_string(&b, line)
	}
	if strings.builder_len(b) > 0 {
		return strings.to_string(b), false
	}
	return "", true
}

// candidate_tree writes the candidate pin file into base's tree as a new
// tree object, leaving every other file of base as it was.
@(private = "file")
candidate_tree :: proc(u: ^Updater, cfg: Prepare_Config, base: string, candidate: []byte) -> (tree: string, ok: bool) {
	git_dir := fmt.tprintf("--git-dir=%s", cfg.repo)
	index := fmt.tprintf("%s/candidate.index", cfg.state_dir)
	_ = os.remove(index)
	defer _ = os.remove(index)
	env := make([dynamic]string)
	append(&env, ..GIT_ENV[:])
	append(&env, fmt.tprintf("GIT_INDEX_FILE=%s", index))
	res := urun(u, {argv = {"git", git_dir, "read-tree", base}, env = env[:], timeout = GIT_TIMEOUT})
	if !succeeded_update(res) {
		ulog(u, "cannot read %s's tree: %s", base, describe(res))
		return "", false
	}
	res = urun(u, {argv = {"git", git_dir, "hash-object", "-w", "--stdin"}, env = GIT_ENV[:], input = candidate, timeout = GIT_TIMEOUT})
	blob := strings.trim_space(string(res.stdout))
	if !succeeded_update(res) || !valid_commit(blob) {
		ulog(u, "cannot write the candidate pin object: %s", describe(res))
		return "", false
	}
	res = urun(u, {argv = {"git", git_dir, "update-index", "--cacheinfo", fmt.tprintf("100644,%s,%s", blob, cfg.pins)}, env = env[:], timeout = GIT_TIMEOUT})
	if !succeeded_update(res) {
		ulog(u, "cannot put %s into the candidate tree: %s", cfg.pins, describe(res))
		return "", false
	}
	res = urun(u, {argv = {"git", git_dir, "write-tree"}, env = env[:], timeout = GIT_TIMEOUT})
	tree = strings.trim_space(string(res.stdout))
	if !succeeded_update(res) || !valid_commit(tree) {
		ulog(u, "cannot write the candidate tree: %s", describe(res))
		return "", false
	}
	return tree, true
}

// ---- Root: update ----

run_antigravity_update :: proc(u: ^Updater, cfg: Update_Config) -> (Update_Outcome, int) {
	if e := os.make_directory_all(cfg.state_dir); e != nil && e != os.General_Error.Exist {
		ulog(u, "cannot make the state directory %s", cfg.state_dir)
		return .Failed, EXIT_FAILED
	}
	lock_path := cfg.lock
	lock, held := take_update_lock(u, lock_path)
	defer if lock != nil {
		os.close(lock)
	}
	if !held {
		if lock == nil {
			ulog(u, "cannot open the lock %s", lock_path)
			return .Failed, EXIT_FAILED
		}
		ulog(u, "another update is running (it holds %s); nothing done", lock_path)
		return .Locked, EXIT_LOCKED
	}
	if !valid_pin_path(cfg.pins) {
		ulog(u, "the pin file path %q is no plain relative path", cfg.pins)
		return .Failed, EXIT_FAILED
	}
	deployed_pins_path := fmt.tprintf("%s/%s", cfg.flake, cfg.pins)
	running_bytes, rerr := os.read_entire_file(deployed_pins_path, context.allocator)
	if rerr != nil {
		ulog(u, "cannot read the deployed flake's pin file %s", deployed_pins_path)
		return .Failed, EXIT_FAILED
	}
	running, perr := parse_pins(running_bytes, context.allocator)
	if perr != "" {
		ulog(u, "the deployed flake's pin file %s: %s", deployed_pins_path, perr)
		return .Failed, EXIT_FAILED
	}

	cli_m, app_m: Manifest
	if cfg.mode == .Bump {
		ok: bool
		cli_m, ok = fetch_cli_manifest(u, cfg.cli_manifest)
		if !ok {
			return .Verify_Unreachable, EXIT_LOCKED
		}
		app_m, ok = fetch_app_manifest(u, cfg.app_manifest)
		if !ok {
			return .Verify_Unreachable, EXIT_LOCKED
		}
		if compare_versions(running.cli.version, cli_m.version) >= 0 && compare_versions(running.app.version, app_m.version) >= 0 {
			ulog(u, "this host runs Antigravity %s/%s, and the manifests name %s/%s: nothing to do", running.cli.version, running.app.version, cli_m.version, app_m.version)
			return .Current, EXIT_OK
		}
		ulog(u, "Antigravity %s/%s is out, and this host runs %s/%s", cli_m.version, app_m.version, running.cli.version, running.app.version)
	}

	// The user's side: fetch, and on the server write the candidate pin.
	res := urun(u, {argv = {"systemctl", fmt.tprintf("--machine=%s@.host", cfg.user), "--user", "start", "--", cfg.prepare_unit}, timeout = PREPARE_TIMEOUT})
	if !succeeded_update(res) {
		if cfg.mode == .Follow {
			show := urun(u, {argv = {"systemctl", fmt.tprintf("--machine=%s@.host", cfg.user), "--user", "show", "--property=ExecMainStatus", "--value", "--", cfg.prepare_unit}, timeout = UNIT_TIMEOUT})
			if !succeeded_update(show) || strings.trim_space(string(show.stdout)) == "75" {
				ulog(u, "the user's side cannot run now (%s): %s's vault is locked, or no manager of theirs runs. Nothing was done; the update tries again every hour until it can", tail(describe(res)), cfg.user)
				return .Waiting, EXIT_LOCKED
			}
		}
		ulog(u, "the user's side (%s of %s) failed, so nothing was built: %s; its journal says why (journalctl --user -u %s)", cfg.prepare_unit, cfg.user, describe(res), cfg.prepare_unit)
		return .Prepare_Failed, EXIT_LOCKED
	}
	res = urun(u, {argv = {"setpriv", fmt.tprintf("--reuid=%s", cfg.user), fmt.tprintf("--regid=%s", cfg.group), "--clear-groups", "--", "cat", "--", cfg.candidate}, timeout = UNIT_TIMEOUT})
	if !succeeded_update(res) {
		ulog(u, "cannot read the pin file the user's side left in %s: %s", cfg.candidate, describe(res))
		return .Prepare_Failed, EXIT_FAILED
	}
	candidate_bytes := res.stdout
	candidate_hash := sha256_hex(candidate_bytes)
	r := Result {
		status    = "refused",
		mode      = "bump" if cfg.mode == .Bump else "follow",
		host      = cfg.host,
		from      = running.cli.version,
		to        = running.cli.version,
		from_app  = running.app.version,
		to_app    = running.app.version,
		candidate = candidate_hash,
	}

	candidate, cerr := parse_pins(candidate_bytes, context.allocator)
	if cerr != "" {
		r.message = fmt.tprintf("The update on %s refused the pin candidate, which it cannot read: %s. %s stays on Antigravity %s/%s.", cfg.host, cerr, cfg.host, running.cli.version, running.app.version)
		return finish_with(u, cfg, r, .Refused)
	}
	// The branch tip can be a merge commit or a commit after the pin
	// commit: when its pin file equals the deployed pins there is nothing
	// to follow, whatever the bytes' spelling.
	if pins_equal(candidate, running) {
		if cfg.mode == .Follow {
			ulog(u, "the private flake's pin file has not moved; nothing to follow")
			return .Not_Moved, EXIT_OK
		}
		ulog(u, "the pin file has no newer pins yet; the next run tries again")
		return .Not_Moved, EXIT_OK
	}
	// Only the six pin fields in the form prepare writes may reach the
	// build: a key beside them, or any other spelling, is refused here.
	if string(candidate_bytes) != format_pins(candidate, context.allocator) {
		r.message = fmt.tprintf("The update on %s refused the pin candidate: it is not in the canonical pin form prepare writes, so a field beside the pins could reach the build. %s stays on Antigravity %s/%s.", cfg.host, cfg.host, running.cli.version, running.app.version)
		return finish_with(u, cfg, r, .Refused)
	}
	if cfg.mode == .Follow {
		followed_path := fmt.tprintf("%s/%s", cfg.state_dir, FOLLOWED_NAME)
		if last, ferr := os.read_entire_file(followed_path, context.allocator); ferr == nil && strings.trim_space(string(last)) == candidate_hash {
			ulog(u, "the server's push of these Antigravity pins is followed already; nothing new")
			return .Not_Moved, EXIT_OK
		}
		u.pushed = candidate_hash
	}

	// What the candidate changed: only the pin file may differ.
	user_dir := parent_dir(cfg.candidate)
	range_path := fmt.tprintf("%s/candidate.range", user_dir)
	res = urun(u, {argv = {"setpriv", fmt.tprintf("--reuid=%s", cfg.user), fmt.tprintf("--regid=%s", cfg.group), "--clear-groups", "--", "cat", "--", range_path}, timeout = UNIT_TIMEOUT})
	if !succeeded_update(res) {
		r.message = fmt.tprintf("The update on %s refused the pin candidate: it does not say what it changed (%s). Only the pin file %s is taken; %s stays on Antigravity %s/%s.", cfg.host, describe(res), cfg.pins, cfg.host, running.cli.version, running.app.version)
		return finish_with(u, cfg, r, .Refused)
	}
	from_oid, to_oid, range_err := parse_range(strings.trim_space(string(res.stdout)))
	if range_err != "" {
		r.message = fmt.tprintf("The update on %s refused the pin candidate: %s. Only the pin file %s is taken; %s stays on Antigravity %s/%s.", cfg.host, range_err, cfg.pins, cfg.host, running.cli.version, running.app.version)
		return finish_with(u, cfg, r, .Refused)
	}
	user_repo := fmt.tprintf("%s/flake.git", user_dir)
	res = urun(u, {argv = {"setpriv", fmt.tprintf("--reuid=%s", cfg.user), fmt.tprintf("--regid=%s", cfg.group), "--clear-groups", "--", "git", fmt.tprintf("--git-dir=%s", user_repo), "--no-replace-objects", "diff-tree", "-r", "--name-only", "--no-commit-id", from_oid, to_oid}, env = GIT_ENV[:], timeout = GIT_TIMEOUT})
	if !succeeded_update(res) {
		r.message = fmt.tprintf("The update on %s refused the pin candidate: what it changed cannot be read (%s). Only the pin file %s is taken; %s stays on Antigravity %s/%s.", cfg.host, describe(res), cfg.pins, cfg.host, running.cli.version, running.app.version)
		return finish_with(u, cfg, r, .Refused)
	}
	if others, only_pin := only_pin_file(string(res.stdout), cfg.pins); !only_pin {
		r.message = fmt.tprintf("The update on %s refused the pin candidate: it changed %s beside %s. Only the pin file %s is taken; %s stays on Antigravity %s/%s.", cfg.host, others, cfg.pins, cfg.pins, cfg.host, running.cli.version, running.app.version)
		return finish_with(u, cfg, r, .Refused)
	}

	// The manifests root fetched itself vouch for every changed component.
	if cfg.mode == .Follow {
		ok: bool
		if candidate.cli != running.cli {
			cli_m, ok = fetch_cli_manifest(u, cfg.cli_manifest)
			if !ok {
				return .Verify_Unreachable, EXIT_LOCKED
			}
		}
		if candidate.app != running.app {
			app_m, ok = fetch_app_manifest(u, cfg.app_manifest)
			if !ok {
				return .Verify_Unreachable, EXIT_LOCKED
			}
		}
	}
	valid, reason := validate_pins(running, candidate, cli_m, app_m)
	if !valid {
		if cfg.mode == .Follow && pins_older_than_manifests(running, candidate, cli_m, app_m) {
			ulog(u, "the Antigravity pins the server pushed, %s/%s, are older than Google's manifests now; nothing was done, and the next run takes the pin the server pushes then", candidate.cli.version, candidate.app.version)
			return .Waiting, EXIT_LOCKED
		}
		r.message = fmt.tprintf("The update on %s refused the pin candidate: %s. %s stays on Antigravity %s/%s.", cfg.host, reason, cfg.host, running.cli.version, running.app.version)
		return finish_with(u, cfg, r, .Refused)
	}

	// Build the deployed flake with only the pin file replaced.
	work := fmt.tprintf("%s/work", cfg.state_dir)
	if !copy_flake(u, cfg.flake, work) {
		return .Failed, EXIT_FAILED
	}
	work_pins := fmt.tprintf("%s/%s", work, cfg.pins)
	if dir := parent_dir(work_pins); dir != "" {
		_ = os.make_directory_all(dir)
	}
	if e := os.write_entire_file(work_pins, candidate_bytes); e != nil {
		ulog(u, "cannot write %s", work_pins)
		return .Failed, EXIT_FAILED
	}
	over := make([dynamic]string)
	deployed_lock, _ := filepath.join({cfg.flake, "flake.lock"})
	if lock_bytes, lerr := os.read_entire_file(deployed_lock, context.allocator); lerr == nil {
		if deployed, lperr := parse_lock(lock_bytes, context.allocator); lperr == "" {
			if root_inputs, iok := node_inputs(deployed, deployed.root); iok {
				for o in cfg.overrides {
					if _, has := root_inputs[o.name]; has {
						append(&over, "--override-input", o.name, o.path)
					}
				}
			}
		}
	}
	nix := [?]string{"nix", "--extra-experimental-features", "nix-command flakes"}
	argv := make([dynamic]string)
	append(&argv, ..nix[:])
	append(&argv, "build", "--no-link", "--print-out-paths", "--no-write-lock-file")
	append(&argv, ..over[:])
	append(&argv, fmt.tprintf("path:%s#nixosConfigurations.%s.config.system.build.toplevel", work, cfg.host))
	res = urun(u, {argv = argv[:], timeout = BUILD_TIMEOUT})
	toplevel := strings.trim_space(string(res.stdout))
	if !succeeded_update(res) || !strings.has_prefix(toplevel, "/") || strings.contains_any(toplevel, "\n ") {
		r.status = "build-failed"
		r.message = fmt.tprintf("Antigravity %s/%s did not build on %s, which stays on %s/%s; nothing was switched or pushed. %s", candidate.cli.version, candidate.app.version, cfg.host, running.cli.version, running.app.version, nix_error(res))
		return finish_with(u, cfg, r, .Build_Failed)
	}
	// The toplevel must carry the candidate packages, and the App when the
	// host installs it, before the profile moves.
	clear(&argv)
	append(&argv, ..nix[:])
	append(&argv, "path-info", "--recursive", toplevel)
	res = urun(u, {argv = argv[:], timeout = EVAL_TIMEOUT})
	if !succeeded_update(res) {
		r.status = "verify-failed"
		r.message = fmt.tprintf("The closure of the toplevel %s built for Antigravity %s/%s on %s could not be read (%s), so %s stays on Antigravity %s/%s; nothing was switched or pushed.", toplevel, candidate.cli.version, candidate.app.version, cfg.host, tail(describe(res)), cfg.host, running.cli.version, running.app.version)
		return finish_with(u, cfg, r, .Verify_Failed)
	}
	closure := string(res.stdout)
	missing := ""
	want_cli := fmt.tprintf("antigravity-cli-%s", candidate.cli.version)
	if !closure_has_store_name(closure, want_cli) {
		missing = want_cli
	} else if closure_has_store_prefix(closure, "antigravity-app-") {
		want_app := fmt.tprintf("antigravity-app-%s", candidate.app.version)
		if !closure_has_store_name(closure, want_app) {
			missing = want_app
		}
	}
	if missing != "" {
		r.status = "verify-failed"
		r.message = fmt.tprintf("The toplevel %s that built on %s for Antigravity %s/%s does not carry %s, so %s stays on Antigravity %s/%s; nothing was switched or pushed.", toplevel, cfg.host, candidate.cli.version, candidate.app.version, missing, cfg.host, running.cli.version, running.app.version)
		return finish_with(u, cfg, r, .Verify_Failed)
	}
	res = urun(u, {argv = {"nix-env", "--profile", cfg.profile, "--set", toplevel}, timeout = SWITCH_TIMEOUT})
	if !succeeded_update(res) {
		r.status = "switch-failed"
		r.message = fmt.tprintf("Antigravity %s/%s built on %s, but the system profile could not be set (%s), so %s stays on %s/%s.", candidate.cli.version, candidate.app.version, cfg.host, tail(describe(res)), cfg.host, running.cli.version, running.app.version)
		return finish_with(u, cfg, r, .Switch_Failed)
	}
	switch_to := fmt.tprintf("%s/bin/switch-to-configuration", toplevel)
	res = urun(u, {argv = {switch_to, "switch"}, timeout = SWITCH_TIMEOUT})
	if !succeeded_update(res) {
		r.status = "switch-failed"
		r.message = fmt.tprintf("The switch of %s to Antigravity %s/%s failed: %s. The new generation is the default one now; look at it before the next boot.", cfg.host, candidate.cli.version, candidate.app.version, tail(describe(res)))
		return finish_with(u, cfg, r, .Switch_Failed)
	}
	r.status = "switched"
	r.to = candidate.cli.version
	r.to_app = candidate.app.version
	ulog(u, "switched to Antigravity %s/%s (%s)", candidate.cli.version, candidate.app.version, toplevel)
	if cfg.mode == .Follow {
		r.message = fmt.tprintf("%s runs Antigravity %s/%s now (was %s/%s); Google's manifests vouch for both pins.", cfg.host, candidate.cli.version, candidate.app.version, running.cli.version, running.app.version)
	}
	return finish_with(u, cfg, r, .Switched)
}

// ---- The user's side: prepare ----

run_antigravity_prepare :: proc(u: ^Updater, cfg: Prepare_Config) -> int {
	lock, status := user_lock(u, cfg.state_dir)
	if lock == nil {
		return status
	}
	defer os.close(lock)
	if !valid_pin_path(cfg.pins) {
		ulog(u, "the pin file path %q is no plain relative path", cfg.pins)
		return EXIT_FAILED
	}
	if cfg.mode == .Follow {
		res := urun(u, {argv = {"rbw", "unlocked"}, timeout = UNIT_TIMEOUT})
		if res.start_error != "" {
			tell_update(u, fmt.tprintf("The update on %s cannot ask rbw whether the vault is unlocked (%s); Antigravity stays on its version.", cfg.host, res.start_error))
			return EXIT_FAILED
		}
		if !succeeded_update(res) {
			ulog(u, "the vault is locked, so the private flake is not fetched now; the update tries again every hour until it is unlocked")
			return EXIT_LOCKED
		}
	}
	base, ok := fetch_flake(u, cfg.repo, cfg.remote, cfg.branch, cfg.host, "Antigravity")
	if !ok {
		return EXIT_FAILED
	}
	git_dir := fmt.tprintf("--git-dir=%s", cfg.repo)
	res := urun(u, {argv = {"git", git_dir, "show", fmt.tprintf("%s:%s", base, cfg.pins)}, env = GIT_ENV[:], timeout = GIT_TIMEOUT})
	if !succeeded_update(res) {
		tell_update(u, fmt.tprintf("The update on %s found no Antigravity pin file at %s on %s of %s (%s); Antigravity stays on its version.", cfg.host, cfg.pins, cfg.branch, cfg.remote, tail(describe(res))))
		return EXIT_FAILED
	}
	base_bytes := res.stdout
	old, perr := parse_pins(base_bytes, context.allocator)
	if perr != "" {
		tell_update(u, fmt.tprintf("The update on %s cannot read the Antigravity pin file %s on %s of %s: %s. Antigravity stays on its version.", cfg.host, cfg.pins, cfg.branch, cfg.remote, perr))
		return EXIT_FAILED
	}
	candidate := base_bytes
	if cfg.mode == .Bump {
		cli_m, cok := fetch_cli_manifest(u, cfg.cli_manifest)
		if !cok {
			tell_update(u, fmt.tprintf("The update on %s could not read Google's CLI manifest at %s; Antigravity stays on its version, and the next run tries again.", cfg.host, cfg.cli_manifest))
			return EXIT_FAILED
		}
		app_m, aok := fetch_app_manifest(u, cfg.app_manifest)
		if !aok {
			tell_update(u, fmt.tprintf("The update on %s could not read Google's App manifest at %s; Antigravity stays on its version, and the next run tries again.", cfg.host, cfg.app_manifest))
			return EXIT_FAILED
		}
		new_p := old
		if compare_versions(cli_m.version, old.cli.version) > 0 {
			new_p.cli = {cli_m.version, cli_m.url, cli_m.sha512}
		}
		if compare_versions(app_m.version, old.app.version) > 0 {
			new_p.app = {app_m.version, app_m.url, app_m.sha512}
		}
		candidate = transmute([]byte)format_pins(new_p, context.allocator)
	}
	range := ""
	if cfg.mode == .Bump {
		tree, tok := candidate_tree(u, cfg, base, candidate)
		if !tok {
			return EXIT_FAILED
		}
		range = fmt.tprintf("%s\n%s\n", base, tree)
	} else {
		// The branch tip may be a merge commit or carry commits after the
		// pin commit; what matters is the commit that last touched the pin
		// file, whose change must be the pin file alone.
		res = urun(u, {argv = {"git", git_dir, "log", "-1", "--format=%H", base, "--", cfg.pins}, env = GIT_ENV[:], timeout = GIT_TIMEOUT})
		pin_commit := strings.trim_space(string(res.stdout))
		if !succeeded_update(res) || !valid_commit(pin_commit) {
			tell_update(u, fmt.tprintf("The update on %s cannot find the commit that last touched %s on %s of %s (%s); Antigravity stays on its version.", cfg.host, cfg.pins, cfg.branch, cfg.remote, tail(describe(res))))
			return EXIT_FAILED
		}
		res = urun(u, {argv = {"git", git_dir, "rev-list", "--parents", "-n", "1", pin_commit}, env = GIT_ENV[:], timeout = GIT_TIMEOUT})
		fields := strings.fields(strings.trim_space(string(res.stdout)), context.allocator)
		if !succeeded_update(res) || len(fields) == 0 || fields[0] != pin_commit || (len(fields) > 1 && !valid_commit(fields[1])) {
			tell_update(u, fmt.tprintf("The update on %s cannot read the commit %s of %s (%s); Antigravity stays on its version.", cfg.host, pin_commit, cfg.remote, tail(describe(res))))
			return EXIT_FAILED
		}
		// A root commit that touched the pin file has no parent; comparing
		// it with itself shows no change.
		parent := pin_commit if len(fields) == 1 else fields[1]
		res = urun(u, {argv = {"git", git_dir, "rev-parse", "--verify", "--quiet", strings.concatenate({pin_commit, "^{tree}"}, context.allocator)}, env = GIT_ENV[:], timeout = GIT_TIMEOUT})
		tree := strings.trim_space(string(res.stdout))
		if !succeeded_update(res) || !valid_commit(tree) {
			tell_update(u, fmt.tprintf("The update on %s cannot read the tree of commit %s of %s (%s); Antigravity stays on its version.", cfg.host, pin_commit, cfg.remote, tail(describe(res))))
			return EXIT_FAILED
		}
		range = fmt.tprintf("%s\n%s\n", parent, tree)
	}
	candidate_path := fmt.tprintf("%s/candidate.pins", cfg.state_dir)
	range_path := fmt.tprintf("%s/candidate.range", cfg.state_dir)
	base_path := fmt.tprintf("%s/base", cfg.state_dir)
	if !write_atomic(candidate_path, candidate) || !write_atomic(range_path, transmute([]byte)range) || !write_atomic(base_path, transmute([]byte)fmt.tprintf("%s\n", base)) {
		ulog(u, "cannot write the candidate pin to %s", cfg.state_dir)
		return EXIT_FAILED
	}
	ulog(u, "the candidate pin is in %s, on %s", candidate_path, base)
	return EXIT_OK
}

// ---- The user's side: finish ----

run_antigravity_finish :: proc(u: ^Updater, cfg: Finish_Config) -> int {
	lock, status := user_lock(u, cfg.state_dir)
	if lock == nil {
		return status
	}
	defer os.close(lock)

	data, rerr := os.read_entire_file(cfg.result, context.allocator)
	if rerr != nil {
		ulog(u, "cannot read root's result %s", cfg.result)
		return EXIT_FAILED
	}
	r, perr := parse_result(data)
	if perr != "" {
		ulog(u, "root's result %s: %s", cfg.result, perr)
		return EXIT_FAILED
	}
	finished_path := fmt.tprintf("%s/%s", cfg.state_dir, FINISHED_NAME)
	if last, err := os.read_entire_file(finished_path, context.allocator); err == nil && strings.trim_space(string(last)) == r.id {
		ulog(u, "the result %s is handled already", r.id)
		return EXIT_OK
	}
	defer write_atomic(finished_path, transmute([]byte)fmt.tprintf("%s\n", r.id))

	if r.status != "switched" {
		tell_update(u, r.message)
		return EXIT_OK
	}
	if cfg.mode == .Follow {
		if r.message != "" {
			tell_update(u, r.message)
		} else {
			tell_update(u, fmt.tprintf("%s runs Antigravity %s/%s now (was %s/%s).", r.host, r.to, r.to_app, r.from, r.from_app))
		}
		return EXIT_OK
	}
	status = EXIT_OK
	if !publish_antigravity(u, cfg, r) {
		status = EXIT_FAILED
	}
	return status
}

publish_antigravity :: proc(u: ^Updater, cfg: Finish_Config, r: Result) -> bool {
	candidate_path := fmt.tprintf("%s/candidate.pins", cfg.state_dir)
	base_path := fmt.tprintf("%s/%s", cfg.state_dir, BASE_NAME)
	candidate, cerr := os.read_entire_file(candidate_path, context.allocator)
	base_bytes, berr := os.read_entire_file(base_path, context.allocator)
	base := strings.trim_space(string(base_bytes))
	if cerr != nil || berr != nil || !valid_commit(base) || sha256_hex(candidate) != r.candidate {
		tell_update(u, fmt.tprintf("%s runs Antigravity %s/%s now (was %s/%s), but the pin file it was built from is not the one this side prepared, so nothing was committed or pushed.", r.host, r.to, r.to_app, r.from, r.from_app))
		return false
	}
	pins, pin_err := parse_pins(candidate, context.allocator)
	if pin_err != "" {
		tell_update(u, fmt.tprintf("%s runs Antigravity %s/%s now (was %s/%s), but the pin file it was built from cannot be read (%s), so nothing was committed or pushed.", r.host, r.to, r.to_app, r.from, r.from_app, pin_err))
		return false
	}
	git_dir := fmt.tprintf("--git-dir=%s", cfg.repo)
	index := fmt.tprintf("%s/commit.index", cfg.state_dir)
	_ = os.remove(index)
	defer _ = os.remove(index)
	env := make([dynamic]string)
	append(&env, ..GIT_ENV[:])
	append(&env, fmt.tprintf("GIT_INDEX_FILE=%s", index))

	why := ""
	blob, tree, commit: string
	res := urun(u, {argv = {"git", git_dir, "hash-object", "-w", "--stdin"}, env = GIT_ENV[:], input = candidate, timeout = GIT_TIMEOUT})
	blob = strings.trim_space(string(res.stdout))
	switch {
	case !succeeded_update(res) || !valid_commit(blob):
		why = describe(res)
	case:
		res = urun(u, {argv = {"git", git_dir, "read-tree", base}, env = env[:], timeout = GIT_TIMEOUT})
		if succeeded_update(res) {
			res = urun(u, {argv = {"git", git_dir, "update-index", "--cacheinfo", fmt.tprintf("100644,%s,%s", blob, cfg.pins)}, env = env[:], timeout = GIT_TIMEOUT})
		}
		if succeeded_update(res) {
			res = urun(u, {argv = {"git", git_dir, "write-tree"}, env = env[:], timeout = GIT_TIMEOUT})
			tree = strings.trim_space(string(res.stdout))
		}
		if !succeeded_update(res) || !valid_commit(tree) {
			why = describe(res)
			break
		}
		message := fmt.tprintf("%s%s/%s\n\nThe update timer on %s moved only %s,\nbuilt and switched to it, and root checked both pins against Google's\nmanifests. It ran %s/%s before.\n", COMMIT_SUBJECT_ANTIGRAVITY, pins.cli.version, pins.app.version, r.host, cfg.pins, r.from, r.from_app)
		res = urun(u, {argv = {"git", git_dir, "commit-tree", "-S", tree, "-p", base, "-F", "-"}, env = env[:], input = transmute([]byte)message, timeout = GIT_TIMEOUT})
		commit = strings.trim_space(string(res.stdout))
		if !succeeded_update(res) || !valid_commit(commit) {
			why = describe(res)
		}
	}
	if why != "" {
		tell_update(u, fmt.tprintf("%s runs Antigravity %s/%s now (was %s/%s), but the pin file could not be committed (%s), so nothing was pushed; the other host follows when a later update pushes.", r.host, r.to, r.to_app, r.from, r.from_app, tail(why)))
		return false
	}
	res = urun(u, {argv = {"git", git_dir, "push", "--quiet", "--", cfg.remote, fmt.tprintf("%s:refs/heads/%s", commit, cfg.branch)}, env = GIT_ENV[:], timeout = GIT_TIMEOUT})
	if !succeeded_update(res) {
		tell_update(u, fmt.tprintf("%s runs Antigravity %s/%s now (was %s/%s), but the push of the pin to %s was refused (%s); the other host follows when a later update pushes.", r.host, r.to, r.to_app, r.from, r.from_app, cfg.remote, tail(describe(res))))
		return false
	}
	tell_update(u, fmt.tprintf("%s runs Antigravity %s/%s now (was %s/%s): built, checked against Google's manifests, switched, and the pin is pushed (%s).", r.host, r.to, r.to_app, r.from, r.from_app, commit[:12]))
	return true
}
