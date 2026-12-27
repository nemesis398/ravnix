// Antigravity's update: the two manifests, the pin file's format, root's
// bump and follow, the user's prepare and finish, and the command lines
// (README.md, "The update", and pin.odin for the pure checks).
package claude_roll_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import roll ".."

AG_PREFIX :: "https://storage.googleapis.com/antigravity-public/"
AG_CLI_URL_OLD :: AG_PREFIX + "antigravity-cli/1.5.31/linux_amd64.tar.gz"
AG_CLI_URL :: AG_PREFIX + "antigravity-cli/1.5.32/linux_amd64.tar.gz"
AG_APP_URL_OLD :: AG_PREFIX + "antigravity-hub/2.38.0-1/linux-x64/Antigravity.AppImage"
AG_APP_URL :: AG_PREFIX + "antigravity-hub/2.39.0-1/linux-x64/Antigravity.AppImage"
AG_DEB_URL :: AG_PREFIX + "antigravity-hub/2.39.0-1/linux-x64/Antigravity.deb"
AG_CLI_MANIFEST_URL :: "https://forge/antigravity/cli.json"
AG_APP_MANIFEST_URL :: "https://forge/antigravity/app.yml"
AG_PINS :: "antigravity-pins.json"
AG_PARENT :: "5555555555555555555555555555555555555555"
AG_PIN_COMMIT :: "6666666666666666666666666666666666666666"
AG_PIN_PARENT :: "7777777777777777777777777777777777777777"
AG_CLI_STORE_PREFIX :: "/nix/store/0000000000000000000000000000000d-antigravity-cli-"
AG_APP_STORE_PREFIX :: "/nix/store/0000000000000000000000000000000e-antigravity-app-"

ag_pins_json :: proc(
	f: ^Fixture,
	cli_version := "1.5.32",
	cli_url := AG_CLI_URL,
	cli_sha512 := "cli-sha512-1.5.32",
	app_version := "2.39.0",
	app_url := AG_APP_URL,
	app_sha512 := "app-sha512-2.39.0",
) -> string {
	return fmt.aprintf(
		`{{"cli":{{"version":"%s","url":"%s","sha512":"%s"}},"app":{{"version":"%s","url":"%s","sha512":"%s"}}}}` + "\n",
		cli_version, cli_url, cli_sha512, app_version, app_url, app_sha512, allocator = f.a)
}

