// The stand-in programs: the test binary itself, started through a link in
// the fixture's directory.
//
// "commit" appends its arguments to commit-log, one per line, ending each
// call with "--". Marker files in the fixture directory make it fail, print to
// both streams, check its environment or read its standard input, or write into
// the file that commit-edit names, as someone who works on it meanwhile.
// commit-refuse holds a text, and a call with it in an argument fails.
// With commit-git it commits as vault-commit does, and fails when git does.
//
// "rbw", "notify" and "curl" are the programs of the digest (fake_rbw,
// fake_notify, fake_curl), "qmd" and "check" those of the search (fake_qmd,
// fake_check).
package ravnix_wiki_tests

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:sys/posix"
import "core:time"
import wiki ".."

@(init)
fake_commit :: proc "contextless" () {
	context = runtime.default_context()
	data, err := os.read_entire_file("/proc/self/cmdline", context.allocator)
	if err != nil {
		return
	}
	args := strings.split(strings.trim_right(string(data), "\x00"), "\x00", context.allocator)
	if len(args) == 0 {
		return
	}
	slash := strings.last_index_byte(args[0], '/')
	base := args[0][slash + 1:]
	dir := args[0][:max(slash, 0)]
	switch base {
	case "commit":
	case "rbw":
		fake_rbw(dir, args[1:])
	case "notify":
		fake_notify(dir, args[1:])
	case "curl":
		fake_curl(dir, args)
	case "qmd":
		fake_qmd(dir, args[1:])
	case "check":
		fake_check(dir)
	case:
		return
	}

	log_path := strings.concatenate({dir, "/commit-log"}, context.allocator)
	old, _ := os.read_entire_file(log_path, context.allocator)
	b := strings.builder_make(context.allocator)
	strings.write_string(&b, string(old))
	for a in args[1:] {
		strings.write_string(&b, a)
		strings.write_byte(&b, '\n')
	}
	strings.write_string(&b, "--\n")
	_ = os.write_entire_file(log_path, strings.to_string(b))

	if path, edits := text_in(dir, "commit-edit"); edits {
		_ = os.write_entire_file(path, "Half a no")
	}
	if text, refuses := text_in(dir, "commit-refuse"); refuses {
		for a in args[1:] {
			if strings.contains(a, text) {
				os.exit(1)
			}
		}
	}
	if _, uses_git := text_in(dir, "commit-git"); uses_git {
		os.exit(0 if git_commits(dir, args[1], args[2:]) else 1)
	}
	if os.exists(strings.concatenate({dir, "/commit-output"}, context.allocator)) {
		_, _ = os.write(os.stdout, transmute([]u8)string("commit stdout\n"))
		_, _ = os.write(os.stderr, transmute([]u8)string("commit stderr\n"))
	}
	if os.exists(strings.concatenate({dir, "/commit-check-env"}, context.allocator)) {
		v := os.get_env("RAVNIX_WIKI_TEST_ENV", context.allocator)
		_ = os.write_entire_file(strings.concatenate({dir, "/commit-env"}, context.allocator), v)
	}
	if os.exists(strings.concatenate({dir, "/commit-check-stdin"}, context.allocator)) {
		buf: [64]u8
		n, _ := os.read(os.stdin, buf[:])
		_ = os.write_entire_file(
			strings.concatenate({dir, "/commit-stdin"}, context.allocator),
			fmt.tprintf("%d", n),
		)
	}
	if os.exists(strings.concatenate({dir, "/commit-kill"}, context.allocator)) {
		_ = linux.kill(linux.getpid(), .SIGKILL)
	}
	if os.exists(strings.concatenate({dir, "/commit-fail"}, context.allocator)) {
		_, _ = os.write(os.stderr, transmute([]u8)string("commit failed by stand-in\n"))
		os.exit(1)
	}
	os.exit(0)
}

// git_commits stages the paths and commits them, in two calls of git, so a
// refused commit leaves them staged.
git_commits :: proc(dir, message: string, paths: []string) -> bool {
	for words in ([][]string{{"add", "-A", "--"}, {"commit", "-q", "-m", message, "--"}}) {
		command := make([dynamic]string, context.allocator)
		append(&command, wiki.GIT, "--literal-pathspecs", "-C", in_dir(dir, "vault"))
		append(&command, "-c", "user.name=Alice", "-c", "user.email=alice@example.org", "-c", "commit.gpgSign=false")
		append(&command, ..words)
		append(&command, ..paths)
		process, err := os.process_start({command = command[:]})
		if err != nil {
			return false
		}
		state, werr := os.process_wait(process)
		if werr != nil || !state.success {
			return false
		}
	}
	return true
}

in_dir :: proc(dir, name: string) -> string {
	return strings.concatenate({dir, "/", name}, context.allocator)
}

text_in :: proc(dir, name: string) -> (text: string, there: bool) {
	data, err := os.read_entire_file(in_dir(dir, name), context.allocator)
	return string(data), err == nil
}

