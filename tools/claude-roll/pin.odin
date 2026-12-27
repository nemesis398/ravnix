// Antigravity's pins: the one pin file the private flake holds
// (`{"cli":{...},"app":{...}}`) and the checks root applies to a candidate
// before it builds it. Both pins are `{version, url, sha512}`, each hash as
// its own manifest gives it: hex for the CLI, base64 for the App.
//
// Root accepts a candidate when at least one pin changed, and every changed
// pin has a newer version and a URL that is a plain path under
// ACCEPTED_URL_PREFIX, the changed CLI pin is the one the CLI manifest root
// fetched describes, and the changed App pin is the AppImage entry of the App
// manifest root fetched. A pin identical to the running one in every field
// stays as it is. Any other candidate is refused with the reason (README.md,
// "The update").
package claude_roll

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:strings"

// Every accepted pin URL starts with this; the rest must be a plain path.
ACCEPTED_URL_PREFIX :: "https://storage.googleapis.com/antigravity-public/"

// A pin file larger than this is no pin file anyone wrote.
MAX_PINS :: 1 << 20
// The deepest brackets root lets a pin file or a CLI manifest nest: both
// are three levels deep. core:encoding/json recurses once per level and
// does not bound it itself, so the nesting is scanned before parsing.
MAX_JSON_NESTING :: 16

// A release pin: a version, and the URL and sha512 its manifest gives it.
Pin :: struct {
	version: string,
	url:     string,
	sha512:  string,
}

// The CLI's pin, as its release manifest gives it.
CLI_Pin :: Pin

// The App's pin: the AppImage's version, URL and sha512, as its manifest gives it.
App_Pin :: Pin

// The live pin file: both pins side by side.
Pins :: struct {
	cli: CLI_Pin,
	app: App_Pin,
}

// A release manifest entry, as root fetches it itself: the CLI manifest's
// root, or the AppImage entry of the App's YAML manifest. The CLI's sha512 is
// hex and the App's base64, so both are compared as opaque strings and never
// converted.
Manifest :: Pin

// parse_pins reads a pin file. Both keys are required, also on a host that
// runs only one product: a pin file without the App pin is refused.
parse_pins :: proc(data: []byte, allocator: runtime.Allocator = context.allocator) -> (p: Pins, err: string) {
	if len(data) == 0 {
		return p, "the pin file is empty"
	}
	if len(data) > MAX_PINS {
		return p, "the pin file is larger than 1 MiB"
	}
	if !nesting_within(data, MAX_JSON_NESTING) {
		return p, "the pin file nests deeper than 16 levels"
	}
	v, e := json.parse(data, .JSON, false, allocator)
	if e != .None {
		return p, fmt.aprintf("the pin file is not JSON (%v)", e, allocator = allocator)
	}
	obj, is_obj := v.(json.Object)
	if !is_obj {
		return p, "the pin file is not a JSON object"
	}
	cli, has_cli := obj["cli"].(json.Object)
	if !has_cli {
		return p, "the pin file has no cli pin"
	}
	app, has_app := obj["app"].(json.Object)
	if !has_app {
		return p, "the pin file has no app pin"
	}

	if p.cli.version, err = pin_string(cli, "version"); err != "" {
		return p, "the cli pin has no version"
	}
	if !valid_version(p.cli.version) {
		return p, fmt.aprintf("the cli pin's version %q is not a version", p.cli.version, allocator = allocator)
	}
	if p.cli.url, err = pin_string(cli, "url"); err != "" {
		return p, "the cli pin has no url"
	}
	if p.cli.sha512, err = pin_string(cli, "sha512"); err != "" {
		return p, "the cli pin has no sha512"
	}

	if p.app.version, err = pin_string(app, "version"); err != "" {
		return p, "the app pin has no version"
	}
	if !valid_version(p.app.version) {
		return p, fmt.aprintf("the app pin's version %q is not a version", p.app.version, allocator = allocator)
	}
	if p.app.url, err = pin_string(app, "url"); err != "" {
		return p, "the app pin has no url"
	}
	if p.app.sha512, err = pin_string(app, "sha512"); err != "" {
		return p, "the app pin has no sha512"
	}
	return p, ""
}

