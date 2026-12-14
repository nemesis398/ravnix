// The questions. Input is read byte by byte, since what follows an answer may
// be for a program that this one starts.
package ravnix_rescue

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:sys/posix"

// ask prints the question and reads one line. It is not ok when the input
// ends before the line does, or the line is longer than any answer.
ask :: proc(env: Env, question: string) -> (answer: string, ok: bool) {
	fmt.fprint(env.out, question)
	answer, ok = read_line(env.stdin)
	if !ok {
		fmt.fprintln(env.out)
	}
	return strings.trim_space(answer), ok
}

ask_yes :: proc(env: Env, question: string) -> bool {
	answer, _ := ask(env, question)
	return answer == "y" || answer == "yes" || answer == "Y"
}

// ask_secret is ask with nothing typed shown on a terminal, and the answer as
// it was typed. An empty answer is not ok.
ask_secret :: proc(env: Env, question: string) -> (answer: string, ok: bool) {
	fmt.fprint(env.out, question)
	fd := posix.FD(os.fd(env.stdin)) if env.stdin != nil else -1
	before: posix.termios
	terminal := posix.tcgetattr(fd, &before) == .OK
	if terminal {
		quiet := before
		quiet.c_lflag -= {.ECHO}
		quiet.c_lflag += {.ECHONL}
		if posix.tcsetattr(fd, .TCSANOW, &quiet) != .OK {
			fmt.fprintln(env.out)
			say(env, "the terminal would show the password")
			return
		}
	}
	answer, ok = read_line(env.stdin)
	if terminal {
		posix.tcsetattr(fd, .TCSANOW, &before)
	} else {
		fmt.fprintln(env.out)
	}
	return answer, ok && answer != ""
}

read_line :: proc(f: ^os.File) -> (line: string, ok: bool) {
	if f == nil {
		return
	}
	buf := make([]u8, 1024)
	n := 0
	for n < len(buf) {
		got, e := linux.read(linux.Fd(os.fd(f)), buf[n:n + 1])
		// A Ctrl-C that did not end this program, as after a restore
		// (catch_interrupt), is EINTR: there is no answer then either.
		if e != .NONE || got == 0 {
			return
		}
		if buf[n] == '\n' {
			return string(buf[:n]), true
		}
		n += 1
	}
	return
}
