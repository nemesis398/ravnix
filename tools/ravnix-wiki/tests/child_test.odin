// run_child and the programs that outlive the child it started: a daemon keeps
// the pipes, and may write into them without end.
package ravnix_wiki_tests

import "core:os"
import "core:testing"
import "core:time"
import wiki ".."

@(test)
a_daemon_that_keeps_the_pipes_holds_nothing_up :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	start := time.tick_now()
	res := wiki.run_child({"/bin/sh", "-c", "sleep 8 & echo up; echo well >&2; exit 3"}, nil, time.Minute, 1000)
	took := time.tick_since(start)
	testing.expectf(t, took < 5 * time.Second, "it returned after %v", took)
	testing.expect(t, !res.timed_out && !res.too_much && res.start_error == "", "the child did well")
	testing.expect_value(t, res.exit_code, 3)
	testing.expect_value(t, string(res.stdout), "up\n")
	testing.expect_value(t, string(res.stderr), "well\n")
}

// Whether the daemons are fast enough to fill the pipe while it is drained is
// a race, so this says only what holds either way. a_drain_has_limits has the
// rest.
@(test)
a_daemon_that_writes_without_end_is_cut_off :: proc(t: ^testing.T) {
	MOST :: 4_000_000
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	script :: `x=$(printf '%060000d' 0); for i in 1 2 3 4; do while :; do printf %s "$x"; done & done; exit 0`
	start := time.tick_now()
	res := wiki.run_child({"/bin/sh", "-c", script}, nil, 20 * time.Second, MOST)
	took := time.tick_since(start)
	testing.expectf(t, took < 15 * time.Second, "it returned after %v", took)
	testing.expectf(t, len(res.stdout) <= MOST + wiki.CHUNK, "it took %d bytes", len(res.stdout))
	testing.expect_value(t, res.too_much, len(res.stdout) > MOST)
	testing.expect(t, !res.timed_out, "there was time")
}

@(test)
a_drain_has_limits :: proc(t: ^testing.T) {
	// It is always ready and has no end.
	zero, err := os.open("/dev/zero")
	if !testing.expect_value(t, err, nil) {
		return
	}
	defer os.close(zero)
	out: [dynamic]byte
	defer delete(out)
	buf: [wiki.CHUNK]byte
	later := time.tick_add(time.tick_now(), time.Minute)
	testing.expect(t, wiki.drain(&zero, &out, buf[:], 10_000, later), "the limit is no deadline")
	testing.expectf(t, len(out) > 10_000 && len(out) <= 10_000 + wiki.CHUNK, "it took %d bytes", len(out))

	clear(&out)
	soon := time.tick_add(time.tick_now(), 5 * time.Millisecond)
	testing.expect(t, !wiki.drain(&zero, &out, buf[:], max(int), soon), "the deadline left something there")
}
