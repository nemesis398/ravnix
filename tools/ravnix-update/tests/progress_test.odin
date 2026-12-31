// The live line, the tick that moves it, and the notifications.
package ravnix_update_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "core:unicode/utf8"
import ru ".."

NOTIFY :: "notify-send -a ravnix-update -t 0 -- ravnix-update "

// live_env is a run on a terminal of columns cells.
live_env :: proc(t: ^testing.T, columns: int) -> ^Env {
	e := env_make(t)
	e.w.columns = columns
	return e
}

// later moves the clock.
later :: proc(e: ^Env, d: time.Duration) {
	e.w.clock = time.time_add(e.w.clock, d)
}

@(test)
live_line_layout :: proc(t: ^testing.T) {
	got := ru.live_line(.Bump, "updating nixpkgs", 3 * time.Second, "", 80)
	want := strings.concatenate({"[2/7] Bump        updating nixpkgs", strings.repeat(" ", 42, context.temp_allocator), "3 s"}, context.temp_allocator)
	testing.expect_value(t, got, want)
	testing.expect_value(t, utf8.rune_count(got), 79)
}

@(test)
live_line_minutes_and_hint :: proc(t: ^testing.T) {
	got := ru.live_line(.Merge, "gate: pending", 780 * time.Second, "(last gate 14)", 80)
	testing.expect(t, strings.has_prefix(got, "[5/7] Merge       gate: pending  "), got)
	testing.expect(t, strings.has_suffix(got, " 13 min (last gate 14)"), got)
	testing.expect_value(t, utf8.rune_count(got), 79)
	// The edges of the units, and a clock that was set back.
	testing.expect(t, strings.has_suffix(ru.live_line(.Pin, "x", 59_900 * time.Millisecond, "", 80), " 59 s"))
	testing.expect(t, strings.has_suffix(ru.live_line(.Pin, "x", time.Minute, "", 80), " 1 min"))
	testing.expect(t, strings.has_suffix(ru.live_line(.Pin, "x", -time.Minute, "", 80), " 0 s"))
}

@(test)
live_line_is_cut_to_the_width :: proc(t: ^testing.T) {
	long := strings.repeat("prüfe Über", 10, context.temp_allocator)
	got := ru.live_line(.Baselines, long, 12 * time.Second, "", 40)
	testing.expect_value(t, utf8.rune_count(got), 39)
	testing.expect(t, strings.has_prefix(got, "[3/7] Baselines   prüfe"), got)
	testing.expect(t, strings.has_suffix(got, "…  12 s"), got)
	// A hint that would leave no room for the text goes first.
	got = ru.live_line(.Merge, long, 780 * time.Second, "(last gate 14)", 40)
	testing.expect(t, strings.has_prefix(got, "[5/7] Merge       prüfe"), got)
	testing.expect(t, strings.has_suffix(got, "…  13 min"), got)
	// However narrow, a line never reaches the last column.
	for columns in 1 ..= 60 {
		got = ru.live_line(.Merge, long, 780 * time.Second, "(last gate 14)", columns)
		testing.expectf(t, utf8.rune_count(got) <= columns - 1, "%d columns: %q", columns, got)
	}
	// A wide character takes two cells, and a newline or an escape in a text
	// must not move the cursor.
	got = ru.live_line(.Build, strings.repeat("漢", 60, context.temp_allocator), 0, "", 40)
	_, _, width := utf8.grapheme_count(got)
	testing.expect(t, width <= 39, got)
	got = ru.live_line(.Build, "one\ntwo\x1b[2J\tthree", 0, "", 80)
	testing.expect(t, strings.has_prefix(got, "[4/7] Build       one two [2J three "), got)
	// No width, no cut.
	got = ru.live_line(.Build, long, 0, "", 0)
	testing.expect(t, strings.contains(got, long), got)
	testing.expect(t, strings.has_suffix(got, "  0 s"), got)
}

