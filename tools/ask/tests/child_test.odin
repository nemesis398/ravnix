// run_child: what the copies of it in the other tools do not have.
package ask_tests

import "core:strings"
import "core:testing"
import "core:time"
import ask ".."

@(test)
a_daemon_that_keeps_the_pipes_holds_nothing_up :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	start := time.tick_now()
	res := ask.run_child({"/bin/sh", "-c", "sleep 8 & echo up; echo well >&2; exit 3"}, nil, time.Minute, 1000)
	testing.expect(t, time.tick_since(start) < 5 * time.Second)
	testing.expect_value(t, res.exit_code, 3)
	testing.expect_value(t, string(res.stdout), "up\n")
	testing.expect_value(t, string(res.stderr), "well\n")
}

@(test)
output_is_passed_on_as_it_comes :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	b: strings.Builder
	watch := ask.Watch {
		on_output = proc(data: rawptr, piece: []byte) {
			b := cast(^strings.Builder)data
			strings.write_bytes(b, piece)
			strings.write_byte(b, '|')
		},
		data = &b,
	}
	res := ask.run_child({"/bin/sh", "-c", "printf one; sleep 0.3; printf two"}, nil, time.Minute, 1000, watch)
	testing.expect_value(t, res.exit_code, 0)
	testing.expect_value(t, len(res.stdout), 0)
	testing.expect_value(t, strings.to_string(b), "one|two|")

	// What was passed on counts as printed.
	res = ask.run_child({"/bin/sh", "-c", "while :; do printf 0123456789; done"}, nil, 20 * time.Second, 10_000, watch)
	testing.expect(t, res.too_much && !res.timed_out)
}

@(test)
silence_and_a_stop_end_the_child :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	start := time.tick_now()
	res := ask.run_child({"/bin/sh", "-c", "for i in 1 2 3 4 5; do echo $i; sleep 0.2; done; exec sleep 8"}, nil, time.Minute, 1000, {silence = 600 * time.Millisecond})
	took := time.tick_since(start)
	testing.expect(t, res.timed_out)
	testing.expect_value(t, string(res.stdout), "1\n2\n3\n4\n5\n")
	testing.expectf(t, took < 5 * time.Second, "it took %v", took)

	stop := true
	res = ask.run_child({"/bin/sh", "-c", "exec sleep 8"}, nil, time.Minute, 1000, {stop = &stop})
	testing.expect(t, res.stopped && !res.timed_out)
}

// Ctrl+C reaches the child too, which may be gone before the stop is looked at.
@(test)
a_child_that_ends_with_the_stop_was_stopped :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	stop: bool
	watch := ask.Watch {
		on_output = proc(data: rawptr, piece: []byte) {
			if string(piece) == "a" {
				time.sleep(300 * time.Millisecond) // the child ends in this time
			} else {
				(cast(^bool)data)^ = true
			}
		},
		data = &stop,
		stop = &stop,
	}
	res := ask.run_child({"/bin/sh", "-c", "printf a; sleep 0.1; printf b; exit 1"}, nil, time.Minute, 4096, watch)
	testing.expect(t, res.stopped)
}