// ag_closure is what `nix path-info --recursive` prints for a built toplevel:
// the toplevel and the store paths named like the Antigravity packages.
ag_closure :: proc(
	f: ^Fixture,
	cli_version := "1.5.32",
	app_version := "2.39.0",
	with_app := true,
) -> string {
	b := strings.builder_make(f.a)
	strings.write_string(&b, TOPLEVEL)
	strings.write_byte(&b, '\n')
	strings.write_string(&b, AG_CLI_STORE_PREFIX)
	strings.write_string(&b, cli_version)
	strings.write_byte(&b, '\n')
	if with_app {
		strings.write_string(&b, AG_APP_STORE_PREFIX)
		strings.write_string(&b, app_version)
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

ag_running_json :: proc(f: ^Fixture) -> string {
	return ag_pins_json(
		f,
		cli_version = "1.5.31",
		cli_url = AG_CLI_URL_OLD,
		cli_sha512 = "cli-sha512-1.5.31",
		app_version = "2.38.0",
		app_url = AG_APP_URL_OLD,
		app_sha512 = "app-sha512-2.38.0",
	)
}

ag_cli_manifest :: proc(
	f: ^Fixture,
	version := "1.5.32",
	url := AG_CLI_URL,
	sha512 := "cli-sha512-1.5.32",
) -> string {
	return fmt.aprintf(`{{"version":"%s","url":"%s","sha512":"%s"}}`, version, url, sha512, allocator = f.a)
}

ag_app_manifest :: proc(
	f: ^Fixture,
	version := "2.39.0",
	image_url := AG_APP_URL,
	image_sha512 := "app-sha512-2.39.0",
) -> string {
	return fmt.aprintf(
		"version: %s\n" +
		"files:\n" +
		"  - url: %s\n" +
		"    sha512: deb-sha512-%s\n" +
		"    size: 197684508\n" +
		"  - url: %s\n" +
		"    sha512: %s\n" +
		"    size: 237976693\n" +
		"path: Antigravity.AppImage\n" +
		"sha512: %s\n" +
		"releaseDate: '2026-12-16T00:00:00.000Z'\n",
		version, AG_DEB_URL, version, image_url, image_sha512, image_sha512, allocator = f.a)
}

ag_deployed :: proc(f: ^Fixture, pins: string) -> string {
	dir := pj(f.a, f.dir, "deployed")
	_ = os.make_directory_all(dir)
	write_file(f, pj(f.a, dir, AG_PINS), pins)
	return dir
}

// ag_fake is the world of a valid Antigravity bump: manifests that name the
// newer pins, a candidate pin file with both components bumped, and a
// candidate change that touches the pin file alone.
ag_fake :: proc(f: ^Fixture) -> ^Fake_Update {
	fu := fake_update(f)
	fu.ag = true
	fu.cli_manifest_body = ag_cli_manifest(f)
	fu.app_manifest_body = ag_app_manifest(f)
	fu.candidate = ag_pins_json(f)
	fu.candidate_range = BASE + "\n" + TREE + "\n"
	fu.changed_files = AG_PINS + "\n"
	fu.closure = ag_closure(f)
	return fu
}

ag_root_config :: proc(f: ^Fixture, fu: ^Fake_Update, mode: roll.Update_Mode, log: ^strings.Builder) -> roll.Update_Config {
	c := roll.default_update_config()
	c.product = .Antigravity
	c.mode = mode
	c.flake = ag_deployed(f, ag_running_json(f))
	c.host = "muninn"
	c.user = "alice"
	c.group = "users"
	c.state_dir = pj(f.a, f.dir, "root")
	c.lock = pj(f.a, f.dir, "update.lock")
	c.candidate = "/home/alice/.local/state/ravnix/antigravity-update/candidate.pins"
	c.pins = AG_PINS
	c.cli_manifest = AG_CLI_MANIFEST_URL
	c.app_manifest = AG_APP_MANIFEST_URL
	c.prepare_unit = roll.ANTIGRAVITY_PREPARE_UNIT
	c.finish_unit = roll.ANTIGRAVITY_FINISH_UNIT
	c.hooks = hooks_of(fu)
	c.log = log
	return c
}

ag_prepare_config :: proc(f: ^Fixture, fu: ^Fake_Update, mode: roll.Update_Mode, log: ^strings.Builder) -> roll.Prepare_Config {
	state := pj(f.a, f.dir, "user")
	return {
		product      = .Antigravity,
		mode         = mode,
		remote       = REMOTE,
		branch       = "main",
		state_dir    = state,
		repo         = pj(f.a, state, "flake.git"),
		host         = "muninn",
		notify       = "ravnix-notify",
		pins         = AG_PINS,
		cli_manifest = AG_CLI_MANIFEST_URL,
		app_manifest = AG_APP_MANIFEST_URL,
		hooks        = hooks_of(fu),
		log          = log,
	}
}

ag_finish_config :: proc(f: ^Fixture, fu: ^Fake_Update, mode: roll.Update_Mode, log: ^strings.Builder) -> roll.Finish_Config {
	state := pj(f.a, f.dir, "user")
	return {
		product   = .Antigravity,
		mode      = mode,
		remote    = REMOTE,
		branch    = "main",
		state_dir = state,
		repo      = pj(f.a, state, "flake.git"),
		result    = pj(f.a, f.dir, "root", "result.json"),
		notify    = "ravnix-notify",
		pins      = AG_PINS,
		hooks     = hooks_of(fu),
		log       = log,
	}
}

ag_result :: proc(f: ^Fixture, status: string, candidate_hash: string) -> string {
	message := ""
	if status != "switched" {
		message = "The update on muninn refused the pin candidate: it changed flake.nix."
	}
	b := strings.builder_make(f.a)
	strings.write_string(&b, `{"id":"21","status":`)
	roll.write_json_string(&b, status)
	strings.write_string(&b, `,"mode":"bump","host":"muninn","from":"1.5.31","to":"1.5.32","from_app":"2.38.0","to_app":"2.39.0","candidate":`)
	roll.write_json_string(&b, candidate_hash)
	strings.write_string(&b, `,"message":`)
	roll.write_json_string(&b, message)
	strings.write_string(&b, "}\n")
	return strings.to_string(b)
}

// ag_prepared writes what the user's prepare leaves after a valid bump, and
// root's result for it.
ag_prepared :: proc(f: ^Fixture, status: string, candidate_hash := "") -> string {
	candidate := ag_pins_json(f)
	state := pj(f.a, f.dir, "user")
	_ = os.make_directory_all(state)
	_ = os.make_directory_all(pj(f.a, f.dir, "root"))
	write_file(f, pj(f.a, state, "candidate.pins"), candidate)
	write_file(f, pj(f.a, state, "base"), BASE + "\n")
	write_file(f, pj(f.a, state, "candidate.range"), BASE + "\n" + TREE + "\n")
	hash := candidate_hash if candidate_hash != "" else roll.sha256_hex(transmute([]byte)candidate)
	write_file(f, pj(f.a, f.dir, "root", "result.json"), ag_result(f, status, hash))
	return candidate
}

ag_read :: proc(f: ^Fixture, parts: ..string) -> string {
	data, err := os.read_entire_file(pj(f.a, ..parts), f.a)
	if err != nil {
		return ""
	}
	return string(data)
}

// ---- The manifests ----

@(test)
parses_the_cli_manifest :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	m, err := roll.parse_cli_manifest(transmute([]byte)ag_cli_manifest(f), f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, m.version, "1.5.32")
	testing.expect_value(t, m.url, AG_CLI_URL)
	testing.expect_value(t, m.sha512, "cli-sha512-1.5.32")

	// The JSON parser has no depth limit: sixteen arrays under the root
	// exceed the nesting root allows.
	deep := fmt.aprintf(
		`{{"version":"1.5.32","url":"%s","sha512":"x","x":%s%s}}`,
		AG_CLI_URL, strings.repeat("[", 16, f.a), strings.repeat("]", 16, f.a), allocator = f.a)
	bad := []string{
		"",
		"   ",
		"{",
		`[]`,
		`"x"`,
		`{}`,
		`{"version":"1.5.32","url":"` + AG_CLI_URL + `"}`,
		`{"version":"1.5.32","sha512":"x"}`,
		`{"url":"` + AG_CLI_URL + `","sha512":"x"}`,
		`{"version":"","url":"` + AG_CLI_URL + `","sha512":"x"}`,
		`{"version":"1.5.32-beta","url":"` + AG_CLI_URL + `","sha512":"x"}`,
		`{"version":"1.5.32","url":"","sha512":"x"}`,
		`{"version":"1.5.32","url":"` + AG_CLI_URL + `","sha512":""}`,
		`{"version":1532,"url":"` + AG_CLI_URL + `","sha512":"x"}`,
		`{"version":"1.5.32","url":"` + AG_CLI_URL + `","sha512":"x"} {}`,
		deep,
	}
	for text in bad {
		_, e := roll.parse_cli_manifest(transmute([]byte)text, f.a)
		testing.expectf(t, e != "", "%q was taken", text)
	}
	// Fifteen arrays reach depth 16, which is allowed; brackets inside
	// strings do not count.
	ok15 := fmt.aprintf(
		`{{"version":"1.5.32","url":"%s","sha512":"x","x":%s%s}}`,
		AG_CLI_URL, strings.repeat("[", 15, f.a), strings.repeat("]", 15, f.a), allocator = f.a)
	_, e := roll.parse_cli_manifest(transmute([]byte)ok15, f.a)
	testing.expect_value(t, e, "")
	deep_string := ag_cli_manifest(f, sha512 = strings.repeat("[", 40, f.a))
	_, e = roll.parse_cli_manifest(transmute([]byte)deep_string, f.a)
	testing.expect_value(t, e, "")
}

@(test)
parses_the_app_manifest :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	m, err := roll.parse_app_manifest(transmute([]byte)ag_app_manifest(f), f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, m.version, "2.39.0")
	testing.expect_value(t, m.url, AG_APP_URL)
	testing.expect_value(t, m.sha512, "app-sha512-2.39.0")

	// As the manifest is since 2.43.1: the AppImage alone.
	alone := "version: 2.43.1\nfiles:\n  - url: " + AG_APP_URL + "\n    sha512: image-sha\n    size: 1\npath: Antigravity.AppImage\nsha512: image-sha\n"
	m, err = roll.parse_app_manifest(transmute([]byte)alone, f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, m, roll.Manifest{version = "2.43.1", url = AG_APP_URL, sha512 = "image-sha"})

	// Quoted values, CRLF line ends and the AppImage first.
	quoted := "version: '2.40.0'\r\n" +
		"files:\r\n" +
		"  - url: '" + AG_PREFIX + "antigravity-hub/2.40.0-1/linux-x64/Antigravity.AppImage'\r\n" +
		"    sha512: \"image-sha\"\r\n" +
		"    size: 1\r\n" +
		"  - url: " + AG_PREFIX + "antigravity-hub/2.40.0-1/linux-x64/Antigravity.deb\r\n" +
		"    sha512: deb-sha\r\n" +
		"    size: 2\r\n"
	m, err = roll.parse_app_manifest(transmute([]byte)quoted, f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, m.version, "2.40.0")
	testing.expect_value(t, m.sha512, "image-sha")
	testing.expect_value(t, m.url, AG_PREFIX + "antigravity-hub/2.40.0-1/linux-x64/Antigravity.AppImage")

	bad := []string{
		"",
		"files:\n  - url: " + AG_DEB_URL + "\n    sha512: x\nversion: 2.39.0\n",
		"version: 2.39.0\nfiles:\n  - url: " + AG_DEB_URL + "\n    sha512: x\n",
		"version: 2.39.0\nfiles:\n  - url: " + AG_APP_URL + "\n",
		"version: 2.39.0\nfiles:\n  - sha512: x\n",
		"version: 2.39.0\nfiles:\n  - url: " + AG_APP_URL + "\n    sha512: \n",
		"files:\n  - url: " + AG_APP_URL + "\n    sha512: x\n",
		"version: not-a-version\nfiles:\n  - url: " + AG_APP_URL + "\n    sha512: x\n",
		"version: 2.39.0\n",
		"just some text\n",
	}
	for text in bad {
		_, e := roll.parse_app_manifest(transmute([]byte)text, f.a)
		testing.expectf(t, e != "", "%q was taken", text)
	}
	_, e := roll.parse_app_manifest(transmute([]byte)strings.repeat(" ", 2 << 20, f.a), f.a)
	testing.expect(t, e != "", "a 2 MiB manifest was taken")
}

@(test)
formats_pins_that_parse_back :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	p := roll.Pins{
		cli = {version = "1.5.32", url = AG_CLI_URL, sha512 = "cli-sha512-1.5.32"},
		app = {version = "2.39.0", url = AG_APP_URL, sha512 = "app-sha512-2.39.0"},
	}
	text := roll.format_pins(p, f.a)
	q, err := roll.parse_pins(transmute([]byte)text, f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, q, p)
	// Quotes and backslashes in a string stay valid JSON.
	p.cli.sha512 = `a"b\c`
	text = roll.format_pins(p, f.a)
	q, err = roll.parse_pins(transmute([]byte)text, f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, q.cli.sha512, p.cli.sha512)
}

// ---- Root: update ----

