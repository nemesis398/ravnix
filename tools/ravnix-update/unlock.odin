// The vault before a signature. The signing key comes from the SSH agent of
// rbw, and a locked vault refuses the signature of git, since its pinentry
// only asks under an rbw command (modules/common/rbw.nix). So before each
// signed commit the tool looks for the key and runs the unlock itself.
package ravnix_update

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

UNLOCK_LINE :: "Next: unlock the vault for the signature. Press Enter, then type the master password: "

// unlock_to_sign is whether the next commit in dir can be signed. When the
// SSH agent does not hold the signing key, the unlock command runs on the
// terminal. A key that stays missing is a stop at step, which first takes
// back files, the ones that the tool wrote for that commit; then it is false.
unlock_to_sign :: proc(r: ^Runner, step: Step, dir: string, files: ..string) -> bool {
	key := agent_key(r, dir)
	if key == "" {
		return true
	}
	res, held := agent_holds(r, dir, key)
	if !held && len(r.cfg.unlock_command) > 0 {
		if _, got := prompt(r, UNLOCK_LINE, "unlock the vault for the signature"); got {
			// Not step_run: rbw asks only when its standard input is the
			// terminal, and hrun gives a pipe.
			cmd := Cmd{argv = r.cfg.unlock_command, dir = dir, may_ask = true}
			log_line(r, fmt.tprintf("$ %s  (unlock the vault, in %s)\n", strings.join(cmd.argv, " ", context.temp_allocator), dir))
			log_line(r, fmt.tprintf("-> exit %d\n", interactive(r.hooks, cmd)))
			res, held = agent_holds(r, dir, key)
		}
	}
	if !held {
		stop_taking_back(r, step, "the signing key is not in the SSH agent; run ai-unlock", res, dir, ..files)
	}
	return held
}

// agent_key is the public key that git in dir signs with through the SSH
// agent, or "" when there is nothing to look for: no signing, not over SSH,
// no key named, or a private key file, which ssh-keygen reads itself.
agent_key :: proc(r: ^Runner, dir: string) -> string {
	if config_of(r, dir, "--type=bool", "--get", "commit.gpgsign") != "true" || config_of(r, dir, "--get", "gpg.format") != "ssh" {
		return ""
	}
	// --type=path expands a leading ~ and leaves a literal key as it is.
	key := config_of(r, dir, "--type=path", "--get", "user.signingkey")
	if strings.has_prefix(key, "key::") {
		return public_key(key[len("key::"):])
	}
	if literal := public_key(key); literal != "" || key == "" {
		return literal
	}
	path := key
	if !filepath.is_abs(path) {
		path = strings.concatenate({dir, "/", path}, context.temp_allocator)
	}
	// A file that cannot be read is for git to complain about.
	data, err := os.read_entire_file(path, context.temp_allocator)
	return public_key(string(data)) if err == nil else ""
}

// config_of is one value of git's config in dir, or "" when it has none.
config_of :: proc(r: ^Runner, dir: string, args: ..string) -> string {
	argv := make([dynamic]string, context.temp_allocator)
	append(&argv, "config")
	append(&argv, ..args)
	res, ok := step_run(r, "read the signing setup", git(dir, ..argv[:]))
	return strings.trim_space(string(res.stdout)) if ok else ""
}

// public_key is the type and the data of a public key line, without the
// comment, or "" when line is none.
public_key :: proc(line: string) -> string {
	fields := strings.fields(line, context.temp_allocator)
	if len(fields) < 2 {
		return ""
	}
	for prefix in ([]string{"ssh-", "ecdsa-", "sk-"}) {
		if strings.has_prefix(fields[0], prefix) {
			return strings.concatenate({fields[0], " ", fields[1]}, context.temp_allocator)
		}
	}
	return ""
}

// agent_holds is whether ssh-add lists key; res is what it said.
agent_holds :: proc(r: ^Runner, dir, key: string) -> (res: Run_Result, held: bool) {
	ok: bool
	res, ok = step_run(r, "look for the signing key", program_in(dir, "ssh-add", "-L"))
	rest := string(res.stdout)
	for line in strings.split_lines_iterator(&rest) {
		if ok && public_key(line) == key {
			return res, true
		}
	}
	return res, false
}
