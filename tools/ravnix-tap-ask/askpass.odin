// The askpass mode: ssh-agent's SSH_ASKPASS for a key loaded with ssh-add -c.
// Before each signature by such a key, ssh-agent runs SSH_ASKPASS with its
// prompt ("Allow use of key COMMENT?\nKey fingerprint FP.") as the one
// argument and SSH_ASKPASS_PROMPT=confirm, and signs only when it exits 0
// with nothing or "yes" on standard output. This mode prints nothing there,
// so its exit status alone decides: 0 on Allow, 1 on everything else
// (README.md).
package ravnix_tap_ask

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:strings"
import "core:sys/linux"
import "core:time"
import "core:unicode/utf8"

// The longest prompt the popup shows, in bytes and in lines. ssh-agent's own
// prompt is two lines and well under 200 bytes with a label of 60; a longer
// one gets no popup, as a cut could hide the fingerprint.
MAX_PROMPT :: 400
MAX_PROMPT_LINES :: 6

// What ssh-agent sets SSH_ASKPASS_PROMPT to for a yes-or-no question. It
// sets "none" for a notice that it kills when the signature is done, and
// nothing for a passphrase.
CONFIRM_HINT :: "confirm"

// A prompt that starts with PASSWORD_PROMPT is a password key's
// (password.odin): its popup asks for the password, after the same checks.
//
// prepare_askpass reads what the popup needs, or why there is none, for
// args (the arguments after "askpass") and hint (SSH_ASKPASS_PROMPT). The
// user is cfg.uid's; its session and lock screen are found as the sudo mode
// finds them, in the system and not in this process's environment, which the
// agent may have got before the session's variables were imported.
prepare_askpass :: proc(cfg: Config, args: []string, hint: string, allocator: runtime.Allocator) -> (req: Request) {
	context.allocator = allocator
	if hint != CONFIRM_HINT {
		req.skip = .Not_Confirm
		return
	}
	if len(args) != 1 {
		req.skip = .Bad_Prompt
		return
	}
	req.prompt, req.skip = prompt_lines(args[0], allocator)
	if req.skip != .None {
		return
	}
	req.password = is_password_prompt(args[0])
	ok: bool
	req.uid = cfg.uid
	req.user, req.gid, req.home, ok = lookup_uid(cfg, cfg.uid)
	if !ok {
		req.skip = .No_User
		return
	}
	if is_locked(cfg, req.uid) {
		req.skip = .Locked
		return
	}
	req.runtime_dir = system_path(cfg, allocator, "run", "user", fmt.aprint(req.uid))
	req.wayland, ok = wayland_of(cfg, req.uid, req.runtime_dir)
	if !ok {
		req.skip = .No_Session
		return
	}
	if req.password {
		req.skip = prepare_password(cfg, req, allocator)
	}
	return
}

// prompt_lines splits ssh-agent's prompt into the lines the popup shows, or
// says why it cannot show it whole: longer than MAX_PROMPT bytes or
// MAX_PROMPT_LINES lines, empty, or not UTF-8, whose bytes the popup could
// only replace. A trailing newline goes. Each line is made safe as the sudo
// mode's command is: a control or format character is a "?".
prompt_lines :: proc(prompt: string, allocator: runtime.Allocator) -> (lines: []string, skip: Skip) {
	if len(prompt) > MAX_PROMPT {
		return nil, .Too_Long
	}
	text := strings.trim_right(prompt, "\n")
	if !utf8.valid_string(text) || strings.trim_space(text) == "" {
		return nil, .Bad_Prompt
	}
	parts := strings.split(text, "\n", allocator)
	if len(parts) > MAX_PROMPT_LINES {
		return nil, .Too_Long
	}
	for &p in parts {
		p = sanitize(p, -1, allocator)
	}
	return parts, .None
}

// lookup_uid finds uid in /etc/passwd: its name, gid and home.
lookup_uid :: proc(cfg: Config, uid: int) -> (name: string, gid: int, home: string, ok: bool) {
	if uid < 0 {
		return
	}
	for line in passwd_lines(cfg) {
		entry, u, g, h, valid := passwd_entry(line)
		if valid && u == uid && is_user_name(entry) {
			return entry, g, h, true
		}
	}
	return
}

// is_user_name refuses a name that would be odd in USER and LOGNAME.
is_user_name :: proc(name: string) -> bool {
	return name != "" && !strings.contains_any(name, "=\n\x00")
}

// askpass_message is the popup's text. ssh-agent's lines are indented under
// the popup's own, which start at the margin. The indent holds for the first
// row of each line only: fuzzel's --mesg-mode=wrap continues a long line at
// the margin, not under its indent, so a comment long enough to wrap can put
// a row of its own at the margin. What is left against that is the limits
// prompt_lines sets (400 bytes, 6 lines, a control character made ?) and that
// the popup's own lines come first.
askpass_message :: proc(req: Request, allocator: runtime.Allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, "ssh-agent asks for a signature\n\n")
	for line in req.prompt {
		strings.write_string(&b, "  ")
		strings.write_string(&b, line)
		strings.write_byte(&b, '\n')
	}
	fmt.sbprintf(&b, "\nAllow, then touch the key. Deny, Esc or %d s: no signature.", int(TIMEOUT / time.Second))
	return strings.to_string(b)
}

// askpass_command runs fuzzel as the agent runs, as the user: no setpriv,
// which cannot clear the groups without root. --mesg-mode=wrap keeps a long
// line whole even where the user's config says expand.
askpass_command :: proc(cfg: Config, req: Request, allocator: runtime.Allocator) -> []string {
	flags := FUZZEL_FLAGS
	out := make([dynamic]string, 0, len(flags) + 3, allocator)
	append(&out, cfg.fuzzel)
	append(&out, ..flags[:])
	append(&out, "--mesg-mode=wrap")
	append(&out, fmt.aprintf("--mesg=%s", askpass_message(req, allocator), allocator = allocator))
	return out[:]
}

// askpass is the whole askpass run: prepare, then the popup unless there is
// a reason to skip it.
askpass :: proc(cfg: Config, args: []string, hint: string, allocator: runtime.Allocator) -> (d: Decision) {
	req := prepare_askpass(cfg, args, hint, allocator)
	d.skip = req.skip
	if d.skip != .None {
		d.answer = .Deny
		return
	}
	if req.password {
		return password_askpass(cfg, req, allocator)
	}
	res := run_popup(askpass_command(cfg, req, allocator), popup_env(cfg, req, allocator), ENTRIES, cfg.timeout, allocator)
	d.answer = answer_of(res, cfg.min_read)
	return
}

// run_askpass is the command `ravnix-tap-ask askpass [PROMPT]`, for the
// arguments after "askpass" and SSH_ASKPASS_PROMPT. Exit 0 only on Allow;
// anything else, bad usage too, is 1, which ssh-agent takes as a refusal.
// Why it refused goes to standard error, which is the agent's journal.
run_askpass :: proc(args: []string, hint: string) -> int {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		return 1
	}
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	cfg := default_config()
	cfg.uid = int(linux.getuid())
	d := askpass(cfg, args, hint, context.allocator)
	if allowed(d) {
		return 0
	}
	if d.skip != .None {
		fmt.eprintfln("ravnix-tap-ask askpass: no signature, no popup: %v", d.skip)
	} else {
		fmt.eprintfln("ravnix-tap-ask askpass: no signature: %v", d.answer)
	}
	return 1
}
