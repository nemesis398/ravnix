// The command line and the refusal without a terminal (exit 64).
package ravnix_update_tests

import "core:strings"
import "core:testing"
import "core:time"
import ru ".."

contains :: proc(s, sub: string) -> bool {
	return strings.contains(s, sub)
}

Probe :: struct {
	terminal: bool,
	runs:     int,
	out:      [dynamic]string,
}

probe_run :: proc(data: rawptr, cmd: ru.Cmd) -> ru.Run_Result {
	(^Probe)(data).runs += 1
	return {}
}

probe_write :: proc(data: rawptr, s: string) {
	p := (^Probe)(data)
	append(&p.out, strings.clone(s))
}

probe_terminal :: proc(data: rawptr) -> bool {
	return (^Probe)(data).terminal
}

probe_hooks :: proc(p: ^Probe) -> ru.Hooks {
	return {data = p, run = probe_run, write = probe_write, is_terminal = probe_terminal}
}

probe_destroy :: proc(p: ^Probe) {
	for s in p.out {
		delete(s)
	}
	delete(p.out)
}

@(test)
refuses_without_terminal :: proc(t: ^testing.T) {
	p := Probe{terminal = false}
	defer probe_destroy(&p)
	status := ru.main_with({"--fresh"}, probe_hooks(&p))
	testing.expect_value(t, status, 64)
	testing.expect_value(t, p.runs, 0)
	testing.expect(t, len(p.out) > 0)
}

@(test)
rejects_unknown_flag :: proc(t: ^testing.T) {
	p := Probe{terminal = true}
	defer probe_destroy(&p)
	testing.expect_value(t, ru.main_with({"--bogus"}, probe_hooks(&p)), 64)
	testing.expect_value(t, ru.main_with({"--config"}, probe_hooks(&p)), 64)
	testing.expect_value(t, ru.main_with({"stray"}, probe_hooks(&p)), 64)
	testing.expect_value(t, p.runs, 0)
}

@(test)
accepts_fresh_and_config :: proc(t: ^testing.T) {
	a, err := ru.parse_args({"--fresh", "--config", "/x/u.json"})
	testing.expect_value(t, err, "")
	testing.expect(t, a.fresh)
	testing.expect_value(t, a.config, "/x/u.json")

	a, err = ru.parse_args({"--config=/y.json"})
	testing.expect_value(t, err, "")
	testing.expect(t, !a.fresh)
	testing.expect_value(t, a.config, "/y.json")

	a, err = ru.parse_args({})
	testing.expect_value(t, err, "")
	testing.expect_value(t, a.config, ru.DEFAULT_CONFIG)
}

@(test)
default_hooks_use_the_clock :: proc(t: ^testing.T) {
	// A nil now is the real clock: it moves forward.
	h := ru.Hooks{}
	a := ru.hnow(h)
	testing.expect(t, time.diff(time.Time{}, a) > 0)
}