@(test)
root_bumps_builds_and_switches_with_only_the_pin_file_replaced :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	log := strings.builder_make(f.a)
	cfg := ag_root_config(f, fu, .Bump, &log)
	outcome, status := update_retried(cfg)
	testing.expect_value(t, outcome, roll.Update_Outcome.Switched)
	testing.expect_value(t, status, 0)

	order := []string{
		"curl ",
		"curl ",
		"systemctl --machine=alice@.host --user start -- ravnix-antigravity-update-prepare.service",
		cat(f, "setpriv --reuid=alice --regid=users --clear-groups -- cat -- ", cfg.candidate),
		"setpriv --reuid=alice --regid=users --clear-groups -- cat -- /home/alice/.local/state/ravnix/antigravity-update/candidate.range",
		"setpriv --reuid=alice --regid=users --clear-groups -- git --git-dir=/home/alice/.local/state/ravnix/antigravity-update/flake.git",
		"cp ",
		"nix --extra-experimental-features nix-command flakes build --no-link --print-out-paths --no-write-lock-file ",
		"nix --extra-experimental-features nix-command flakes path-info --recursive " + TOPLEVEL,
		"nix-env --profile /nix/var/nix/profiles/system --set " + TOPLEVEL,
		TOPLEVEL + "/bin/switch-to-configuration switch",
		"systemctl --machine=alice@.host --user start --no-block -- ravnix-antigravity-update-finish.service",
	}
	testing.expect_value(t, len(fu.calls), len(order))
	for want, i in order {
		if i < len(fu.calls) {
			testing.expectf(t, strings.has_prefix(fu.calls[i], want), "call %d: %q, want %q", i, fu.calls[i], want)
		}
	}
	// Both manifests were fetched by root itself, over https.
	testing.expect(t, strings.has_suffix(fu.calls[0], AG_CLI_MANIFEST_URL), fu.calls[0])
	testing.expect(t, strings.has_suffix(fu.calls[1], AG_APP_MANIFEST_URL), fu.calls[1])
	// The git check compared the candidate's range and read the changed paths.
	testing.expect(t, strings.contains(fu.calls[5], "diff-tree -r --name-only --no-commit-id " + BASE + " " + TREE), fu.calls[5])
	// Built from the deployed flake with only the pin file replaced.
	testing.expect(t, strings.contains(fu.calls[7], cat(f, "path:", pj(f.a, f.dir, "root", "work"), "#nixosConfigurations.muninn.config.system.build.toplevel")), fu.calls[7])
	// The closure was checked before the switch.
	testing.expect(t, strings.contains(fu.calls[8], "path-info --recursive " + TOPLEVEL), fu.calls[8])
	testing.expect(t, !called(fu, "nix --extra-experimental-features nix-command flakes eval"), "antigravity builds without an eval")
	testing.expect_value(t, ag_read(f, f.dir, "root", "work", AG_PINS), fu.candidate)

	r, perr := roll.parse_result(read_result(f), f.a)
	testing.expect_value(t, perr, "")
	testing.expect_value(t, r.status, "switched")
	testing.expect_value(t, r.from, "1.5.31")
	testing.expect_value(t, r.to, "1.5.32")
	testing.expect_value(t, r.from_app, "2.38.0")
	testing.expect_value(t, r.to_app, "2.39.0")
	testing.expect_value(t, r.candidate, roll.sha256_hex(transmute([]byte)fu.candidate))
}

@(test)
root_stops_when_the_running_pins_are_current :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.cli_manifest_body = ag_cli_manifest(f, version = "1.5.31", url = AG_CLI_URL_OLD, sha512 = "cli-sha512-1.5.31")
	fu.app_manifest_body = ag_app_manifest(f, version = "2.38.0", image_url = AG_APP_URL_OLD, image_sha512 = "app-sha512-2.38.0")
	log := strings.builder_make(f.a)
	outcome, status := update_retried(ag_root_config(f, fu, .Bump, &log))
	testing.expect_value(t, outcome, roll.Update_Outcome.Current)
	testing.expect_value(t, status, 0)
	testing.expect_value(t, len(fu.calls), 2)
	testing.expect_value(t, count(fu, "systemctl"), 0)
	testing.expect(t, strings.contains(strings.to_string(log), "nothing to do"), strings.to_string(log))
	testing.expect(t, !os.exists(pj(f.a, f.dir, "root", "result.json")))
}

@(test)
root_refuses_a_pin_that_lies :: proc(t: ^testing.T) {
	Case :: struct {
		name:          string,
		pin_candidate: string, // which pins the candidate holds, "" for the valid bump
		raw_candidate: string, // when not a pin file at all
		cli_manifest:  string,
		app_manifest:  string,
		changed_files: string,
		range:         string,
		want:          string,
	}
	cases := []Case{
		{"cli older", "cli-older", "", "", "", "", "", "not newer"},
		{"cli equal with another hash", "cli-equal-hash", "", "", "", "", "", "not newer"},
		{"app older", "app-older", "", "", "", "", "", "not newer"},
		{"app equal", "app-equal", "", "", "", "", "", "not newer"},
		{"cli foreign URL", "cli-foreign", "", "", "", "", "", "not under"},
		{"app path escape", "app-escape", "", "", "", "", "", "not under"},
		{"cli hash the manifest does not give", "cli-hash", "", "", "", "", "", "sha512"},
		{"app hash the manifest does not give", "app-hash", "", "", "", "", "", "sha512"},
		{"cli URL the manifest does not give", "cli-url", "", "", "", "", "", "URL"},
		{"app version the manifest does not give", "valid", "", "", "app-later", "", "", "version"},
		{"empty pin file", "", "", "", "", "", "", "empty"},
		{"malformed JSON", "", `{"cli":`, "", "", "", "", "JSON"},
		{"missing app key", "", `{"cli":{"version":"1.5.32","url":"` + AG_CLI_URL + `","sha512":"cli-sha512-1.5.32"}}`, "", "", "", "", "app"},
		{"extra key in the candidate", "", `{"cli":{"version":"1.5.32","url":"` + AG_CLI_URL + `","sha512":"cli-sha512-1.5.32"},"app":{"version":"2.39.0","url":"` + AG_APP_URL + `","sha512":"app-sha512-2.39.0"},"extra":1}` + "\n", "", "", "", "", "canonical"},
		{"candidate not in canonical form", "", "{\n  \"cli\": {\n    \"version\": \"1.5.32\",\n    \"url\": \"" + AG_CLI_URL + "\",\n    \"sha512\": \"cli-sha512-1.5.32\"\n  },\n  \"app\": {\n    \"version\": \"2.39.0\",\n    \"url\": \"" + AG_APP_URL + "\",\n    \"sha512\": \"app-sha512-2.39.0\"\n  }\n}\n", "", "", "", "", "canonical"},
		{"a second file changed", "", "", "", "", AG_PINS + "\nflake.nix\n", "", "flake.nix"},
		{"another file instead of the pin file", "", "", "", "", "flake.nix\n", "", "flake.nix"},
		{"a range that is no range", "", "", "", "", "", "nope\n", "changed"},
	}
	for c in cases {
		f := fixture(t)
		fu := ag_fake(f)
		switch c.pin_candidate {
		case "cli-older":
			fu.candidate = ag_pins_json(f, cli_version = "1.5.30", cli_sha512 = "cli-sha512-1.5.30")
		case "cli-equal-hash":
			fu.candidate = ag_pins_json(f, cli_version = "1.5.31", cli_url = AG_CLI_URL_OLD, cli_sha512 = "other")
		case "app-older":
			fu.candidate = ag_pins_json(f, app_version = "2.37.9", app_sha512 = "other")
		case "app-equal":
			fu.candidate = ag_pins_json(f, app_version = "2.38.0", app_url = AG_APP_URL_OLD, app_sha512 = "other")
		case "cli-foreign":
			fu.candidate = ag_pins_json(f, cli_url = "https://example.invalid/x.tar.gz")
		case "app-escape":
			fu.candidate = ag_pins_json(f, app_url = AG_PREFIX + "../elsewhere/Antigravity.AppImage")
		case "cli-hash":
			fu.candidate = ag_pins_json(f, cli_sha512 = "cli-sha512-other")
		case "app-hash":
			fu.candidate = ag_pins_json(f, app_sha512 = "app-sha512-other")
		case "cli-url":
			fu.candidate = ag_pins_json(f, cli_url = AG_PREFIX + "antigravity-cli/other/linux_amd64.tar.gz")
		}
		if c.raw_candidate != "" {
			fu.candidate = strings.clone(c.raw_candidate, f.a)
		}
		if c.name == "empty pin file" {
			fu.candidate_empty = true
		}
		if c.cli_manifest != "" {
			fu.cli_manifest_body = strings.clone(c.cli_manifest, f.a)
		}
		if c.app_manifest == "app-later" {
			fu.app_manifest_body = "version: 2.40.0\nfiles:\n  - url: " + AG_APP_URL + "\n    sha512: app-sha512-2.39.0\n"
		} else if c.app_manifest != "" {
			fu.app_manifest_body = strings.clone(c.app_manifest, f.a)
		}
		if c.changed_files != "" {
			fu.changed_files = strings.clone(c.changed_files, f.a)
		}
		if c.range != "" {
			fu.candidate_range = strings.clone(c.range, f.a)
		}
		log := strings.builder_make(f.a)
		outcome, status := update_retried(ag_root_config(f, fu, .Bump, &log))
		text := strings.to_string(log)
		testing.expectf(t, outcome == roll.Update_Outcome.Refused, "%s: %v", c.name, outcome)
		testing.expectf(t, status == 1, "%s: status %d", c.name, status)
		testing.expectf(t, strings.contains(text, c.want), "%s: log %q lacks %q", c.name, text, c.want)
		testing.expectf(t, !called(fu, "cp "), "%s: copied the flake", c.name)
		testing.expectf(t, !called(fu, "nix "), "%s: built", c.name)
		testing.expectf(t, !called(fu, "nix-env"), "%s: set the profile", c.name)
		testing.expectf(t, called(fu, "systemctl --machine=alice@.host --user start --no-block -- ravnix-antigravity-update-finish.service"), "%s: finish not started", c.name)
		r, perr := roll.parse_result(read_result(f), f.a)
		testing.expectf(t, perr == "", "%s: result: %s", c.name, perr)
		testing.expect_value(t, r.status, "refused")
		fixture_destroy(f)
	}
}