@(test)
tick_redraws_in_place :: proc(t: ^testing.T) {
	e := live_env(t, 80)
	defer env_destroy(e)
	context.allocator = e.a
	ru.progress_begin(&e.r, .Build, "huginn: building")
	before := len(e.w.out)
	e.w.ticks = 3
	_, ok := ru.step_run(&e.r, "build huginn", {argv = {"nix", "build"}})
	testing.expect(t, ok)
	drawn := e.w.out[before:]
	testing.expect_value(t, len(drawn), 3)
	for s, i in drawn {
		testing.expect(t, strings.has_prefix(s, "\r[4/7] Build       huginn: building  "), s)
		testing.expect(t, !strings.contains(s, "\n"), s)
		testing.expect(t, strings.has_suffix(s, fmt.tprintf(" %d s\x1b[K", i + 1)), s)
	}
	// A window made narrower is right at the next tick.
	e.w.columns = 40
	ru.progress_tick(&e.r)
	testing.expect_value(t, utf8.rune_count(strings.trim_suffix(e.w.out[len(e.w.out) - 1], "\x1b[K")), 40)
	// A new text shows at once, with the time of the step.
	ru.progress_text(&e.r, "muninn: building")
	testing.expect(t, strings.has_prefix(e.w.out[len(e.w.out) - 1], "\r[4/7] Build       muninn: building"))
	testing.expect(t, strings.has_suffix(e.w.out[len(e.w.out) - 1], " 3 s\x1b[K"))
}

@(test)
progress_end_leaves_one_line :: proc(t: ^testing.T) {
	e := live_env(t, 80)
	defer env_destroy(e)
	context.allocator = e.a
	ru.progress_begin(&e.r, .Build, "huginn: building")
	later(e, 27 * time.Second)
	ru.progress_tick(&e.r)
	ru.progress_end(&e.r, "huginn and muninn build")
	out := output(e.w)
	testing.expect_value(t, strings.count(out, "\n"), 1)
	last := e.w.out[len(e.w.out) - 1]
	testing.expect(t, strings.has_prefix(last, "\r[4/7] Build       huginn and muninn build  "), last)
	testing.expect(t, strings.has_suffix(last, " 27 s\x1b[K\n"), last)
	// The step is over: nothing draws, and a text starts with no newline.
	n := len(e.w.out)
	ru.progress_tick(&e.r)
	ru.progress_text(&e.r, "late")
	ru.progress_end(&e.r, "twice")
	testing.expect_value(t, len(e.w.out), n)
	ru.say(&e.r, "text\n")
	testing.expect_value(t, output(e.w)[len(out):], "text\n")
}

@(test)
say_breaks_the_live_line :: proc(t: ^testing.T) {
	e := live_env(t, 80)
	defer env_destroy(e)
	context.allocator = e.a
	ru.progress_begin(&e.r, .Build, "huginn: building")
	// A text in the middle of a step, then the line goes on below it.
	ru.say(&e.r, "a note\n")
	testing.expect(t, strings.has_suffix(output(e.w), "\x1b[K\na note\n"))
	ru.progress_tick(&e.r)
	testing.expect(t, strings.has_prefix(e.w.out[len(e.w.out) - 1], "\r[4/7] Build"))
	// The stop: on a line of its own, and nothing is drawn from then on, not
	// by the notification nor by Claude nor by a late tick.
	later(e, time.Minute)
	e.w.ticks = 3
	append(&e.w.lines, "y", "n")
	testing.expect_value(t, ru.stop(&e.r, .Build, "huginn does not build", answer(e.w, 1, "", "boom\n")), 1)
	ru.progress_tick(&e.r)
	out := output(e.w)
	testing.expect(t, strings.contains(out, "\x1b[K\nravnix-update: stopped at Build: huginn does not build"), out)
	testing.expect(t, strings.has_suffix(out, "Start Claude Code to fix this? [Y/n] Go on with the update? [Y/n] "), out)
	testing.expect_value(t, count(e.w, "notify-send"), 1)
	testing.expect_value(t, count(e.w, "claude"), 1)
}

@(test)
a_prompt_at_the_end_of_input_keeps_its_line :: proc(t: ^testing.T) {
	e := live_env(t, 80)
	defer env_destroy(e)
	context.allocator = e.a
	// Nobody typed the newline that ends a prompt's line (Ctrl-D).
	ru.progress_begin(&e.r, .Preflight, "fetching ravnix")
	_, got := ru.prompt(&e.r, "Next: ", "note")
	testing.expect(t, !got)
	ru.progress_tick(&e.r)
	testing.expect(t, strings.contains(output(e.w), "Next: \n\r[1/7] Preflight"), output(e.w))
}

