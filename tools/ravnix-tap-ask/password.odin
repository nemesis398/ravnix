// The askpass mode's password: for a key whose comment starts with
// PASSWORD_PREFIX, the popup asks for the user's own password instead of
// Allow or Deny, and the agent signs only when the PAM service PAM_SERVICE
// takes it (README.md, "The password key"). The password comes from fuzzel's
// standard output, goes to PAM through its conversation and nowhere else,
// and is zeroed once the check is done. Three wrong ones in 60 s refuse
// every password prompt until the oldest of them is 60 s old.
package ravnix_tap_ask

import "base:runtime"
import "core:bytes"
import "core:c"
import "core:c/libc"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:time"

// The comment the loader gives a key of use "sudo-password", and the start
// of ssh-agent's prompt for it.
PASSWORD_PREFIX :: "ravnix-password: "
PASSWORD_PROMPT :: "Allow use of key " + PASSWORD_PREFIX

// The PAM service that checks it: pam_unix alone, as the user, through
// unix_chkpwd (modules/desktop/sudo-muninn-pam.nix).
PAM_SERVICE :: "ravnix-sudo-muninn"

// The longest answer that is taken for a password, in bytes.
MAX_PASSWORD :: 512

// How many wrong passwords in how many seconds stop the prompt, and the
// count's place in the user's runtime directory.
MAX_WRONG :: 3
WRONG_WINDOW :: 60
WRONG_DIR :: "ravnix-tap-ask"
WRONG_FILE :: "password-fails"
// The count holds MAX_WRONG lines of a few bytes; a bigger one is not ours.
MAX_WRONG_FILE :: 1024

// Password_Check says whether password is user's, by PAM's service.
Password_Check :: #type proc(service, user: string, password: []byte) -> bool

// Dump_Guard makes the process undumpable, and says whether it could.
Dump_Guard :: #type proc() -> bool

PR_SET_DUMPABLE :: 4

// forbid_core_dumps makes the process undumpable before it reads a password:
// no core dump with the password in it after a crash (systemd-coredump would
// keep one for coredumpctl), and no other process of the user can ptrace it
// or read its /proc/PID/mem while it holds the password. The core size
// limit goes to 0 as well, since a kernel with suid_dumpable 2 still dumps
// an undumpable process. fuzzel and unix_chkpwd inherit the limit.
forbid_core_dumps :: proc() -> bool {
	if linux.syscall(linux.SYS_prctl, PR_SET_DUMPABLE, 0, 0, 0, 0) < 0 {
		return false
	}
	none := linux.RLimit{}
	return linux.setrlimit(.CORE, &none) == .NONE
}

is_password_prompt :: proc(prompt: string) -> bool {
	return strings.has_prefix(prompt, PASSWORD_PROMPT)
}

// password_message is the password popup's text: ssh-agent's lines indented
// under the popup's own, as in askpass_message.
password_message :: proc(req: Request, allocator: runtime.Allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, "ssh-agent asks for your password\n\n")
	for line in req.prompt {
		strings.write_string(&b, "  ")
		strings.write_string(&b, line)
		strings.write_byte(&b, '\n')
	}
	fmt.sbprintf(
		&b,
		"\nThis key needs no security key: your password on this machine signs. %d wrong in %d s: no prompt for %d s. Esc or %d s: no signature.",
		MAX_WRONG,
		WRONG_WINDOW,
		WRONG_WINDOW,
		int(TIMEOUT / time.Second),
	)
	return strings.to_string(b)
}

// password_command runs fuzzel as askpass_command does, as a prompt for
// typed text that shows each character as *: no entries, no index, and it
// reads nothing on its standard input.
password_command :: proc(cfg: Config, req: Request, allocator: runtime.Allocator) -> []string {
	out := make([dynamic]string, 0, 8, allocator)
	append(
		&out,
		cfg.fuzzel,
		"--dmenu",
		"--password",
		"--prompt-only=password: ",
		"--layer=overlay",
		"--namespace=ravnix-tap-ask",
		"--mesg-mode=wrap",
		fmt.aprintf("--mesg=%s", password_message(req, allocator), allocator = allocator),
	)
	return out[:]
}