@(test)
root_refusal_on_the_laptop_is_told_once :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.candidate = ag_pins_json(f, cli_url = "https://example.invalid/x.tar.gz")
	log := strings.builder_make(f.a)
	cfg := ag_root_config(f, fu, .Follow, &log)
	outcome, status := update_retried(cfg)
	testing.expect_value(t, outcome, roll.Update_Outcome.Refused)
	testing.expect_value(t, status, 1)
	testing.expect_value(t, count(fu, "systemctl --machine=alice@.host --user start --no-block -- ravnix-antigravity-update-finish.service"), 1)
	calls := len(fu.calls)
	outcome, status = update_retried(cfg)
	testing.expect_value(t, outcome, roll.Update_Outcome.Not_Moved)
	testing.expect_value(t, status, 0)
	testing.expect(t, strings.contains(strings.to_string(log), "followed already"), strings.to_string(log))
	testing.expect_value(t, count(fu, "systemctl --machine=alice@.host --user start --no-block -- ravnix-antigravity-update-finish.service"), 1)
	testing.expect(t, len(fu.calls) > calls, "the second run still read the candidate")
}

@(test)
root_waits_when_a_manifest_is_unreachable_on_the_server :: proc(t: ^testing.T) {
	// On the server, before the user's side is asked for anything.
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.manifest_fails = true
	log := strings.builder_make(f.a)
	outcome, status := update_retried(ag_root_config(f, fu, .Bump, &log))
	testing.expect_value(t, outcome, roll.Update_Outcome.Verify_Unreachable)
	testing.expect_value(t, status, roll.EXIT_LOCKED)
	testing.expect_value(t, count(fu, "systemctl"), 0)
	testing.expect_value(t, count(fu, "nix"), 0)
	testing.expect(t, strings.contains(strings.to_string(log), "nothing was done"), strings.to_string(log))
}

@(test)
root_waits_when_a_manifest_is_unreachable_on_the_laptop :: proc(t: ^testing.T) {
	// On the laptop, the manifest root fetches to check the pushed pin cannot
	// be reached: 75, the pending marker, and the same pin tried again.
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.manifest_fails = true
	log := strings.builder_make(f.a)
	cfg := ag_root_config(f, fu, .Follow, &log)
	outcome, status := update_retried(cfg)
	testing.expect_value(t, outcome, roll.Update_Outcome.Verify_Unreachable)
	testing.expect_value(t, status, roll.EXIT_LOCKED)
	testing.expect_value(t, count(fu, "nix "), 0)
	testing.expect(t, os.exists(pj(f.a, f.dir, "root", "pending")))
	testing.expect(t, !os.exists(pj(f.a, f.dir, "root", "followed")))
	outcome, status = update_retried(cfg)
	testing.expect_value(t, outcome, roll.Update_Outcome.Verify_Unreachable)
	testing.expect_value(t, count(fu, "systemctl --machine=alice@.host --user start -- ravnix-antigravity-update-prepare.service"), 2)
}

@(test)
root_follows_the_pushed_pin_after_its_own_checks :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	log := strings.builder_make(f.a)
	cfg := ag_root_config(f, fu, .Follow, &log)
	outcome, status := update_retried(cfg)
	testing.expect_value(t, outcome, roll.Update_Outcome.Switched)
	testing.expect_value(t, status, 0)
	// Root fetched both manifests itself, the CLI's first.
	testing.expect_value(t, count(fu, "curl "), 2)
	seen := 0
	for c in fu.calls {
		if strings.has_prefix(c, "curl ") {
			want := AG_CLI_MANIFEST_URL if seen == 0 else AG_APP_MANIFEST_URL
			testing.expectf(t, strings.has_suffix(c, want), "curl call %d: %s", seen, c)
			seen += 1
		}
	}
	testing.expect(t, called(fu, "nix --extra-experimental-features nix-command flakes build"))
	testing.expect(t, called(fu, TOPLEVEL + "/bin/switch-to-configuration switch"))
	r, perr := roll.parse_result(read_result(f), f.a)
	testing.expect_value(t, perr, "")
	testing.expect_value(t, r.status, "switched")
	testing.expect(t, strings.contains(r.message, "1.5.32/2.39.0"), r.message)
	// The same pin again is followed already.
	calls := len(fu.calls)
	outcome, status = update_retried(cfg)
	testing.expect_value(t, outcome, roll.Update_Outcome.Not_Moved)
	testing.expect_value(t, status, 0)
	testing.expect(t, strings.contains(strings.to_string(log), "followed already"), strings.to_string(log))
	testing.expect(t, len(fu.calls) > calls)
}

@(test)
root_follow_fetches_only_the_manifest_of_a_changed_component :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	// Only the App moved; the CLI pin stays as it runs.
	fu.candidate = ag_pins_json(
		f,
		cli_version = "1.5.31",
		cli_url = AG_CLI_URL_OLD,
		cli_sha512 = "cli-sha512-1.5.31",
	)
	// The CLI manifest is garbage: it must not even be fetched.
	fu.cli_manifest_body = "not json"
	fu.closure = ag_closure(f, cli_version = "1.5.31", app_version = "2.39.0")
	log := strings.builder_make(f.a)
	outcome, status := update_retried(ag_root_config(f, fu, .Follow, &log))
	testing.expect_value(t, outcome, roll.Update_Outcome.Switched)
	testing.expect_value(t, status, 0)
	testing.expect_value(t, count(fu, "curl "), 1)
	curl_call := ""
	for c in fu.calls {
		if strings.has_prefix(c, "curl ") {
			curl_call = c
		}
	}
	testing.expect(t, strings.has_suffix(curl_call, AG_APP_MANIFEST_URL), curl_call)
}