@(test)
no_terminal_writes_plain_lines :: proc(t: ^testing.T) {
	e := live_env(t, 0)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.ticks = 3
	ru.progress_begin(&e.r, .Build, "huginn: building")
	_, _ = ru.step_run(&e.r, "build huginn", {argv = {"nix", "build"}})
	ru.progress_text(&e.r, "muninn: building")
	ru.say(&e.r, "a note\n")
	ru.progress_end(&e.r, "huginn and muninn build")
	append(&e.w.lines, "n")
	_ = ru.stop(&e.r, .Merge, "no gate", {})
	out := output(e.w)
	testing.expect(t, !strings.contains(out, "\r"), out)
	testing.expect(t, !strings.contains(out, "\x1b"), out)
	testing.expect_value(t, len(e.w.out), 5)
	testing.expect(t, strings.has_prefix(e.w.out[0], "[4/7] Build       huginn: building  ") && strings.has_suffix(e.w.out[0], " 0 s\n"), e.w.out[0])
	testing.expect_value(t, e.w.out[1], "a note\n")
	testing.expect(t, strings.has_prefix(e.w.out[2], "[4/7] Build       huginn and muninn build  ") && strings.has_suffix(e.w.out[2], " 3 s\n"), e.w.out[2])
}

@(test)
notification_after_thirty_seconds :: proc(t: ^testing.T) {
	e := live_env(t, 0)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "a", "b", "c")
	later(e, 29 * time.Second)
	answered, got := ru.prompt(&e.r, "One? ", "first")
	testing.expect(t, got)
	testing.expect_value(t, answered, "a")
	testing.expect_value(t, len(e.w.calls), 0)
	// The answer counts from when it came.
	later(e, 29 * time.Second)
	_, _ = ru.prompt(&e.r, "Two? ", "second")
	testing.expect_value(t, len(e.w.calls), 0)
	later(e, 30 * time.Second)
	_, _ = ru.prompt(&e.r, "Three? ", "third")
	testing.expect_value(t, len(e.w.calls), 1)
	testing.expect_value(t, e.w.calls[0], NOTIFY + "third")
	testing.expect_value(t, e.w.timeouts[0], 5 * time.Second)
	// The question is on the screen before the notification calls to it.
	expect_in_order(t, e.w, "Three? ", "$ notify-send")
}

@(test)
notification_at_each_kind_of_prompt :: proc(t: ^testing.T) {
	e := live_env(t, 0)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.answers["ssh"] = answer(e.w, 255, "", "")
	append(&e.w.lines, "")
	later(e, time.Minute)
	ru.key_line(&e.r, "push of the bump branch", "git@github.com:o/r.git")
	testing.expect_value(t, count(e.w, NOTIFY + "push of the bump branch, press Enter, then touch the key"), 1)

	append(&e.w.lines, "n")
	later(e, time.Minute)
	_ = ru.stop(&e.r, .Build, "huginn does not build", {})
	testing.expect_value(t, count(e.w, NOTIFY + "stopped at Build: huginn does not build"), 1)

	e.r.cfg.apply_commands = APPLY[:1]
	append(&e.w.lines, "y", "")
	later(e, time.Minute)
	// The key line comes right after the yes, so it sends none.
	testing.expect_value(t, ru.ask_and_apply(&e.r, ""), 0)
	testing.expect_value(t, count(e.w, NOTIFY + "the update is ready, answer whether to switch the systems now"), 1)
	testing.expect_value(t, count(e.w, NOTIFY), 3)

	// The second apply command comes after the first one has run a while.
	e.r.cfg.apply_commands = APPLY[:]
	e.w.run_time = time.Minute
	append(&e.w.lines, "y", "", "")
	testing.expect_value(t, ru.ask_and_apply(&e.r, ""), 0)
	testing.expect_value(t, count(e.w, NOTIFY + "update-muninn --verbose, press Enter, then touch the key"), 1)
}

@(test)
a_failed_notification_is_ignored :: proc(t: ^testing.T) {
	e := live_env(t, 0)
	defer env_destroy(e)
	context.allocator = e.a
	for res, i in ([]ru.Run_Result{{exit_code = 127}, {start_error = "notify-send: No such file or directory"}, {timed_out = true}}) {
		e.w.answers["notify-send"] = res
		append(&e.w.lines, "yes")
		later(e, time.Minute)
		answered, got := ru.prompt(&e.r, "Go on? ", "a question")
		testing.expect(t, got)
		testing.expect_value(t, answered, "yes")
		testing.expect_value(t, count(e.w, "notify-send"), i + 1)
	}
	testing.expect_value(t, strings.count(strings.to_string(e.log), "cannot send the notification"), 3)
	// The log has it, the screen does not.
	testing.expect_value(t, output(e.w), "Go on? Go on? Go on? ")
}

