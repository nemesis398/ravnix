// The command line and the configuration.
package ask_tests

import "core:strings"
import "core:testing"
import ask ".."

@(test)
bad_usage_is_64 :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	for args in ([][]string{{}, {"--"}, {" \n"}, {"--wbe", "why"}, {"--config"}, {"--config", ""}, {"--config", "a", "--config", "b", "why"}, {"--think", "--quick", "why"}, {"--quick", "--think", "why"}, {"--think", "--quick"}}) {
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
		{`"think":false`, `"think":"yes"`, "think"},
		{`http://127.0.0.1:9`, `http://192.0.2.7:9`, "modelUrl"},
		{`http://127.0.0.1:9`, `http://127.0.0.1:9@example.org`, "modelUrl"},
		{`xdg-open`, "\xff", "UTF-8"},
	}) {
		text, _ := strings.replace(good, c.old, c.new, 1)
		_, why := ask.parse_config(text)
		expect_has(t, why, c.says)
	}
	// Whatever curl would read as another host than this one, or as no port.
	for url in ([]string{"134744072", "http://127.0.0.1:٨٠٩٩", "http://127.0.0.1:0", "http://127.0.0.1:99999", "http://127.0.0.1:", "http://127.0.0.1", "http://127.0.0.1:000080", "http://127.0.0.1:80/v1", "http://127.0.0.1:+80", "HTTP://127.0.0.1:80", ""}) {
		testing.expectf(t, !ask.is_on_this_machine(url), "%q is taken for this machine", url)
	}
	for url in ([]string{"http://127.0.0.1:1", "http://127.0.0.1:8099", "http://127.0.0.1:65535"}) {
		testing.expectf(t, ask.is_on_this_machine(url), "%q is not taken for this machine", url)
	}
	c, why := ask.parse_config(good)
	testing.expect_value(t, why, "")
	testing.expect_value(t, c.searx, nil)
	testing.expect_value(t, c.think, false)
	// An old configuration without the key does not think.
	old, _ := strings.replace(good, `,"think":false`, ``, 1)
	c, why = ask.parse_config(old)
	testing.expect_value(t, why, "")
	testing.expect_value(t, c.think, false)
	on, _ := strings.replace(good, `"think":false`, `"think":true`, 1)
	c, why = ask.parse_config(on)
	testing.expect_value(t, why, "")
	testing.expect_value(t, c.think, true)
}