@(test)
root_follow_says_nothing_when_the_pins_have_not_moved :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.candidate = ag_running_json(f)
	log := strings.builder_make(f.a)
	outcome, status := update_retried(ag_root_config(f, fu, .Follow, &log))
	testing.expect_value(t, outcome, roll.Update_Outcome.Not_Moved)
	testing.expect_value(t, status, 0)
	testing.expect_value(t, count(fu, "curl "), 0)
	testing.expect_value(t, count(fu, "nix "), 0)
	testing.expect(t, strings.contains(strings.to_string(log), "nothing to follow"), strings.to_string(log))
}

@(test)
root_build_failure_switches_nothing :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.build_fails = true
	log := strings.builder_make(f.a)
	outcome, status := update_retried(ag_root_config(f, fu, .Bump, &log))
	testing.expect_value(t, outcome, roll.Update_Outcome.Build_Failed)
	testing.expect_value(t, status, 1)
	testing.expect(t, !called(fu, "nix-env"))
	testing.expect(t, !called(fu, TOPLEVEL))
	testing.expect(t, strings.contains(strings.to_string(log), "did not build on muninn"), strings.to_string(log))
	r, perr := roll.parse_result(read_result(f), f.a)
	testing.expect_value(t, perr, "")
	testing.expect_value(t, r.status, "build-failed")
}

@(test)
root_refuses_a_build_whose_closure_lacks_the_candidate_version :: proc(t: ^testing.T) {
	// The build's closure must carry the CLI version, and the App version
	// when the host installs the App (the closure has an App path). Nothing
	// is switched, and the user is told.
	Case :: struct {
		name:    string,
		closure: string,
		want:    string,
	}
	cases := []Case{
		{
			"CLI missing",
			TOPLEVEL + "\n" + AG_CLI_STORE_PREFIX + "1.5.31\n" + AG_APP_STORE_PREFIX + "2.39.0\n",
			"antigravity-cli-1.5.32",
		},
		{
			"App missing where the host installs it",
			TOPLEVEL + "\n" + AG_CLI_STORE_PREFIX + "1.5.32\n" + AG_APP_STORE_PREFIX + "2.38.0\n",
			"antigravity-app-2.39.0",
		},
	}
	for c in cases {
		f := fixture(t)
		fu := ag_fake(f)
		fu.closure = c.closure
		log := strings.builder_make(f.a)
		outcome, status := update_retried(ag_root_config(f, fu, .Bump, &log))
		text := strings.to_string(log)
		testing.expectf(t, outcome == roll.Update_Outcome.Verify_Failed, "%s: %v", c.name, outcome)
		testing.expectf(t, status == 1, "%s: status %d", c.name, status)
		testing.expectf(t, strings.contains(text, c.want), "%s: log %q lacks %q", c.name, text, c.want)
		testing.expectf(t, called(fu, "nix --extra-experimental-features nix-command flakes path-info --recursive " + TOPLEVEL), "%s: no closure check", c.name)
		testing.expectf(t, !called(fu, "nix-env"), "%s: set the profile", c.name)
		testing.expectf(t, !called(fu, TOPLEVEL), "%s: switched", c.name)
		r, perr := roll.parse_result(read_result(f), f.a)
		testing.expectf(t, perr == "", "%s: result: %s", c.name, perr)
		testing.expect_value(t, r.status, "verify-failed")
		testing.expectf(t, called(fu, "systemctl --machine=alice@.host --user start --no-block -- ravnix-antigravity-update-finish.service"), "%s: finish not started", c.name)
		fixture_destroy(f)
	}
	// A host without the App (no antigravity-app path in the closure) is not
	// asked for the App version.
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.closure = ag_closure(f, with_app = false)
	log := strings.builder_make(f.a)
	outcome, status := update_retried(ag_root_config(f, fu, .Bump, &log))
	testing.expect_value(t, outcome, roll.Update_Outcome.Switched)
	testing.expect_value(t, status, 0)
}

@(test)
root_follow_waits_quietly_when_the_pin_is_older_than_the_manifest :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	// Google's manifests have moved past the pin the server pushed.
	fu.cli_manifest_body = ag_cli_manifest(
		f,
		version = "1.5.33",
		url = AG_PREFIX + "antigravity-cli/1.5.33/linux_amd64.tar.gz",
		sha512 = "cli-sha512-1.5.33",
	)
	fu.app_manifest_body = ag_app_manifest(
		f,
		version = "2.40.0",
		image_url = AG_PREFIX + "antigravity-hub/2.40.0-1/linux-x64/Antigravity.AppImage",
		image_sha512 = "app-sha512-2.40.0",
	)
	log := strings.builder_make(f.a)
	cfg := ag_root_config(f, fu, .Follow, &log)
	outcome, status := update_retried(cfg)
	testing.expect_value(t, outcome, roll.Update_Outcome.Waiting)
	testing.expect_value(t, status, roll.EXIT_LOCKED)
	testing.expect_value(t, len(fu.notified), 0)
	testing.expect(t, !os.exists(pj(f.a, f.dir, "root", "result.json")))
	testing.expect(t, !os.exists(pj(f.a, f.dir, "root", "followed")))
	testing.expect(t, os.exists(pj(f.a, f.dir, "root", "pending")))
	testing.expect(t, !called(fu, "cp "))
	testing.expect(t, !called(fu, "nix "))
	testing.expect(t, !called(fu, "systemctl --machine=alice@.host --user start --no-block -- ravnix-antigravity-update-finish.service"))

	// The server's next push names the newer version: the next run takes it.
	new_cli_url := AG_PREFIX + "antigravity-cli/1.5.33/linux_amd64.tar.gz"
	new_app_url := AG_PREFIX + "antigravity-hub/2.40.0-1/linux-x64/Antigravity.AppImage"
	fu.candidate = ag_pins_json(
		f,
		cli_version = "1.5.33",
		cli_url = new_cli_url,
		cli_sha512 = "cli-sha512-1.5.33",
		app_version = "2.40.0",
		app_url = new_app_url,
		app_sha512 = "app-sha512-2.40.0",
	)
	fu.closure = ag_closure(f, cli_version = "1.5.33", app_version = "2.40.0")
	outcome, status = update_retried(cfg)
	testing.expect_value(t, outcome, roll.Update_Outcome.Switched)
	testing.expect_value(t, status, 0)
	testing.expect(t, !os.exists(pj(f.a, f.dir, "root", "pending")))
	testing.expect(t, os.exists(pj(f.a, f.dir, "root", "followed")))
	r, perr := roll.parse_result(read_result(f), f.a)
	testing.expect_value(t, perr, "")
	testing.expect_value(t, r.status, "switched")
	testing.expect_value(t, r.to, "1.5.33")
	testing.expect_value(t, r.to_app, "2.40.0")
	testing.expect(t, strings.contains(r.message, "1.5.33/2.40.0"), r.message)
}

@(test)
root_waits_quietly_while_the_users_side_cannot_run :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.prepare_fails = true
	fu.prepare_status = "75"
	log := strings.builder_make(f.a)
	outcome, status := update_retried(ag_root_config(f, fu, .Follow, &log))
	testing.expect_value(t, outcome, roll.Update_Outcome.Waiting)
	testing.expect_value(t, status, roll.EXIT_LOCKED)
	testing.expect_value(t, count(fu, "setpriv"), 0)
	testing.expect_value(t, len(fu.notified), 0)
	testing.expect(t, os.exists(pj(f.a, f.dir, "root", "pending")))
}

// ---- The user's side: prepare ----

