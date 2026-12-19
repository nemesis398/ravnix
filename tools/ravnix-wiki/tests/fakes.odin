// The stand-in commit program: the test binary itself, started through a
// link named "commit" in the fixture's directory. It appends its arguments
// to commit-log, one per line, ending each call with "--". Marker files in
// the fixture directory make it fail, print to both streams, check its
// environment or read its standard input.
package ravnix_wiki_tests

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"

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
	if base != "commit" {
		return
	}
	dir := args[0][:max(slash, 0)]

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
