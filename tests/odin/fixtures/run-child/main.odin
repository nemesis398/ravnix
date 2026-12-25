// Seven tools start their programs through runners that are copies of each other
// (tools/README.md: a tool is one directory). This program asks each of them
// the same two questions, so a fault that was fixed in one is not left in
// another. The signal
// dispositions belong to the process, which is why this is no @(test)
// procedure: the test runner runs those in threads of one process.
package run_child_check

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:time"
import helper "../tools/ask"
import roll "../tools/claude-roll"
import notify "../tools/ravnix-notify"
import job "../tools/ravnix-restic-job"
import ask "../tools/ravnix-tap-ask"
import update "../tools/ravnix-update"
import wiki "../tools/ravnix-wiki"

Runner :: struct {
	name: string,
	run:  proc(command: []string) -> (exit_code: int, stdout: string),
}

RUNNERS := []Runner {
	{"ask", proc(command: []string) -> (int, string) {
		res := helper.run_child(command, nil, time.Minute, 4096)
		return res.exit_code, string(res.stdout)
	}},
	{"claude-roll", proc(command: []string) -> (int, string) {
		res := roll.run_child(command, nil, time.Minute, 4096)
		return res.exit_code, string(res.stdout)
	}},
	{"ravnix-notify", proc(command: []string) -> (int, string) {
		res := notify.run_child(command, nil, time.Minute, 4096)
		return res.exit_code, string(res.stdout)
	}},
	{"ravnix-restic-job", proc(command: []string) -> (int, string) {
		res := job.run_child(command, nil, time.Minute, 4096)
		return res.exit_code, string(res.stdout)
	}},
	{"ravnix-tap-ask", proc(command: []string) -> (int, string) {
		res := ask.run_popup(command, nil, "", time.Minute, context.allocator)
		return res.exit_code, string(res.stdout)
	}},
	{"ravnix-update", proc(command: []string) -> (int, string) {
		res := update.run_child(command, nil, time.Minute, 4096)
		return res.exit_code, string(res.stdout)
	}},
	{"ravnix-wiki", proc(command: []string) -> (int, string) {
		res := wiki.run_child(command, nil, time.Minute, 4096)
		return res.exit_code, string(res.stdout)
	}},
}

main :: proc() {
	sh := os.args[1]
	failed := false
	for r in RUNNERS {
		// A program inherits an ignored signal. With SIGPIPE ignored, one that
		// writes to a closed pipe goes on instead of ending.
		posix.signal(.SIGPIPE, auto_cast posix.SIG_DFL)
		code, out := r.run({sh, "-c", "while read -r key mask; do case $key in SigIgn:) echo $mask ;; esac; done </proc/self/status"})
		mask, ok := parse_hex(strings.trim_space(out))
		if code != 0 || !ok {
			fmt.printfln("%s: cannot tell what its child ignores: exit %d, %q", r.name, code, out)
			failed = true
		} else if mask & (1 << (uint(posix.Signal.SIGPIPE) - 1)) != 0 {
			fmt.printfln("%s: its child ignores SIGPIPE", r.name)
			failed = true
		}

		// A caller that ignores SIGCHLD leaves nothing to wait for, so nobody
		// knows how the child ended. That must not read as 0.
		posix.signal(.SIGCHLD, auto_cast posix.SIG_IGN)
		code, _ = r.run({sh, "-c", "exit 3"})
		posix.signal(.SIGCHLD, auto_cast posix.SIG_DFL)
		if code == 0 {
			fmt.printfln("%s: a child whose end nobody knows counts as a success", r.name)
			failed = true
		}
	}
	if failed {
		os.exit(1)
	}
	fmt.printfln("%d runners hold", len(RUNNERS))
}

parse_hex :: proc(text: string) -> (value: u64, ok: bool) {
	for c in text {
		switch c {
		case '0' ..= '9':
			value = value << 4 | u64(c - '0')
		case 'a' ..= 'f':
			value = value << 4 | u64(c - 'a' + 10)
		case:
			return 0, false
		}
	}
	return value, text != ""
}