// password_of reads the popup's answer: .Allow with the typed bytes when
// they are a password to check, else why not. fuzzel prints the text and a
// newline; nothing, a second line, a NUL (which would cut what PAM gets), or
// more than MAX_PASSWORD bytes is no password.
password_of :: proc(res: Popup_Result, min_read: time.Duration) -> (answer: Answer, password: []byte) {
	switch {
	case res.start_failed, res.too_much:
		return .Failed, nil
	case res.timed_out:
		return .Timeout, nil
	case res.exit_code != 0:
		return (.Deny if res.exit_code == 1 && len(res.stdout) == 0 else .Failed), nil
	}
	out := res.stdout
	if len(out) > 0 && out[len(out) - 1] == '\n' {
		out = out[:len(out) - 1]
	}
	switch {
	case len(out) == 0:
		return .Deny, nil
	case len(out) > MAX_PASSWORD, bytes.index_byte(out, '\n') >= 0, bytes.index_byte(out, 0) >= 0:
		return .Failed, nil
	case res.elapsed < min_read:
		return .Too_Soon, nil
	}
	return .Allow, out
}

// password_askpass is the popup for a password key and the check. The count
// stays locked while PAM checks, and a wrong answer is counted before the
// check, so neither a second popup at once nor a kill during the check gets
// a try that is not counted. Before the popup, the process is made
// undumpable, or nothing is asked.
password_askpass :: proc(cfg: Config, req: Request, allocator: runtime.Allocator) -> (d: Decision) {
	if cfg.forbid_dumps == nil || !cfg.forbid_dumps() {
		d.skip, d.answer = .No_Dump_Guard, .Deny
		return
	}
	res := run_popup(password_command(cfg, req, allocator), popup_env(cfg, req, allocator), "", cfg.timeout, allocator)
	defer mem.zero_explicit(raw_data(res.storage), len(res.storage))
	password: []byte
	d.answer, password = password_of(res, cfg.min_read)
	if d.answer != .Allow {
		return
	}
	d.answer = .Deny
	fd, ok := open_wrong_count(req, allocator)
	if !ok {
		d.skip = .No_Wrong_Count
		return
	}
	defer linux.close(fd)
	now := time.time_to_unix(time.now())
	recent, valid := read_wrong_count(fd, now, allocator)
	switch {
	case !valid:
		d.skip = .No_Wrong_Count
		return
	case len(recent) >= MAX_WRONG:
		d.skip = .Too_Many_Wrong
		return
	}
	append(&recent, now)
	if !write_wrong_count(fd, recent[:], allocator) {
		d.skip = .No_Wrong_Count
		return
	}
	right := cfg.check_password(PAM_SERVICE, req.user, password)
	mem.zero_explicit(raw_data(res.storage), len(res.storage))
	if !right {
		d.answer = .Wrong
		return
	}
	// Right: the count starts over. Failing to clear it keeps a lock that
	// is too strict, never one too loose, so the answer stands.
	_ = linux.ftruncate(fd, 0)
	d.answer = .Allow
	return
}

// prepare_password is what a password key needs before its popup: the PAM
// service, and fewer than MAX_WRONG wrong answers in the window.
prepare_password :: proc(cfg: Config, req: Request, allocator: runtime.Allocator) -> Skip {
	info, err := os.stat(system_path(cfg, allocator, "etc", "pam.d", PAM_SERVICE), allocator)
	if err != nil || info.type != .Regular {
		return .No_Pam_Service
	}
	fd, ok := open_wrong_count(req, allocator)
	if !ok {
		return .No_Wrong_Count
	}
	defer linux.close(fd)
	recent, valid := read_wrong_count(fd, time.time_to_unix(time.now()), allocator)
	if !valid {
		return .No_Wrong_Count
	}
	if len(recent) >= MAX_WRONG {
		return .Too_Many_Wrong
	}
	return .None
}