@(test)
prepare_bumps_the_manifests_into_the_fetched_pin_file :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.remote_pins = ag_running_json(f)
	log := strings.builder_make(f.a)
	status := roll.prepare(ag_prepare_config(f, fu, .Bump, &log))
	testing.expect_value(t, status, 0)
	candidate := ag_read(f, f.dir, "user", "candidate.pins")
	q, err := roll.parse_pins(transmute([]byte)candidate, f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, q.cli.version, "1.5.32")
	testing.expect_value(t, q.cli.url, AG_CLI_URL)
	testing.expect_value(t, q.cli.sha512, "cli-sha512-1.5.32")
	testing.expect_value(t, q.app.version, "2.39.0")
	testing.expect_value(t, q.app.url, AG_APP_URL)
	testing.expect_value(t, q.app.sha512, "app-sha512-2.39.0")
	// The change is from the fetched base to a tree holding only the pin file.
	testing.expect_value(t, ag_read(f, f.dir, "user", "candidate.range"), BASE + "\n" + TREE + "\n")
	testing.expect_value(t, ag_read(f, f.dir, "user", "base"), BASE + "\n")
	user_git := cat(f, "git --git-dir=", pj(f.a, f.dir, "user", "flake.git"))
	testing.expect(t, called(fu, cat(f, user_git, " show ", BASE, ":", AG_PINS)))
	testing.expect(t, called(fu, "curl "))
	testing.expect(t, called(fu, cat(f, user_git, " read-tree ", BASE)))
	testing.expect(t, called(fu, cat(f, user_git, " update-index --cacheinfo 100644,", BLOB, ",", AG_PINS)))
	testing.expect(t, called(fu, cat(f, user_git, " write-tree")))
	// The blob it wrote is exactly the candidate pin file.
	found := false
	for i in 0 ..< len(fu.calls) {
		if strings.has_prefix(fu.calls[i], cat(f, user_git, " hash-object -w --stdin")) {
			testing.expect_value(t, fu.inputs[i], candidate)
			found = true
		}
	}
	testing.expect(t, found, "hash-object was not run")
}

@(test)
prepare_keeps_a_component_the_manifests_did_not_move :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.remote_pins = ag_running_json(f)
	fu.app_manifest_body = ag_app_manifest(f, version = "2.38.0", image_url = AG_APP_URL_OLD, image_sha512 = "different")
	log := strings.builder_make(f.a)
	status := roll.prepare(ag_prepare_config(f, fu, .Bump, &log))
	testing.expect_value(t, status, 0)
	q, err := roll.parse_pins(transmute([]byte)ag_read(f, f.dir, "user", "candidate.pins"), f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, q.cli.version, "1.5.32")
	testing.expect_value(t, q.app.version, "2.38.0")
	testing.expect_value(t, q.app.url, AG_APP_URL_OLD)
	testing.expect_value(t, q.app.sha512, "app-sha512-2.38.0")
}

@(test)
prepare_follow_leaves_the_pushed_pin_and_the_pin_commits_range :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.remote_pins = ag_pins_json(f)
	fu.pins_commit = AG_PIN_COMMIT
	fu.pins_parents = AG_PIN_COMMIT + " " + AG_PIN_PARENT + "\n"
	fu.base_tree = TREE
	log := strings.builder_make(f.a)
	user_git := cat(f, "git --git-dir=", pj(f.a, f.dir, "user", "flake.git"))
	status := roll.prepare(ag_prepare_config(f, fu, .Follow, &log))
	testing.expect_value(t, status, 0)
	testing.expect_value(t, len(fu.notified), 0)
	testing.expect_value(t, ag_read(f, f.dir, "user", "candidate.pins"), fu.remote_pins)
	testing.expect_value(t, ag_read(f, f.dir, "user", "candidate.range"), AG_PIN_PARENT + "\n" + TREE + "\n")
	testing.expect_value(t, ag_read(f, f.dir, "user", "base"), BASE + "\n")
	testing.expect_value(t, count(fu, "curl "), 0)
	testing.expect(t, called(fu, cat(f, user_git, " log -1 --format=%H ", BASE, " -- ", AG_PINS)))
	testing.expect(t, called(fu, cat(f, user_git, " rev-list --parents -n 1 ", AG_PIN_COMMIT)))
	testing.expect(t, called(fu, cat(f, user_git, " rev-parse --verify --quiet ", AG_PIN_COMMIT, "^{tree}")))
}

@(test)
prepare_follow_stops_quietly_on_a_merge_tip_with_unchanged_pins :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.remote_pins = ag_running_json(f)
	// The branch tip BASE is a merge commit; the last commit that touched
	// the pin file is an ordinary commit earlier on the branch.
	fu.base_parent = BASE + " " + AG_PARENT + " " + AG_PIN_PARENT + "\n"
	fu.pins_commit = AG_PIN_COMMIT
	fu.pins_parents = AG_PIN_COMMIT + " " + AG_PIN_PARENT + "\n"
	fu.base_tree = TREE
	log := strings.builder_make(f.a)
	status := roll.prepare(ag_prepare_config(f, fu, .Follow, &log))
	testing.expect_value(t, status, 0)
	testing.expect_value(t, len(fu.notified), 0)
	testing.expect_value(t, ag_read(f, f.dir, "user", "candidate.pins"), fu.remote_pins)
	fu.candidate = fu.remote_pins
	fu.candidate_range = ag_read(f, f.dir, "user", "candidate.range")
	outcome, rstatus := roll.update(ag_root_config(f, fu, .Follow, &log))
	testing.expect_value(t, outcome, roll.Update_Outcome.Not_Moved)
	testing.expect_value(t, rstatus, 0)
	testing.expect_value(t, len(fu.notified), 0)
	testing.expect(t, !os.exists(pj(f.a, f.dir, "root", "pending")))
	testing.expect_value(t, count(fu, "curl "), 0)
	testing.expect_value(t, count(fu, "nix "), 0)
	testing.expect(t, strings.contains(strings.to_string(log), "nothing to follow"), strings.to_string(log))
}

@(test)
prepare_follow_follows_a_merge_tip_with_changed_pins :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.remote_pins = ag_pins_json(f)
	fu.base_parent = BASE + " " + AG_PARENT + " " + AG_PIN_PARENT + "\n"
	// The pin change came in through AG_PARENT, one of the merge's parents.
	fu.pins_commit = AG_PARENT
	fu.pins_parents = AG_PARENT + " " + AG_PIN_PARENT + "\n"
	fu.pin_parent_oid = AG_PIN_PARENT
	fu.pin_changed_files = AG_PINS + "\n"
	fu.changed_files = "flake.nix\n"
	fu.base_tree = TREE
	log := strings.builder_make(f.a)
	status := roll.prepare(ag_prepare_config(f, fu, .Follow, &log))
	testing.expect_value(t, status, 0)
	testing.expect_value(t, len(fu.notified), 0)
	testing.expect_value(t, ag_read(f, f.dir, "user", "candidate.range"), AG_PIN_PARENT + "\n" + TREE + "\n")
	fu.candidate = fu.remote_pins
	fu.candidate_range = ag_read(f, f.dir, "user", "candidate.range")
	outcome, rstatus := roll.update(ag_root_config(f, fu, .Follow, &log))
	testing.expect_value(t, outcome, roll.Update_Outcome.Switched)
	testing.expect_value(t, rstatus, 0)
	testing.expect_value(t, count(fu, "curl "), 2)
	testing.expect(t, called(fu, "nix --extra-experimental-features nix-command flakes build"))
	testing.expect(t, called(fu, TOPLEVEL + "/bin/switch-to-configuration switch"))
}