count_tick :: proc(data: rawptr) {
	(^int)(data)^ += 1
}

@(test)
run_child_ticks_while_the_child_runs :: proc(t: ^testing.T) {
	a := context.temp_allocator
	ticks := 0
	res := ru.run_child({"sleep", "3"}, nil, time.Minute, 1 << 20, a, tick = count_tick, tick_data = &ticks)
	testing.expect_value(t, res.exit_code, 0)
	testing.expectf(t, ticks >= 2 && ticks <= 4, "%d ticks in 3 s", ticks)
	// A child that keeps the poll busy does not hold the tick back.
	ticks = 0
	res = ru.run_child({"sh", "-c", "i=0; while [ $i -lt 250 ]; do echo $i; sleep 0.01; i=$((i+1)); done"}, nil, time.Minute, 1 << 20, a, tick = count_tick, tick_data = &ticks)
	testing.expect_value(t, res.exit_code, 0)
	testing.expect(t, strings.has_suffix(string(res.stdout), "\n249\n"))
	testing.expectf(t, ticks >= 2, "%d ticks while the child prints", ticks)
	// One that is done at once sees none, and the result is the same.
	ticks = 0
	res = ru.run_child({"sh", "-c", "echo out; exit 3"}, nil, time.Minute, 1 << 20, a, tick = count_tick, tick_data = &ticks)
	testing.expect_value(t, ticks, 0)
	testing.expect_value(t, res.exit_code, 3)
	testing.expect_value(t, string(res.stdout), "out\n")
	// The timeout still holds when it comes before the next tick.
	start := time.tick_now()
	res = ru.run_child({"sleep", "30"}, nil, 1500 * time.Millisecond, 1 << 20, a, tick = count_tick, tick_data = &ticks)
	testing.expect(t, res.timed_out)
	testing.expect_value(t, ticks, 1)
	testing.expect(t, time.tick_since(start) < 10 * time.Second)
}

@(test)
a_note_is_one_escaped_line :: proc(t: ^testing.T) {
	e := live_env(t, 0)
	defer env_destroy(e)
	context.allocator = e.a
	later(e, time.Minute)
	append(&e.w.lines, "")
	_, _ = ru.prompt(&e.r, "Go on? ", "a <b> & c\nsecond line")
	testing.expect_value(t, e.w.calls[0], NOTIFY + "a &lt;b&gt; &amp; c")

	// 200 runes at most, whole ones: the umlaut is two bytes.
	later(e, time.Minute)
	append(&e.w.lines, "")
	_, _ = ru.prompt(&e.r, "Go on? ", strings.repeat("ä", 300))
	testing.expect_value(t, e.w.calls[1], strings.concatenate({NOTIFY, strings.repeat("ä", 200)}))
	testing.expect(t, utf8.valid_string(e.w.calls[1]))
}

// expect_asks says the first call starting with prefix was made and does
// (or does not) carry may_ask.
expect_asks :: proc(t: ^testing.T, w: ^Fake_World, prefix: string, want: bool, loc := #caller_location) {
	got, found := asks_of(w, prefix)
	testing.expectf(t, found, "no call starts with %q", prefix, loc = loc)
	testing.expectf(t, got == want, "%q: may_ask is %v, want %v", prefix, got, want, loc = loc)
}

