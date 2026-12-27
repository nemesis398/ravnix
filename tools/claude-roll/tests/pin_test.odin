// Antigravity's pins: reading the pin file and the checks root applies to a
// candidate before it builds it (README.md, "The update").
package claude_roll_tests

import "core:fmt"
import "core:strings"
import "core:testing"
import roll ".."

PIN_URL_PREFIX :: "https://storage.googleapis.com/antigravity-public/"
PIN_CLI_URL :: "https://storage.googleapis.com/antigravity-public/antigravity-cli/1.5.32/linux_amd64.tar.gz"
PIN_APP_URL :: "https://storage.googleapis.com/antigravity-public/antigravity-hub/2.39.0-1/linux-x64/antigravity_amd64.AppImage"

// pin_json builds a pin file with the fields the caller gives.
pin_json :: proc(
	f: ^Fixture,
	cli_version := "1.5.32",
	cli_url := PIN_CLI_URL,
	cli_sha512 := "cli-sha512-1.5.32",
	app_version := "2.39.0",
	app_url := PIN_APP_URL,
	app_sha512 := "app-sha512-2.39.0",
) -> string {
	return fmt.aprintf(
		`{{"cli":{{"version":"%s","url":"%s","sha512":"%s"}},"app":{{"version":"%s","url":"%s","sha512":"%s"}}}}`,
		cli_version, cli_url, cli_sha512, app_version, app_url, app_sha512, allocator = f.a)
}

// pin_running is the pair of pins the host runs now, one version behind
// the valid candidate.
pin_running :: proc() -> roll.Pins {
	return roll.Pins{
		cli = {
			version = "1.5.31",
			url = "https://storage.googleapis.com/antigravity-public/antigravity-cli/1.5.31/linux_amd64.tar.gz",
			sha512 = "cli-sha512-1.5.31",
		},
		app = {
			version = "2.38.0",
			url = "https://storage.googleapis.com/antigravity-public/antigravity-hub/2.34.0-1/linux-x64/antigravity_amd64.AppImage",
			sha512 = "app-sha512-2.38.0",
		},
	}
}

pin_manifest :: proc() -> roll.Manifest {
	return roll.Manifest{version = "1.5.32", url = PIN_CLI_URL, sha512 = "cli-sha512-1.5.32"}
}

pin_app_manifest :: proc() -> roll.Manifest {
	return roll.Manifest{version = "2.39.0", url = PIN_APP_URL, sha512 = "app-sha512-2.39.0"}
}

// pin_running_json builds the pin file that holds the running pins unchanged.
pin_running_json :: proc(f: ^Fixture) -> string {
	r := pin_running()
	return pin_json(
		f,
		cli_version = r.cli.version,
		cli_url = r.cli.url,
		cli_sha512 = r.cli.sha512,
		app_version = r.app.version,
		app_url = r.app.url,
		app_sha512 = r.app.sha512,
	)
}

// pin_running_manifest is the manifest of the CLI the host runs.
pin_running_manifest :: proc() -> roll.Manifest {
	r := pin_running()
	return roll.Manifest{version = r.cli.version, url = r.cli.url, sha512 = r.cli.sha512}
}

pin_parse :: proc(t: ^testing.T, f: ^Fixture, text: string) -> roll.Pins {
	p, err := roll.parse_pins(transmute([]byte)text, f.a)
	testing.expectf(t, err == "", "parse_pins refused %q: %s", text, err)
	return p
}

@(test)
takes_a_valid_bump :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	candidate := pin_parse(t, f, pin_json(f))
	testing.expect_value(t, candidate.cli.version, "1.5.32")
	testing.expect_value(t, candidate.cli.url, PIN_CLI_URL)
	testing.expect_value(t, candidate.cli.sha512, "cli-sha512-1.5.32")
	testing.expect_value(t, candidate.app.version, "2.39.0")
	testing.expect_value(t, candidate.app.url, PIN_APP_URL)
	testing.expect_value(t, candidate.app.sha512, "app-sha512-2.39.0")

	ok, reason := roll.validate_pins(pin_running(), candidate, pin_manifest(), pin_app_manifest())
	testing.expectf(t, ok, "the valid bump was refused: %s", reason)
	testing.expect_value(t, reason, "")
}