@(test)
root_follows_a_pin_commit_with_another_commit_on_top :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.remote_pins = ag_pins_json(f)
	// The branch tip BASE is an ordinary commit on top of the pin commit
	// AG_PIN_COMMIT; the pin commit itself changed only the pin file.
	fu.base_parent = BASE + " " + AG_PIN_COMMIT + "\n"
	fu.pins_commit = AG_PIN_COMMIT
	fu.pins_parents = AG_PIN_COMMIT + " " + AG_PIN_PARENT + "\n"
	fu.pin_parent_oid = AG_PIN_PARENT
	fu.pin_changed_files = AG_PINS + "\n"
	fu.changed_files = "flake.nix\n"
	fu.base_tree = TREE
	log := strings.builder_make(f.a)
	status := roll.prepare(ag_prepare_config(f, fu, .Follow, &log))
	testing.expect_value(t, status, 0)
	fu.candidate = fu.remote_pins
	fu.candidate_range = ag_read(f, f.dir, "user", "candidate.range")
	outcome, rstatus := roll.update(ag_root_config(f, fu, .Follow, &log))
	testing.expect_value(t, outcome, roll.Update_Outcome.Switched)
	testing.expect_value(t, rstatus, 0)
	testing.expect(t, called(fu, TOPLEVEL + "/bin/switch-to-configuration switch"))
}

@(test)
prepare_ag_waits_quietly_for_a_locked_vault :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.vault_locked = true
	log := strings.builder_make(f.a)
	status := roll.prepare(ag_prepare_config(f, fu, .Follow, &log))
	testing.expect_value(t, status, roll.EXIT_LOCKED)
	testing.expect_value(t, len(fu.notified), 0)
	testing.expect_value(t, count(fu, "git "), 0)
	testing.expect(t, !os.exists(pj(f.a, f.dir, "user", "candidate.pins")))
}

@(test)
prepare_tells_why_it_cannot_read_the_pin_file :: proc(t: ^testing.T) {
	for remote in ([]string{"", "{"}) {
		f := fixture(t)
		fu := ag_fake(f)
		fu.remote_pins = remote
		log := strings.builder_make(f.a)
		status := roll.prepare(ag_prepare_config(f, fu, .Bump, &log))
		testing.expect_value(t, status, 1)
		testing.expect_value(t, len(fu.notified), 1)
		note := fu.notified[0]
		testing.expect(t, strings.contains(note, "Antigravity"), note)
		testing.expect(t, strings.contains(note, AG_PINS), note)
		fixture_destroy(f)
	}
}

@(test)
prepare_tells_a_manifest_it_cannot_read :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.remote_pins = ag_running_json(f)
	fu.manifest_fails = true
	log := strings.builder_make(f.a)
	user_git := cat(f, "git --git-dir=", pj(f.a, f.dir, "user", "flake.git"))
	status := roll.prepare(ag_prepare_config(f, fu, .Bump, &log))
	testing.expect_value(t, status, 1)
	testing.expect_value(t, len(fu.notified), 1)
	note := fu.notified[0]
	testing.expect(t, strings.contains(note, "manifest"), note)
	testing.expect_value(t, count(fu, cat(f, user_git, " write-tree")), 0)
}

// ---- The user's side: finish ----

@(test)
finish_commits_signed_onto_the_base_with_only_the_pin_file :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	candidate := ag_prepared(f, "switched")
	log := strings.builder_make(f.a)
	cfg := ag_finish_config(f, fu, .Bump, &log)
	status := roll.finish(cfg)
	testing.expect_value(t, status, 0)
	git := cat(f, "git --git-dir=", cfg.repo)
	order := []string{
		cat(f, git, " hash-object -w --stdin"),
		cat(f, git, " read-tree ", BASE),
		cat(f, git, " update-index --cacheinfo 100644,", BLOB, ",", AG_PINS),
		cat(f, git, " write-tree"),
		cat(f, git, " commit-tree -S ", TREE, " -p ", BASE, " -F -"),
		cat(f, git, " push --quiet -- ", REMOTE, " ", COMMIT, ":refs/heads/main"),
		"ravnix-notify --topic updates --",
	}
	testing.expect_value(t, len(fu.calls), len(order))
	for want, i in order {
		if i < len(fu.calls) {
			testing.expectf(t, strings.has_prefix(fu.calls[i], want), "call %d: %q, want %q", i, fu.calls[i], want)
		}
	}
	testing.expect_value(t, fu.inputs[0], candidate)
	testing.expect(t, strings.has_prefix(fu.inputs[4], "chore: update Antigravity to 1.5.32/2.39.0\n\n"), fu.inputs[4])
	testing.expect(t, strings.contains(note(fu), "muninn runs Antigravity 1.5.32/2.39.0 now (was 1.5.31/2.38.0)"), note(fu))
	// The same result again: handled already, nothing done twice.
	n := len(fu.calls)
	status = roll.finish(cfg)
	testing.expect_value(t, status, 0)
	testing.expect_value(t, len(fu.calls), n)
}

@(test)
finish_follow_only_tells :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	ag_prepared(f, "switched")
	// Follow's result message is root's.
	message := "muninn runs Antigravity 1.5.32/2.39.0 now (was 1.5.31/2.38.0); Google's manifests vouch for both pins."
	write_file(f, pj(f.a, f.dir, "root", "result.json"), ag_result_follow(f, message))
	log := strings.builder_make(f.a)
	status := roll.finish(ag_finish_config(f, fu, .Follow, &log))
	testing.expect_value(t, status, 0)
	testing.expect_value(t, len(fu.calls), 1)
	testing.expect(t, strings.has_prefix(fu.calls[0], "ravnix-notify --topic updates"))
	testing.expect_value(t, note(fu), message)
}

ag_result_follow :: proc(f: ^Fixture, message: string) -> string {
	b := strings.builder_make(f.a)
	strings.write_string(&b, `{"id":"22","status":"switched","mode":"follow","host":"muninn","from":"1.5.31","to":"1.5.32","from_app":"2.38.0","to_app":"2.39.0","candidate":"","message":`)
	roll.write_json_string(&b, message)
	strings.write_string(&b, "}\n")
	return strings.to_string(b)
}

@(test)
finish_ag_only_tells_a_failure :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	ag_prepared(f, "build-failed")
	log := strings.builder_make(f.a)
	status := roll.finish(ag_finish_config(f, fu, .Bump, &log))
	testing.expect_value(t, status, 0)
	testing.expect_value(t, len(fu.calls), 1)
	testing.expect(t, strings.has_prefix(fu.calls[0], "ravnix-notify --topic updates"))
	testing.expect(t, strings.contains(note(fu), "refused the pin candidate"), note(fu))
}

@(test)
finish_ag_pushes_nothing_it_could_not_sign :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.commit_fails = true
	ag_prepared(f, "switched")
	log := strings.builder_make(f.a)
	cfg := ag_finish_config(f, fu, .Bump, &log)
	git := cat(f, "git --git-dir=", cfg.repo)
	status := roll.finish(cfg)
	testing.expect_value(t, status, 1)
	testing.expect(t, !called(fu, cat(f, git, " push")))
	testing.expect(t, strings.contains(note(fu), "could not be committed"), note(fu))
}

@(test)
finish_publishes_only_the_pin_file_root_built :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	ag_prepared(f, "switched", strings.repeat("0", 64, f.a))
	log := strings.builder_make(f.a)
	status := roll.finish(ag_finish_config(f, fu, .Bump, &log))
	testing.expect_value(t, status, 1)
	testing.expect_value(t, count(fu, "git "), 0)
	testing.expect_value(t, len(fu.notified), 1)
}

@(test)
finish_tells_a_refused_push :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.push_fails = true
	ag_prepared(f, "switched")
	log := strings.builder_make(f.a)
	status := roll.finish(ag_finish_config(f, fu, .Bump, &log))
	testing.expect_value(t, status, 1)
	testing.expect(t, strings.contains(note(fu), "was refused"), note(fu))
}

// ---- The command line ----