// open_wrong_count opens RUNTIME_DIR/WRONG_DIR/WRONG_FILE, makes what is not
// there (0700 and 0600), and locks it. Both must be this process's user's,
// a directory and a regular file reached by no link, that no one else may
// read or write.
open_wrong_count :: proc(req: Request, allocator: runtime.Allocator) -> (fd: linux.Fd, ok: bool) {
	if req.runtime_dir == "" {
		return
	}
	dir := strings.clone_to_cstring(strings.concatenate({req.runtime_dir, "/", WRONG_DIR}, allocator), allocator)
	if err := linux.mkdir(dir, {.IRUSR, .IWUSR, .IXUSR}); err != .NONE && err != .EEXIST {
		return
	}
	dir_fd, err := linux.open(dir, {.DIRECTORY, .NOFOLLOW, .CLOEXEC})
	if err != .NONE {
		return
	}
	defer linux.close(dir_fd)
	if !private_to_me(dir_fd, true) {
		return
	}
	fd, err = linux.openat(dir_fd, WRONG_FILE, {.RDWR, .CREAT, .NOFOLLOW, .NONBLOCK, .CLOEXEC}, {.IRUSR, .IWUSR})
	if err != .NONE {
		return
	}
	if !private_to_me(fd, false) || linux.flock(fd, {.EX}) != .NONE {
		linux.close(fd)
		return
	}
	return fd, true
}

@(private = "file")
private_to_me :: proc(fd: linux.Fd, dir: bool) -> bool {
	st: linux.Stat
	if linux.fstat(fd, &st) != .NONE {
		return false
	}
	kind := linux.S_ISDIR(st.mode) if dir else linux.S_ISREG(st.mode)
	return kind && st.uid == linux.geteuid() && transmute(u32)st.mode & 0o077 == 0
}

// read_wrong_count reads the count, one Unix time in seconds per line, and
// keeps the times inside the window. One from the future counts: a clock
// that went back must not open the lock. Anything else in the file is not
// valid, which refuses.
read_wrong_count :: proc(fd: linux.Fd, now: i64, allocator: runtime.Allocator) -> (recent: [dynamic]i64, valid: bool) {
	recent = make([dynamic]i64, 0, MAX_WRONG + 1, allocator)
	buf: [MAX_WRONG_FILE + 1]byte
	size := 0
	for size < len(buf) {
		n, err := linux.pread(fd, buf[size:], i64(size))
		if err == .EINTR {
			continue
		}
		if err != .NONE {
			return
		}
		if n == 0 {
			break
		}
		size += n
	}
	if size > MAX_WRONG_FILE || (size > 0 && buf[size - 1] != '\n') {
		return
	}
	text := string(buf[:size])
	for line in strings.split_lines_iterator(&text) {
		if line == "" || line[0] < '0' || line[0] > '9' {
			return
		}
		at, ok := strconv.parse_i64_of_base(line, 10)
		if !ok {
			return
		}
		if at > now - WRONG_WINDOW {
			append(&recent, at)
		}
	}
	return recent, true
}

@(private = "file")
write_wrong_count :: proc(fd: linux.Fd, times: []i64, allocator: runtime.Allocator) -> bool {
	b := strings.builder_make(allocator)
	for at in times {
		fmt.sbprintf(&b, "%d\n", at)
	}
	text := b.buf[:]
	if linux.ftruncate(fd, 0) != .NONE {
		return false
	}
	n, err := linux.pwrite(fd, text, 0)
	return err == .NONE && n == len(text)
}

// The PAM of the system, through libpam (default.nix links it).
foreign import libpam "system:pam"

PAM_SUCCESS :: 0
PAM_BUF_ERR :: 5
PAM_CONV_ERR :: 19
PAM_PROMPT_ECHO_OFF :: 1
PAM_PROMPT_ECHO_ON :: 2
PAM_ERROR_MSG :: 3
PAM_TEXT_INFO :: 4
PAM_SILENT :: 0x8000
PAM_DISALLOW_NULL_AUTHTOK :: 0x0001
// More messages in one call than any module sends: refused.
PAM_MAX_MESSAGES :: 32