@(test)
takes_a_cli_only_bump :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	// Only the CLI moves; the App pin stays the running one and is not
	// checked against the App manifest.
	running := pin_running()
	candidate := pin_parse(
		t,
		f,
		pin_json(
			f,
			app_version = running.app.version,
			app_url = running.app.url,
			app_sha512 = running.app.sha512,
		),
	)
	stale_app := roll.Manifest{version = "2.30.0", url = "https://example.invalid/a.AppImage", sha512 = "other"}
	ok, reason := roll.validate_pins(running, candidate, pin_manifest(), stale_app)
	testing.expectf(t, ok, "the CLI-only bump was refused: %s", reason)
	testing.expect_value(t, reason, "")
}

@(test)
takes_an_app_only_bump :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	// Only the App moves; the CLI pin stays the running one, and the
	// CLI manifest then describes that running CLI.
	running := pin_running()
	candidate := pin_parse(
		t,
		f,
		pin_json(
			f,
			cli_version = running.cli.version,
			cli_url = running.cli.url,
			cli_sha512 = running.cli.sha512,
		),
	)
	ok, reason := roll.validate_pins(running, candidate, pin_running_manifest(), pin_app_manifest())
	testing.expectf(t, ok, "the App-only bump was refused: %s", reason)
	testing.expect_value(t, reason, "")
	// The unchanged CLI is not checked against the CLI manifest root fetched.
	stale := roll.Manifest{version = "1.5.30", url = "https://example.invalid/x.tar.gz", sha512 = "other"}
	ok, reason = roll.validate_pins(running, candidate, stale, pin_app_manifest())
	testing.expectf(t, ok, "the App-only bump with a stale manifest was refused: %s", reason)
}

@(test)
refuses_an_unchanged_pin_file :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	running := pin_running()
	candidate := pin_parse(t, f, pin_running_json(f))
	ok, reason := roll.validate_pins(running, candidate, pin_running_manifest(), pin_app_manifest())
	testing.expectf(t, !ok, "an unchanged pin file was taken")
	testing.expectf(t, strings.contains(reason, "nothing to update"), "reason: %q", reason)
}

@(test)
refuses_a_same_version_with_another_hash :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	running := pin_running()
	cases := []struct {
		name:          string,
		text:          string,
		cli_manifest:  roll.Manifest,
		app_manifest:  roll.Manifest,
	}{
		{
			"CLI",
			pin_json(
				f,
				cli_version = running.cli.version,
				cli_url = running.cli.url,
				cli_sha512 = "cli-sha512-other",
				app_version = running.app.version,
				app_url = running.app.url,
				app_sha512 = running.app.sha512,
			),
			{version = running.cli.version, url = running.cli.url, sha512 = "cli-sha512-other"},
			pin_app_manifest(),
		},
		{
			"App",
			pin_json(
				f,
				cli_version = running.cli.version,
				cli_url = running.cli.url,
				cli_sha512 = running.cli.sha512,
				app_version = running.app.version,
				app_url = running.app.url,
				app_sha512 = "app-sha512-other",
			),
			pin_running_manifest(),
			{version = running.app.version, url = running.app.url, sha512 = "app-sha512-other"},
		},
	}
	for c in cases {
		p := pin_parse(t, f, c.text)
		ok, reason := roll.validate_pins(running, p, c.cli_manifest, c.app_manifest)
		testing.expectf(t, !ok, "%s with the same version and another hash was taken", c.name)
		testing.expectf(t, strings.contains(reason, "not newer"), "%s: %q", c.name, reason)
	}
}