@(test)
a_command_that_may_ask_draws_nothing :: proc(t: ^testing.T) {
	e := live_env(t, 80)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.ticks = 3
	ru.progress_begin(&e.r, .Pin, "pushing")
	before := len(e.w.out)
	_, ok := ru.step_run(&e.r, "ask", {argv = {"ssh-ask"}, may_ask = true})
	testing.expect(t, ok)
	// The line is ended with a newline first; the command itself draws
	// nothing (no tick), and nor does its end: the same text again would
	// leave a second row of it.
	testing.expect_value(t, len(e.w.out) - before, 1)
	testing.expect_value(t, e.w.out[before], "\n")
	// What is said next needs no newline of its own.
	before = len(e.w.out)
	ru.say(&e.r, "said\n")
	testing.expect_value(t, len(e.w.out) - before, 1)
	testing.expect_value(t, e.w.out[before], "said\n")

	// A command that does not ask ticks as before and breaks no line, and its
	// first tick brings the line back.
	before = len(e.w.out)
	_, ok = ru.step_run(&e.r, "quiet", {argv = {"nix", "build"}})
	testing.expect(t, ok)
	testing.expect_value(t, len(e.w.out) - before, 3)
	testing.expect(t, strings.has_prefix(e.w.out[before], "\r[6/7] Pin"), e.w.out[before])

	// One that fails may leave its question open, with no newline after it
	// (Ctrl-D at ssh's question about an unknown host): the row is cleared,
	// so the stop does not go on behind the question.
	e.w.answers["ssh-ask"] = answer(e.w, 255, "", "")
	before = len(e.w.out)
	_, ok = ru.step_run(&e.r, "ask", {argv = {"ssh-ask"}, may_ask = true})
	testing.expect(t, !ok)
	testing.expect_value(t, len(e.w.out) - before, 2)
	testing.expect_value(t, e.w.out[before + 1], "\r\x1b[K")

	// No terminal, nothing drawn: no newline is added either.
	f := live_env(t, 0)
	defer env_destroy(f)
	context.allocator = f.a
	ru.progress_begin(&f.r, .Pin, "pushing")
	before = len(f.w.out)
	_, ok = ru.step_run(&f.r, "ask", {argv = {"ssh-ask"}, may_ask = true})
	testing.expect(t, ok)
	f.w.answers["ssh-ask"] = answer(f.w, 255, "", "")
	_, ok = ru.step_run(&f.r, "ask", {argv = {"ssh-ask"}, may_ask = true})
	testing.expect(t, !ok)
	testing.expect_value(t, len(f.w.out), before)
}

@(test)
a_command_is_logged_with_time_and_length :: proc(t: ^testing.T) {
	e := live_env(t, 0)
	defer env_destroy(e)
	context.allocator = e.a
	// The clock of the fake world starts at 08:00:00 UTC.
	e.w.run_time = 75 * time.Second
	e.w.answers["nix"] = answer(e.w, 2, "", "broken\n")
	_, _ = ru.step_run(&e.r, "build huginn", {argv = {"nix", "build"}})
	expect_logged(t, e, "[08:00:00Z] $ nix build  (build huginn, in .)\nbroken\n-> exit 2 (75 s)\n")

	// The commands on the terminal: Claude, an apply command and the unlock.
	strings.builder_reset(&e.log)
	append(&e.w.lines, "y", "n")
	_ = ru.stop(&e.r, .Build, "huginn does not build", {})
	expect_logged(t, e, "Z] $ claude --add-dir ", "-> exit 0 (75 s)\n")

	strings.builder_reset(&e.log)
	e.r.cfg.apply_commands = APPLY[:1]
	append(&e.w.lines, "y", "")
	testing.expect_value(t, ru.ask_and_apply(&e.r, ""), 0)
	expect_logged(t, e, "Z] $ update-huginn  (apply, on the terminal)\n-> exit 0 (75 s)\n")

	strings.builder_reset(&e.log)
	signing(e, RAVNIX)
	locked_until_unlocked(e)
	append(&e.w.lines, "")
	testing.expect(t, ru.unlock_to_sign(&e.r, .Bump, RAVNIX))
	expect_logged(t, e, "Z] $ rbw unlock  (unlock the vault, in " + RAVNIX + ")\n-> exit 0 (75 s)\n")
}

@(test)
a_question_is_logged_with_its_wait :: proc(t: ^testing.T) {
	e := live_env(t, 0)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.thinks = 42 * time.Second
	append(&e.w.lines, "y")
	_, _ = ru.prompt(&e.r, "Go on? [Y/n] ", "a question")
	expect_logged(t, e, "[08:00:00Z] ? Go on? [Y/n]\n", "-> answered (42 s)\n")
	data, _ := os.read_entire_file(e.r.state.log, e.a)
	testing.expect_value(t, string(data), strings.to_string(e.log))
}

// expect_logged wants each text in the log, in this order.
expect_logged :: proc(t: ^testing.T, e: ^Env, texts: ..string, loc := #caller_location) {
	rest := strings.to_string(e.log)
	for text in texts {
		i := strings.index(rest, text)
		testing.expectf(t, i >= 0, "%q is not in the log: %q", text, strings.to_string(e.log), loc = loc)
		if i < 0 {
			return
		}
		rest = rest[i + len(text):]
	}
}
