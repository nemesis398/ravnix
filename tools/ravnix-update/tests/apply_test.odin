// Step 7: the question, and the apply commands on a yes.
package ravnix_update_tests

import "core:strings"
import "core:testing"
import ru ".."

@(rodata)
APPLY := [?]string{"update-huginn", "update-muninn --verbose"}

apply_env :: proc(t: ^testing.T) -> ^Env {
	e := env_make(t)
	e.r.cfg.apply_commands = APPLY[:]
	e.r.state.step = .Ask
	e.r.state.branch = ""
	return e
}

@(test)
apply_on_y :: proc(t: ^testing.T) {
	e := apply_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "y", "", "")
	testing.expect_value(t, ru.ask_and_apply(&e.r, "Inputs: none moved\n"), 0)
	expect_in_order(
		t,
		e.w,
		"Inputs: none moved",
		"Update the systems now? [y/N]",
		"Next: update-huginn. Press Enter to start it. It may ask for a password or a PIN, then touch the key when it blinks: ",
		"$ update-huginn",
		"Next: update-muninn --verbose. Press Enter to start it. It may ask for a password or a PIN, then touch the key when it blinks: ",
		"$ update-muninn --verbose",
	)
	testing.expect_value(t, count(e.w, "update-"), 2)
	testing.expect_value(t, len(e.w.lines), 0)
}

@(test)
no_apply_on_enter :: proc(t: ^testing.T) {
	e := apply_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "")
	testing.expect_value(t, ru.ask_and_apply(&e.r, ""), 0)
	testing.expect_value(t, len(e.w.calls), 0)
	testing.expect(t, strings.contains(output(e.w), "Update the systems now? [y/N]"))
	// No answer at all is a no too.
	testing.expect_value(t, ru.ask_and_apply(&e.r, ""), 0)
	testing.expect_value(t, len(e.w.calls), 0)
}

@(test)
apply_stops_at_first_failure :: proc(t: ^testing.T) {
	e := apply_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, "", "update-huginn", 2, "")
	append(&e.w.lines, "y", "", "n")
	testing.expect_value(t, ru.ask_and_apply(&e.r, ""), 1)
	testing.expect_value(t, count(e.w, "update-huginn"), 1)
	testing.expect_value(t, count(e.w, "update-muninn"), 0)
	testing.expect_value(t, count(e.w, "claude"), 0)
	out := output(e.w)
	testing.expect(t, strings.contains(out, "stopped at Ask: update-huginn fails (exit 2); update-muninn --verbose did not run"), out)
	testing.expect_value(t, e.r.state.step, ru.Step.Ask)
}