@(test)
refuses_a_version_that_is_not_newer :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	manifest := pin_manifest()
	app_manifest := pin_app_manifest()
	cases := []struct {
		name: string,
		text: string,
	}{
		{"cli older", pin_json(f, cli_version = "1.5.30")},
		{"cli equal", pin_json(f, cli_version = "1.5.31")},
		{"cli shorter prefix equal by value", pin_json(f, cli_version = "1.5.31.0")},
		{"app older", pin_json(f, app_version = "2.37.9")},
		{"app equal", pin_json(f, app_version = "2.38.0")},
		{"app shorter prefix equal by value", pin_json(f, app_version = "2.38")},
	}
	for c in cases {
		p := pin_parse(t, f, c.text)
		ok, reason := roll.validate_pins(pin_running(), p, manifest, app_manifest)
		testing.expectf(t, !ok, "%s was taken", c.name)
		testing.expectf(t, strings.contains(reason, "not newer"), "%s: %q", c.name, reason)
	}
}

@(test)
refuses_a_url_outside_the_accepted_prefix :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	manifest := pin_manifest()
	app_manifest := pin_app_manifest()
	cases := []struct {
		name: string,
		text: string,
	}{
		{"cli elsewhere", pin_json(f, cli_url = "https://example.invalid/antigravity-cli.tar.gz")},
		{"cli plain http", pin_json(f, cli_url = "http://storage.googleapis.com/antigravity-public/x.tar.gz")},
		{"cli lookalike host", pin_json(f, cli_url = "https://storage.googleapis.com/antigravity-public.evil/x.tar.gz")},
		{"cli path escape", pin_json(f, cli_url = "https://storage.googleapis.com/antigravity-public/../elsewhere/x.tar.gz")},
		{"app elsewhere", pin_json(f, app_url = "https://example.invalid/Antigravity.AppImage")},
		{"app plain http", pin_json(f, app_url = "http://storage.googleapis.com/antigravity-public/x.AppImage")},
		{"app lookalike host", pin_json(f, app_url = "https://storage.googleapis.com/antigravity-public.evil/x.AppImage")},
	}
	for c in cases {
		p := pin_parse(t, f, c.text)
		ok, reason := roll.validate_pins(pin_running(), p, manifest, app_manifest)
		testing.expectf(t, !ok, "%s was taken", c.name)
		testing.expectf(t, strings.contains(reason, "not under"), "%s: %q", c.name, reason)
		testing.expectf(t, strings.contains(reason, PIN_URL_PREFIX), "%s: %q", c.name, reason)
	}
}

@(test)
refuses_a_cli_pin_the_manifest_does_not_vouch_for :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	candidate := pin_parse(t, f, pin_json(f))
	cases := []struct {
		name:     string,
		manifest: roll.Manifest,
		want:     string,
	}{
		{"another sha512", {version = "1.5.32", url = PIN_CLI_URL, sha512 = "sha512-other"}, "sha512"},
		{"empty manifest sha512", {version = "1.5.32", url = PIN_CLI_URL, sha512 = ""}, "sha512"},
		{"another version", {version = "1.5.33", url = PIN_CLI_URL, sha512 = "cli-sha512-1.5.32"}, "version"},
		{"another url", {version = "1.5.32", url = "https://storage.googleapis.com/antigravity-public/other.tar.gz", sha512 = "cli-sha512-1.5.32"}, "URL"},
	}
	for c in cases {
		ok, reason := roll.validate_pins(pin_running(), candidate, c.manifest, pin_app_manifest())
		testing.expectf(t, !ok, "%s was taken", c.name)
		testing.expectf(t, strings.contains(reason, "manifest"), "%s: %q", c.name, reason)
		testing.expectf(t, strings.contains(reason, c.want), "%s: %q", c.name, reason)
	}
}