add_to :: proc(dir, name, text: string) {
	old, _ := text_in(dir, name)
	_ = os.write_entire_file(in_dir(dir, name), strings.concatenate({old, text}, context.allocator))
}

// fake_rbw is a vault client. It notes its calls in rbw-log. The files
// rbw-locked, rbw-missing and rbw-slow make it locked, without the item, and
// silent; rbw-password is what it prints instead of KEY.
fake_rbw :: proc(dir: string, args: []string) {
	add_to(dir, "rbw-log", strings.concatenate({strings.join(args, " ", context.allocator), "\n"}, context.allocator))
	if _, slow := text_in(dir, "rbw-slow"); slow {
		time.sleep(20 * time.Second)
	}
	if len(args) == 1 && args[0] == "unlocked" {
		_, locked := text_in(dir, "rbw-locked")
		os.exit(1 if locked else 0)
	}
	if len(args) != 3 || args[0] != "get" || args[1] != "--" {
		os.exit(2)
	}
	if _, missing := text_in(dir, "rbw-missing"); missing {
		_, _ = os.write(os.stderr, transmute([]u8)string("rbw get: no entry found\n"))
		os.exit(1)
	}
	password, given := text_in(dir, "rbw-password")
	_, _ = os.write(os.stdout, transmute([]u8)(password if given else string(KEY + "\n")))
	os.exit(0)
}

// fake_notify notes its arguments in notify-args and adds its standard input
// to notify-posts, and exits with the number in notify-exit.
fake_notify :: proc(dir: string, args: []string) {
	add_to(dir, "notify-args", strings.concatenate({strings.join(args, "|", context.allocator), "\n"}, context.allocator))
	input, _ := os.read_entire_file(os.stdin, context.allocator)
	add_to(dir, "notify-posts", strings.concatenate({string(input), "--\n"}, context.allocator))
	if code, given := text_in(dir, "notify-exit"); given {
		_, _ = os.write(os.stderr, transmute([]u8)string("ravnix-notify: not this time\n"))
		n := 0
		for c in code {
			n = 10 * n + int(c - '0')
		}
		os.exit(n)
	}
	os.exit(0)
}

// fake_curl notes its command line and its environment, which are no place
// for a key, and becomes the real curl.
fake_curl :: proc(dir: string, args: []string) {
	add_to(dir, "curl-args", strings.concatenate({strings.join(args, " ", context.allocator), "\n"}, context.allocator))
	environment, _ := os.read_entire_file("/proc/self/environ", context.allocator)
	_ = os.write_entire_file(in_dir(dir, "curl-env"), environment)
	argv := make([]cstring, len(args) + 1, context.allocator)
	for a, i in args {
		argv[i] = strings.clone_to_cstring(a, context.allocator)
	}
	_ = posix.execvp(strings.clone_to_cstring(wiki.CURL, context.allocator), raw_data(argv))
	os.exit(127)
}

// fake_qmd notes its arguments in qmd-log, one per line, ending each call with
// "--". For the command C it prints the file qmd-C-out, and fails with
// the text of qmd-C-fail when that is there. With qmd-C-refuses it fails as long
// as its configuration holds the text of that file.
fake_qmd :: proc(dir: string, args: []string) {
	b := strings.builder_make(context.allocator)
	for a in args {
		strings.write_string(&b, a)
		strings.write_byte(&b, '\n')
	}
	strings.write_string(&b, "--\n")
	add_to(dir, "qmd-log", strings.to_string(b))
	command := args[0] if len(args) > 0 else "none"
	out, _ := text_in(dir, strings.concatenate({"qmd-", command, "-out"}, context.allocator))
	_, _ = os.write(os.stdout, transmute([]u8)out)
	if refused, refuses := text_in(dir, strings.concatenate({"qmd-", command, "-refuses"}, context.allocator)); refuses {
		config, _ := text_in(dir, "home/.config/qmd/index.yml")
		if strings.contains(config, refused) {
			_, _ = os.write(os.stderr, transmute([]u8)string("error: Failed to parse index.yml: bad indent\nat line 4\n"))
			os.exit(1)
		}
	}
	if said, fails := text_in(dir, strings.concatenate({"qmd-", command, "-fail"}, context.allocator)); fails {
		_, _ = os.write(os.stderr, transmute([]u8)said)
		os.exit(1)
	}
	os.exit(0)
}

// fake_check is the vault's own check. It notes each call in check-log,
// prints check-out and, as an error, check-err, and fails when check-fail is there.
fake_check :: proc(dir: string) {
	add_to(dir, "check-log", "checked\n")
	out, _ := text_in(dir, "check-out")
	_, _ = os.write(os.stdout, transmute([]u8)out)
	said, _ := text_in(dir, "check-err")
	_, _ = os.write(os.stderr, transmute([]u8)said)
	_, fails := text_in(dir, "check-fail")
	os.exit(1 if fails else 0)
}