Pam_Handle :: distinct rawptr
Pam_Message :: struct {
	msg_style: c.int,
	msg:       cstring,
}
Pam_Response :: struct {
	resp:         [^]byte,
	resp_retcode: c.int,
}
Pam_Conv :: struct {
	conv:        proc "c" (num_msg: c.int, msg: [^]^Pam_Message, resp: ^[^]Pam_Response, appdata: rawptr) -> c.int,
	appdata_ptr: rawptr,
}

@(default_calling_convention = "c")
foreign libpam {
	pam_start :: proc(service, user: cstring, conv: ^Pam_Conv, pamh: ^Pam_Handle) -> c.int ---
	pam_authenticate :: proc(pamh: Pam_Handle, flags: c.int) -> c.int ---
	pam_acct_mgmt :: proc(pamh: Pam_Handle, flags: c.int) -> c.int ---
	pam_end :: proc(pamh: Pam_Handle, status: c.int) -> c.int ---
}

@(private = "file")
Conv_Data :: struct {
	password: []byte,
	given:    bool,
}

// conversation answers the one hidden prompt of pam_unix with the password,
// in memory of malloc's that PAM zeroes and frees. A second hidden prompt,
// any prompt that echoes, or a message of a style it does not know fails the
// conversation, and so the check.
@(private = "file")
conversation :: proc "c" (num_msg: c.int, msg: [^]^Pam_Message, resp: ^[^]Pam_Response, appdata: rawptr) -> c.int {
	if num_msg <= 0 || num_msg > PAM_MAX_MESSAGES || msg == nil || resp == nil || appdata == nil {
		return PAM_CONV_ERR
	}
	data := (^Conv_Data)(appdata)
	n := int(num_msg)
	out := ([^]Pam_Response)(libc.calloc(c.size_t(n), size_of(Pam_Response)))
	if out == nil {
		return PAM_BUF_ERR
	}
	failed := false
	for i in 0 ..< n {
		if msg[i] == nil {
			failed = true
			break
		}
		switch msg[i].msg_style {
		case PAM_PROMPT_ECHO_OFF:
			if data.given {
				failed = true
				break
			}
			p := ([^]byte)(libc.malloc(c.size_t(len(data.password) + 1)))
			if p == nil {
				failed = true
				break
			}
			mem.copy_non_overlapping(p, raw_data(data.password), len(data.password))
			p[len(data.password)] = 0
			out[i].resp = p
			data.given = true
		case PAM_ERROR_MSG, PAM_TEXT_INFO:
		case:
			failed = true
		}
		if failed {
			break
		}
	}
	if failed {
		for i in 0 ..< n {
			if out[i].resp != nil {
				mem.zero_explicit(out[i].resp, len(data.password))
				libc.free(out[i].resp)
			}
		}
		libc.free(out)
		return PAM_CONV_ERR
	}
	resp^ = out
	return PAM_SUCCESS
}

// pam_check_password is the check of the real system: service authenticates
// user with password and checks the account, silently and with no empty
// password. It holds only when PAM asked for the password and both said
// yes, so a service that lets anyone in without asking holds nothing.
pam_check_password :: proc(service, user: string, password: []byte) -> bool {
	if service == "" || user == "" || len(password) == 0 || bytes.index_byte(password, 0) >= 0 {
		return false
	}
	if strings.index_byte(service, 0) >= 0 || strings.index_byte(user, 0) >= 0 {
		return false
	}
	c_service := strings.clone_to_cstring(service)
	defer delete(c_service)
	c_user := strings.clone_to_cstring(user)
	defer delete(c_user)
	data := Conv_Data {
		password = password,
	}
	conv := Pam_Conv{conversation, &data}
	handle: Pam_Handle
	status := pam_start(c_service, c_user, &conv, &handle)
	if status != PAM_SUCCESS {
		if handle != nil {
			pam_end(handle, status)
		}
		return false
	}
	status = pam_authenticate(handle, PAM_SILENT | PAM_DISALLOW_NULL_AUTHTOK)
	if status == PAM_SUCCESS {
		status = pam_acct_mgmt(handle, PAM_SILENT | PAM_DISALLOW_NULL_AUTHTOK)
	}
	pam_end(handle, status)
	return status == PAM_SUCCESS && data.given
}