@(test)
refuses_an_app_pin_the_manifest_does_not_vouch_for :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	candidate := pin_parse(t, f, pin_json(f))
	cases := []struct {
		name:     string,
		manifest: roll.Manifest,
		want:     string,
	}{
		{"another sha512", {version = "2.39.0", url = PIN_APP_URL, sha512 = "app-sha512-other"}, "sha512"},
		{"empty manifest sha512", {version = "2.39.0", url = PIN_APP_URL, sha512 = ""}, "sha512"},
		{"another version", {version = "2.40.0", url = PIN_APP_URL, sha512 = "app-sha512-2.39.0"}, "version"},
		{"another url", {version = "2.39.0", url = PIN_URL_PREFIX + "other.AppImage", sha512 = "app-sha512-2.39.0"}, "URL"},
	}
	for c in cases {
		ok, reason := roll.validate_pins(pin_running(), candidate, pin_manifest(), c.manifest)
		testing.expectf(t, !ok, "%s was taken", c.name)
		testing.expectf(t, strings.contains(reason, "manifest"), "%s: %q", c.name, reason)
		testing.expectf(t, strings.contains(reason, c.want), "%s: %q", c.name, reason)
	}
}

@(test)
refuses_a_pins_file_without_an_app_pin :: proc(t: ^testing.T) {
	// The server's pin file carries both pins; a missing app pin is refused
	// there as everywhere.
	f := fixture(t)
	defer fixture_destroy(f)
	only_cli := `{"cli":{"version":"1.5.32","url":"` + PIN_CLI_URL + `","sha512":"cli-sha512-1.5.32"}}`
	_, err := roll.parse_pins(transmute([]byte)only_cli, f.a)
	testing.expect(t, strings.contains(err, "app"), err)
	only_app := `{"app":{"version":"2.39.0","url":"` + PIN_APP_URL + `","sha512":"app-sha512-2.39.0"}}`
	_, err = roll.parse_pins(transmute([]byte)only_app, f.a)
	testing.expect(t, strings.contains(err, "cli"), err)
	null_app := `{"cli":{"version":"1.5.32","url":"` + PIN_CLI_URL + `","sha512":"cli-sha512-1.5.32"},"app":null}`
	_, err = roll.parse_pins(transmute([]byte)null_app, f.a)
	testing.expect(t, strings.contains(err, "app"), err)
}

