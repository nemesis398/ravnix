// The word about an old rescue system before the final question. The clock of
// the fake world stands at 1_800_000_000.
package ravnix_update_tests

import "core:os"
import "core:strings"
import "core:testing"
import ru ".."

// said is what ask_and_apply shows with a stamp of that content; none is
// written for "-".
@(private = "file")
said :: proc(t: ^testing.T, content: string, loc := #caller_location) -> string {
	e := apply_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	e.r.cfg.rescue_stamp = strings.concatenate({scratch(t, e.a), "/rescue-installed"})
	if content != "-" {
		testing.expect_value(t, os.write_entire_file(e.r.cfg.rescue_stamp, content), nil, loc)
	}
	append(&e.w.lines, "")
	testing.expect_value(t, ru.ask_and_apply(&e.r, ""), 0, loc)
	return strings.clone(output(e.w), context.temp_allocator)
}

@(test)
an_old_rescue_system_is_named_before_the_question :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// 90 days and a second, and 200 days.
	for c in ([][2]string{{"1792223999\n", "is 90 days old"}, {"1782720000", "is 200 days old"}}) {
		text := said(t, c[0])
		testing.expectf(t, strings.contains(text, c[1]), "said: %s", text)
		at := strings.index(text, "update-rescue")
		testing.expect(t, at >= 0 && at < strings.index(text, "Update the systems now?"))
	}
}

@(test)
a_fresh_rescue_system_or_none_is_not_mentioned :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for content in ([]string{"-", "1800000000\n", "1799999999", "1792224000\n"}) {
		text := said(t, content)
		testing.expectf(t, !strings.contains(text, "rescue"), "%q said: %s", content, text)
	}
}

@(test)
a_stamp_without_a_date_is_said :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for content in ([]string{"", "\n", "yesterday\n", "-5\n", "0", "1800000001\n", "1792223999 x", "99999999999999999999999999\n"}) {
		text := said(t, content)
		testing.expectf(t, strings.contains(text, "holds no valid date") && strings.contains(text, "update-rescue"), "%q said: %s", content, text)
	}
}

@(test)
the_stamp_has_a_default :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	base :: `{"ravnixCheckout": "/r", "privateCheckout": "/p", "hosts": ["huginn"]`
	cfg, err := ru.parse_config(transmute([]byte)string(base + "}"), context.temp_allocator)
	testing.expect_value(t, err, "")
	testing.expect_value(t, cfg.rescue_stamp, "/var/lib/ravnix/rescue-installed")
	cfg, err = ru.parse_config(transmute([]byte)string(base + `, "rescueStamp": "/s"}`), context.temp_allocator)
	testing.expect_value(t, err, "")
	testing.expect_value(t, cfg.rescue_stamp, "/s")
}