// pin_string reads a non-empty string field of a pin.
@(private = "file")
pin_string :: proc(obj: json.Object, key: string) -> (s: string, err: string) {
	v, has := obj[key]
	if !has {
		return "", "missing"
	}
	str, is_s := v.(json.String)
	if !is_s || str == "" {
		return "", "not a string"
	}
	return str, ""
}

// validate_pins applies root's checks to a candidate pin file against the
// pins the host runs, the CLI manifest root fetched itself, and the AppImage
// entry of the App manifest root fetched itself. A pin identical to the
// running one is taken unchanged and not checked further; only a changed one
// is checked.
validate_pins :: proc(
	running, candidate: Pins,
	cli_manifest, app_manifest: Manifest,
) -> (ok: bool, reason: string) {
	cli_changed := candidate.cli != running.cli
	app_changed := candidate.app != running.app
	if !cli_changed && !app_changed {
		return false, "nothing to update"
	}
	if cli_changed {
		if valid, why := validate_pin("CLI", running.cli, candidate.cli, cli_manifest); !valid {
			return false, why
		}
	}
	if app_changed {
		if valid, why := validate_pin("App", running.app, candidate.app, app_manifest); !valid {
			return false, why
		}
	}
	return true, ""
}

// validate_pin checks one changed pin against the pin the host runs and the
// manifest root fetched itself; NOUN names the component in the reason.
@(private = "file")
validate_pin :: proc(noun: string, running, candidate, manifest: Pin) -> (ok: bool, reason: string) {
	if !valid_version(candidate.version) {
		return false, fmt.tprintf("the %s pin's version %q is not a version", noun, candidate.version)
	}
	if compare_versions(candidate.version, running.version) <= 0 {
		return false, fmt.tprintf("the %s pin's version %s is not newer than the running %s", noun, candidate.version, running.version)
	}
	if !valid_pin_url(candidate.url) {
		return false, fmt.tprintf("the %s pin's URL %q is not under %s as a plain path", noun, candidate.url, ACCEPTED_URL_PREFIX)
	}
	if candidate.version != manifest.version {
		return false, fmt.tprintf("the %s pin's version %s is not the manifest's %s", noun, candidate.version, manifest.version)
	}
	if candidate.url != manifest.url {
		return false, fmt.tprintf("the %s pin's URL is not the manifest's", noun)
	}
	if candidate.sha512 != manifest.sha512 {
		return false, fmt.tprintf("the %s pin's sha512 is not the manifest's", noun)
	}
	return true, ""
}

// pins_older_than_manifests says whether every changed pin is a newer,
// validly addressed pin that is older than the manifest root fetched now
// names: what an honest server push from an earlier manifest looks like
// once Google has released again. The next push takes the newer pin, so the
// follow waits for it quietly instead of refusing this one for good.
pins_older_than_manifests :: proc(
	running, candidate: Pins,
	cli_manifest, app_manifest: Manifest,
) -> bool {
	cli_changed := candidate.cli != running.cli
	app_changed := candidate.app != running.app
	if !cli_changed && !app_changed {
		return false
	}
	if cli_changed && !pin_older_than_manifest(running.cli, candidate.cli, cli_manifest) {
		return false
	}
	if app_changed && !pin_older_than_manifest(running.app, candidate.app, app_manifest) {
		return false
	}
	return true
}

@(private = "file")
pin_older_than_manifest :: proc(running, candidate, manifest: Pin) -> bool {
	if !valid_version(candidate.version) || compare_versions(candidate.version, running.version) <= 0 {
		return false
	}
	if !valid_pin_url(candidate.url) {
		return false
	}
	return compare_versions(candidate.version, manifest.version) < 0
}
@(private = "file")
valid_pin_url :: proc(url: string) -> bool {
	if !strings.has_prefix(url, ACCEPTED_URL_PREFIX) {
		return false
	}
	rest := url[len(ACCEPTED_URL_PREFIX):]
	if rest == "" {
		return false
	}
	for i in 0 ..< len(rest) {
		c := rest[i]
		if c <= ' ' || c == '\\' || c == '%' || c == '?' || c == '#' {
			return false
		}
	}
	start := 0
	for i in 0 ..< len(rest) {
		if rest[i] == '/' {
			seg := rest[start:i]
			if seg == "." || seg == ".." {
				return false
			}
			start = i + 1
		}
	}
	seg := rest[start:]
	return seg != "." && seg != ".."
}
