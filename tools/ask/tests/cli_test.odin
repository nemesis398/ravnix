// The command line and the configuration.
package ask_tests

import "core:strings"
import "core:testing"
import ask ".."

@(test)
bad_usage_is_64 :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	for args in ([][]string{{}, {"--"}, {" \n"}, {"--wbe", "why"}, {"--config"}, {"--config", ""}, {"--config", "a", "--config", "b", "why"}}) {
		r := run_plain(f, ..args)
		testing.expectf(t, r.code == 64, "%v gave %d", args, r.code)
		testing.expectf(t, strings.has_prefix(r.err, "ask: "), "%v said %q", args, r.err)
		testing.expect_value(t, r.out, "")
	}
	long := strings.repeat("ä", 20_001, f.a)
	r := run(f, long)
	testing.expect_value(t, r.code, 64)
	expect_has(t, r.err, "20000 characters")
}

@(test)
help_needs_no_configuration :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	r := run_plain(f, "--help")
	testing.expect_value(t, r.code, 0)
	expect_has(t, r.out, "usage: ask")
}

@(test)
the_web_is_not_built_yet :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	r := run(f, "--web", "why")
	testing.expect_value(t, r.code, 1)
	expect_has(t, r.err, "not built yet")
	testing.expect_value(t, got(f, "wiki-log"), "")
}

@(test)
a_bad_configuration_is_told :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	r := run_plain(f, "--config", in_dir(f, "none.json"), "why")
	testing.expect_value(t, r.code, 1)
	expect_has(t, r.err, "none.json")

	good := config_text(f)
	Case :: struct {
		old, new, says: string,
	}
	for c in ([]Case{
		{`{`, `[`, "JSON"},
		{`"open":"xdg-open"`, `"opne":"xdg-open"`, "opne"},
		{`,"open":"xdg-open"`, ``, "open"},
		{`"search":"search.json"`, `"search":""`, "search"},
		{`"searx":null`, `"searx":3`, "searx"},
		{`"refreshMs":20000`, `"refreshMs":-1`, "refreshMs"},
		{`http://127.0.0.1:9`, `http://192.0.2.7:9`, "modelUrl"},
		{`http://127.0.0.1:9`, `http://127.0.0.1:9@example.org`, "modelUrl"},
		{`xdg-open`, "\xff", "UTF-8"},
	}) {
		text, _ := strings.replace(good, c.old, c.new, 1)
		_, why := ask.parse_config(text)
		expect_has(t, why, c.says)
	}
	c, why := ask.parse_config(good)
	testing.expect_value(t, why, "")
	testing.expect_value(t, c.searx, nil)
}
