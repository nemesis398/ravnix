// The key lines: before a fetch, push or nix command that goes over SSH
// the tool says what comes and waits for Enter, so a touch of the security
// key always answers a line on the screen.
package ravnix_update

import "core:fmt"
import "core:strings"

// ssh_target_of splits a git remote that is reached over SSH into its user,
// host and port; each is "" when the URL does not say. A URL that is not SSH
// (https, file, a path) has no host and needs no key.
ssh_target_of :: proc(remote_url: string) -> (user, host, port: string) {
	url := strings.trim_space(remote_url)
	if i := strings.index(url, "://"); i >= 0 {
		scheme := url[:i]
		if scheme != "ssh" && scheme != "git+ssh" && scheme != "ssh+git" {
			return
		}
		authority := url[i + 3:]
		if j := strings.index_byte(authority, '/'); j >= 0 {
			authority = authority[:j]
		}
		if j := strings.last_index_byte(authority, '@'); j >= 0 {
			user = authority[:j]
			authority = authority[j + 1:]
		}
		if strings.has_prefix(authority, "[") {
			if j := strings.index_byte(authority, ']'); j >= 0 {
				host = authority[1:j]
				port = strings.trim_prefix(authority[j + 1:], ":")
				return
			}
		}
		if j := strings.index_byte(authority, ':'); j >= 0 {
			port = authority[j + 1:]
			authority = authority[:j]
		}
		host = authority
		return
	}
	// git's scp form, [user@]host:path, has its colon before any slash.
	colon := strings.index_byte(url, ':')
	slash := strings.index_byte(url, '/')
	if colon <= 0 || (slash >= 0 && slash < colon) {
		return
	}
	host = url[:colon]
	if j := strings.last_index_byte(host, '@'); j >= 0 {
		user = host[:j]
		host = host[j + 1:]
	}
	return
}

// ssh_host_of is the host a git remote is reached on over SSH, or "" when
// it is not SSH.
ssh_host_of :: proc(remote_url: string) -> string {
	_, host, _ := ssh_target_of(remote_url)
	return host
}

// key_line announces the next touch for what over the remote and waits for
// Enter. The check asks for the connection git itself makes (the URL's user
// and port), since the master is looked up by those. While the master of the
// last touch still holds, no touch comes, and it says nothing. A remote that
// is not SSH needs no key. The line names the bare host.
key_line :: proc(r: ^Runner, what, remote_url: string) {
	user, host, port := ssh_target_of(remote_url)
	if host == "" {
		return
	}
	argv := make([dynamic]string, context.temp_allocator)
	append(&argv, "ssh", "-O", "check")
	if port != "" {
		append(&argv, "-p", port)
	}
	append(&argv, fmt.tprintf("%s@%s", user, host) if user != "" else host)
	if _, held := step_run(r, "check the SSH master", {argv = argv[:]}); held {
		return
	}
	_, _ = prompt(r, fmt.tprintf("Next: %s on %s. Press Enter, then touch the key when it blinks: ", what, host), key_note(what))
}

// key_note is the notification of a key line.
key_note :: proc(what: string) -> string {
	return fmt.tprintf("%s, press Enter, then touch the key", what)
}
