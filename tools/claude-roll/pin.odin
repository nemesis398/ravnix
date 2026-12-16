// Antigravity's pins: the one pin file the private flake holds
// (`{"cli":{...},"app":{...}}`) and the checks root applies to a candidate
// before it builds it. The CLI pin is `{version, url, sha512}`, the App pin
// `{version, url, sha256}`, both hashes hex as the source gives them.
//
// Root accepts a candidate when at least one pin changed, and every changed
// pin has a newer version and a URL that is a plain path under
// ACCEPTED_URL_PREFIX, the changed CLI pin is the one the manifest root
// fetched describes, and the changed App pin's sha256 is the hash of the
// tarball root fetched. A pin identical to the running one in every field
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

// The CLI's pin, as its release manifest gives it.
CLI_Pin :: struct {
	version: string,
	url:     string,
	sha512:  string,
}

// The App's pin: the tarball's version, URL and sha256.
App_Pin :: struct {
	version: string,
	url:     string,
	sha256:  string,
}

// The live pin file: both pins side by side.
Pins :: struct {
	cli: CLI_Pin,
	app: App_Pin,
}

// The CLI's release manifest, as root fetches it itself.
Manifest :: struct {
	version: string,
	url:     string,
	sha512:  string,
}

// parse_pins reads a pin file. Both keys are required, also on a host that
// runs only one product: a pin file without the App pin is refused.
parse_pins :: proc(data: []byte, allocator: runtime.Allocator = context.allocator) -> (p: Pins, err: string) {
	if len(data) == 0 {
		return p, "the pin file is empty"
	}
	if len(data) > MAX_PINS {
		return p, "the pin file is larger than 1 MiB"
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
	if p.app.sha256, err = pin_string(app, "sha256"); err != "" {
		return p, "the app pin has no sha256"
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
// pins the host runs, the CLI manifest root fetched itself, and the sha256
// of the App tarball root fetched itself. A pin identical to the running one
// is taken unchanged and not checked further; only a changed one is checked.
validate_pins :: proc(running, candidate: Pins, manifest: Manifest, app_hash: string) -> (ok: bool, reason: string) {
	cli_changed := candidate.cli.version != running.cli.version ||
		candidate.cli.url != running.cli.url ||
		candidate.cli.sha512 != running.cli.sha512
	app_changed := candidate.app.version != running.app.version ||
		candidate.app.url != running.app.url ||
		candidate.app.sha256 != running.app.sha256
	if !cli_changed && !app_changed {
		return false, "nothing to update"
	}
	if cli_changed {
		if !valid_version(candidate.cli.version) {
			return false, fmt.tprintf("the CLI pin's version %q is not a version", candidate.cli.version)
		}
		if compare_versions(candidate.cli.version, running.cli.version) <= 0 {
			return false, fmt.tprintf("the CLI pin's version %s is not newer than the running %s", candidate.cli.version, running.cli.version)
		}
		if !valid_pin_url(candidate.cli.url) {
			return false, fmt.tprintf("the CLI pin's URL %q is not under %s as a plain path", candidate.cli.url, ACCEPTED_URL_PREFIX)
		}
		if candidate.cli.version != manifest.version {
			return false, fmt.tprintf("the CLI pin's version %s is not the manifest's %s", candidate.cli.version, manifest.version)
		}
		if candidate.cli.url != manifest.url {
			return false, "the CLI pin's URL is not the manifest's"
		}
		if candidate.cli.sha512 != manifest.sha512 {
			return false, "the CLI pin's sha512 is not the manifest's"
		}
	}
	if app_changed {
		if !valid_version(candidate.app.version) {
			return false, fmt.tprintf("the App pin's version %q is not a version", candidate.app.version)
		}
		if compare_versions(candidate.app.version, running.app.version) <= 0 {
			return false, fmt.tprintf("the App pin's version %s is not newer than the running %s", candidate.app.version, running.app.version)
		}
		if !valid_pin_url(candidate.app.url) {
			return false, fmt.tprintf("the App pin's URL %q is not under %s as a plain path", candidate.app.url, ACCEPTED_URL_PREFIX)
		}
		if candidate.app.sha256 != app_hash {
			return false, "the App pin's sha256 is not the hash of the fetched tarball"
		}
	}
	return true, ""
}

// valid_pin_url is the URL prefix check, with the rest of the URL kept a
// plain path: `..` segments and encoded or query forms could leave the
// prefix once a client resolves them.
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