@(test)
the_two_products_share_one_update_lock :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	log := strings.builder_make(f.a)
	ccfg := root_config(f, fake_update(f), .Bump, &log)
	acfg := ag_root_config(f, fu, .Bump, &log)
	testing.expect_value(t, acfg.lock, ccfg.lock)
	testing.expect_value(t, roll.default_update_config().lock, roll.SHARED_UPDATE_LOCK)
	_ = os.make_directory_all(acfg.state_dir)
	held, ok := roll.take_lock(acfg.lock)
	testing.expect(t, ok)
	outcome, status := roll.update(acfg)
	os.close(held)
	testing.expect_value(t, outcome, roll.Update_Outcome.Locked)
	testing.expect_value(t, status, roll.EXIT_LOCKED)
	testing.expect_value(t, len(fu.calls), 0)
}

@(test)
antigravity_waits_for_another_update_to_release_the_shared_lock :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := ag_fake(f)
	fu.cli_manifest_body = ag_cli_manifest(f, version = "1.5.31", url = AG_CLI_URL_OLD, sha512 = "cli-sha512-1.5.31")
	fu.app_manifest_body = ag_app_manifest(f, version = "2.38.0", image_url = AG_APP_URL_OLD, image_sha512 = "app-sha512-2.38.0")
	log := strings.builder_make(f.a)
	cfg := ag_root_config(f, fu, .Bump, &log)
	_ = os.make_directory_all(cfg.state_dir)
	held, ok := roll.take_lock(cfg.lock)
	testing.expect(t, ok)
	write_peer_marker(cfg.lock)
	fu.release_lock = held
	fu.release_after = 2
	outcome, status := roll.update(cfg)
	testing.expect_value(t, outcome, roll.Update_Outcome.Current)
	testing.expect_value(t, status, 0)
	testing.expect_value(t, fu.sleeps, 2)
	testing.expect(t, fu.release_lock == nil, "the run did not wait for the peer's lock")
}

@(test)
a_follow_that_finds_the_lock_held_writes_the_retry_marker :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	fu := fake_update(f)
	log := strings.builder_make(f.a)
	cfg := root_config(f, fu, .Follow, &log)
	held, ok := roll.take_lock(cfg.lock)
	testing.expect(t, ok)
	outcome, status := roll.update(cfg)
	os.close(held)
	testing.expect_value(t, outcome, roll.Update_Outcome.Locked)
	testing.expect_value(t, status, roll.EXIT_LOCKED)
	testing.expect(t, os.exists(pj(f.a, f.dir, "root", "pending")))
	testing.expect(t, !os.exists(pj(f.a, f.dir, "root", "result.json")))
	testing.expect_value(t, len(fu.calls), 0)
}

@(test)
parses_antigravity_command_lines :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	env := roll.Environment{state_home = "/s", home = "/h"}

	a, err := roll.parse_args({"update", "--product", "antigravity", "--mode", "bump", "--flake", "/f", "--host", "h", "--user", "u", "--group", "g", "--candidate", "/c"}, env, f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, a.update.product, roll.Product.Antigravity)
	testing.expect_value(t, a.update.pins, AG_PINS)
	testing.expect_value(t, a.update.cli_manifest, roll.DEFAULT_CLI_MANIFEST)
	testing.expect_value(t, a.update.app_manifest, roll.DEFAULT_APP_MANIFEST)
	testing.expect_value(t, a.update.state_dir, roll.ANTIGRAVITY_ROOT_STATE)
	testing.expect_value(t, a.update.lock, roll.SHARED_UPDATE_LOCK)
	testing.expect_value(t, a.update.prepare_unit, roll.ANTIGRAVITY_PREPARE_UNIT)
	testing.expect_value(t, a.update.finish_unit, roll.ANTIGRAVITY_FINISH_UNIT)
	testing.expect_value(t, a.update.host, "h")
	testing.expect_value(t, a.update.candidate, "/c")

	a, err = roll.parse_args({"update", "--product", "antigravity", "--mode", "follow", "--flake", "/f", "--host", "h", "--user", "u", "--group", "g", "--candidate", "/c", "--pins", "pins/live.json", "--cli-manifest", "https://forge/cli", "--app-manifest", "https://forge/app", "--state", "/var/x", "--prepare-unit", "a.service", "--finish-unit", "b.service"}, env, f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, a.update.pins, "pins/live.json")
	testing.expect_value(t, a.update.cli_manifest, "https://forge/cli")
	testing.expect_value(t, a.update.app_manifest, "https://forge/app")
	testing.expect_value(t, a.update.state_dir, "/var/x")

	// Default stays claude-code.
	a, err = roll.parse_args({"update", "--mode", "bump", "--flake", "/f", "--host", "h", "--user", "u", "--group", "g", "--running", "1.2.3", "--candidate", "/c"}, env, f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, a.update.product, roll.Product.Claude_Code)
	testing.expect_value(t, a.update.state_dir, roll.DEFAULT_ROOT_STATE)
	testing.expect_value(t, a.update.lock, roll.SHARED_UPDATE_LOCK)
	testing.expect_value(t, a.update.prepare_unit, roll.PREPARE_UNIT)

	a, err = roll.parse_args({"update-prepare", "--product", "antigravity", "--mode", "follow", "--remote", REMOTE, "--host", "h"}, env, f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, a.prepare.product, roll.Product.Antigravity)
	testing.expect_value(t, a.prepare.state_dir, "/s/ravnix/antigravity-update")
	testing.expect_value(t, a.prepare.repo, "/s/ravnix/antigravity-update/flake.git")
	testing.expect_value(t, a.prepare.pins, AG_PINS)
	testing.expect_value(t, a.prepare.cli_manifest, roll.DEFAULT_CLI_MANIFEST)
	testing.expect_value(t, a.prepare.app_manifest, roll.DEFAULT_APP_MANIFEST)

	a, err = roll.parse_args({"update-finish", "--product", "antigravity", "--mode", "bump", "--remote", REMOTE, "--pins", "x.json", "--result", "/r.json"}, roll.Environment{state_home = "/s"}, f.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, a.finish.product, roll.Product.Antigravity)
	testing.expect_value(t, a.finish.state_dir, "/s/ravnix/antigravity-update")
	testing.expect_value(t, a.finish.pins, "x.json")

	for bad in ([][]string{
		{"update", "--product", "antigravity", "--mode", "bump", "--flake", "/f", "--host", "h", "--user", "u", "--group", "g", "--candidate", "/c", "--pins", "/abs.json"},
		{"update", "--product", "antigravity", "--mode", "bump", "--flake", "/f", "--host", "h", "--user", "u", "--group", "g", "--candidate", "/c", "--pins", "../x.json"},
		{"update", "--product", "antigravity", "--mode", "bump", "--flake", "/f", "--host", "h", "--user", "u", "--group", "g", "--candidate", "/c", "--pins", "a/../b.json"},
		{"update", "--product", "antigravity", "--mode", "bump", "--flake", "/f", "--host", "h", "--user", "u", "--group", "g", "--candidate", "/c", "--pins", ""},
		{"update", "--product", "antigravity", "--mode", "bump", "--flake", "/f", "--host", "h", "--user", "u", "--group", "g", "--candidate", "/c", "--cli-manifest", "http://forge/cli"},
		{"update", "--product", "antigravity", "--mode", "bump", "--flake", "/f", "--host", "h", "--user", "u", "--group", "g", "--candidate", "/c", "--app-manifest", "not a url"},
		{"update", "--product", "sideways", "--mode", "bump", "--flake", "/f", "--host", "h", "--user", "u", "--group", "g", "--candidate", "/c"},
		{"update", "--product", "antigravity", "--mode", "bump", "--flake", "/f", "--host", "h", "--user", "u", "--group", "g"},
		{"update-prepare", "--product", "antigravity", "--mode", "bump", "--remote", REMOTE},
		{"update-finish", "--product", "antigravity", "--mode", "bump", "--remote", REMOTE, "--pins", "/abs.json"},
	}) {
		_, e := roll.parse_args(bad, env, f.a)
		testing.expectf(t, e != "", "accepted %v", bad)
	}
}
