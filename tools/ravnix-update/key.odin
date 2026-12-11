// The key lines: before a fetch, push or nix command that goes over SSH
// the tool says what comes and waits for Enter, so a touch of the security
// key always answers a line on the screen.
package ravnix_update

import "core:fmt"
import "core:strings"

// ssh_host_of is the host a git remote is reached on over SSH, or "" when
// it is not SSH (https, file, a path) and needs no key.
ssh_host_of :: proc(remote_url: string) -> string {
	url := strings.trim_space(remote_url)
	if i := strings.index(url, "://"); i >= 0 {
		scheme := url[:i]
		if scheme != "ssh" && scheme != "git+ssh" && scheme != "ssh+git" {
			return ""
		}
		authority := url[i + 3:]
		if j := strings.index_byte(authority, '/'); j >= 0 {
			authority = authority[:j]
		}
		if j := strings.last_index_byte(authority, '@'); j >= 0 {
			authority = authority[j + 1:]
		}
		if strings.has_prefix(authority, "[") {
			if j := strings.index_byte(authority, ']'); j >= 0 {
				return authority[1:j]
			}
		}
		if j := strings.index_byte(authority, ':'); j >= 0 {
			authority = authority[:j]
		}
		return authority
	}
	// git's scp form, [user@]host:path, has its colon before any slash.
	colon := strings.index_byte(url, ':')
	slash := strings.index_byte(url, '/')
	if colon <= 0 || (slash >= 0 && slash < colon) {
		return ""
	}
	host := url[:colon]
	if j := strings.last_index_byte(host, '@'); j >= 0 {
		host = host[j + 1:]
	}
	return host
}

// key_line announces the next touch for what on host and waits for Enter.
// While the SSH master of the last touch still holds, no touch comes, and
// it says nothing. An empty host needs no key.
key_line :: proc(r: ^Runner, what, host: string) {
	if host == "" {
		return
	}
	if _, held := step_run(r, "check the SSH master", {argv = {"ssh", "-O", "check", host}}); held {
		return
	}
	hwrite(r.hooks, fmt.tprintf("Next: %s on %s, touch the key when it blinks ", what, host))
	_, _ = hread_line(r.hooks)
}