@(test)
refuses_a_pins_file_it_cannot_read :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	bad := []string {
		"",
		"   \n",
		"{",
		`[{"cli":{},"app":{}}]`,
		`"nothing"`,
		`null`,
		"{}",
		`{"cli":{},"app":{}}`,
		// fields missing, wrong type, empty, or not a version
		pin_json(f, cli_version = ""),
		pin_json(f, cli_version = "1.5.32-beta"),
		pin_json(f, cli_url = ""),
		pin_json(f, cli_sha512 = ""),
		pin_json(f, app_version = ""),
		pin_json(f, app_version = "2.39.0.1.1"),
		pin_json(f, app_url = ""),
		pin_json(f, app_sha512 = ""),
		`{"cli":{"url":"` + PIN_CLI_URL + `","sha512":"x"},"app":{"version":"2.39.0","url":"` + PIN_APP_URL + `","sha512":"y"}}`,
		`{"cli":{"version":1532,"url":"` + PIN_CLI_URL + `","sha512":"x"},"app":{"version":"2.39.0","url":"` + PIN_APP_URL + `","sha512":"y"}}`,
		`{"cli":{"version":"1.5.32","url":"` + PIN_CLI_URL + `"},"app":{"version":"2.39.0","url":"` + PIN_APP_URL + `","sha512":"y"}}`,
		`{"cli":{"version":"1.5.32","url":"` + PIN_CLI_URL + `","sha512":"x"},"app":{"version":"2.39.0","url":"` + PIN_APP_URL + `"}}`,
		// the App pin still carries the old sha256 field
		`{"cli":{"version":"1.5.32","url":"` + PIN_CLI_URL + `","sha512":"x"},"app":{"version":"2.39.0","url":"` + PIN_APP_URL + `","sha256":"y"}}`,
	}
	for text in bad {
		_, err := roll.parse_pins(transmute([]byte)text, f.a)
		testing.expectf(t, err != "", "%q was taken", text)
	}
	// trailing data after the object
	trailing := fmt.aprintf("%s {}", pin_json(f), allocator = f.a)
	_, err := roll.parse_pins(transmute([]byte)trailing, f.a)
	testing.expectf(t, err != "", "%q was taken", trailing)
	_, err = roll.parse_pins(transmute([]byte)strings.repeat(" ", 2 << 20, f.a), f.a)
	testing.expect(t, strings.contains(err, "1 MiB"), err)

	// The JSON parser has no depth limit: sixteen arrays under the root
	// exceed the nesting root allows.
	prefix := fmt.aprintf(
		`{{"cli":{{"version":"1.5.32","url":"%s","sha512":"cli-sha512-1.5.32"}},"app":{{"version":"2.39.0","url":"%s","sha512":"app-sha512-2.39.0"}},"x":`,
		PIN_CLI_URL, PIN_APP_URL, allocator = f.a)
	deep := fmt.aprintf("%s%s%s}}", prefix, strings.repeat("[", 16, f.a), strings.repeat("]", 16, f.a), allocator = f.a)
	_, err = roll.parse_pins(transmute([]byte)deep, f.a)
	testing.expect(t, strings.contains(err, "nests deeper"), err)
	// Fifteen arrays reach depth 16, which is allowed; brackets inside
	// strings do not count.
	ok15 := fmt.aprintf("%s%s%s}}", prefix, strings.repeat("[", 15, f.a), strings.repeat("]", 15, f.a), allocator = f.a)
	_, err = roll.parse_pins(transmute([]byte)ok15, f.a)
	testing.expect_value(t, err, "")
	quoted := fmt.aprintf(
		`{{"cli":{{"version":"1.5.32","url":"%s","sha512":"%s"}},"app":{{"version":"2.39.0","url":"%s","sha512":"app-sha512-2.39.0"}}}}`,
		PIN_CLI_URL, strings.repeat("[", 100, f.a), PIN_APP_URL, allocator = f.a)
	_, err = roll.parse_pins(transmute([]byte)quoted, f.a)
	testing.expect_value(t, err, "")
}

@(test)
only_a_changed_pin_older_than_the_manifest_waits :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	running := pin_running()
	candidate := pin_parse(t, f, pin_json(f))
	later_cli := roll.Manifest{version = "1.5.33", url = PIN_CLI_URL, sha512 = "other"}
	later_app := roll.Manifest{version = "2.40.0", url = PIN_APP_URL, sha512 = "other"}
	testing.expect(t, roll.pins_older_than_manifests(running, candidate, later_cli, later_app))
	// The manifest's own version is not older: validate_pins checks it.
	testing.expect(t, !roll.pins_older_than_manifests(running, candidate, pin_manifest(), pin_app_manifest()))
	// A pin newer than the manifest is not an old honest push either.
	behind_cli := roll.Manifest{version = "1.5.31", url = PIN_CLI_URL, sha512 = "other"}
	behind_app := roll.Manifest{version = "2.38.0", url = PIN_APP_URL, sha512 = "other"}
	testing.expect(t, !roll.pins_older_than_manifests(running, candidate, behind_cli, behind_app))
	// A foreign URL is refused before the wait.
	outside := candidate
	outside.cli.url = "https://example.invalid/x.tar.gz"
	testing.expect(t, !roll.pins_older_than_manifests(running, outside, later_cli, later_app))
	// Nothing changed is no wait; nor is a pin that is not newer than running.
	testing.expect(t, !roll.pins_older_than_manifests(running, running, later_cli, later_app))
	// Only the changed component's manifest matters.
	only_cli := candidate
	only_cli.app = running.app
	testing.expect(t, roll.pins_older_than_manifests(running, only_cli, later_cli, {}))
}
