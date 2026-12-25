// What the tests share: a throwaway vault with a configuration and the
// stand-in programs, all in one directory under TMPDIR.
package ask_tests

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:testing"
import ask ".."

Fixture :: struct {
	t:         ^testing.T,
	owner:     runtime.Allocator,
	arena:     virtual.Arena,
	a:         runtime.Allocator,
	dir:       string,
	port:      int, // of the model's server; 9 is one that nobody listens on
	refresh:   int, // ms
	silence:   int, // ms
	open:      string, // the program that opens a link
	searx:     string, // the program that searches the web, or ""
	think:     bool, // whether the configuration asks the model to think
	site:      int, // the port of page.example in a chat, or 0 (web_test.odin)
}

fixture :: proc(t: ^testing.T, port := 9) -> ^Fixture {
	f := new(Fixture)
	f.t = t
	f.owner = context.allocator
	f.port = port
	f.refresh = 20_000
	f.silence = 20_000
	f.open = "xdg-open"
	if virtual.arena_init_growing(&f.arena) != nil {
		testing.fail_now(t, "no memory for the fixture's arena")
	}
	f.a = virtual.arena_allocator(&f.arena)
	tmp := os.get_env("TMPDIR", f.a)
	dir, err := os.make_directory_temp(tmp if tmp != "" else "/tmp", "ask-*", f.a)
	if err != nil {
		testing.fail_now(t, "cannot make the test's directory under TMPDIR")
	}
	f.dir = dir
	for name in ([]string{"wiki", "nvidia-smi", "journalctl", "open"}) {
		testing.expect_value(t, os.symlink(#directory + "/fake.sh", in_dir(f, name)), nil)
	}
	testing.expect_value(t, os.make_directory(in_dir(f, "vault")), nil)
	return f
}

fixture_destroy :: proc(f: ^Fixture) {
	_ = os.remove_all(f.dir)
	virtual.arena_destroy(&f.arena)
	free(f, f.owner)
}

in_dir :: proc(f: ^Fixture, name: string) -> string {
	return strings.concatenate({f.dir, "/", name}, f.a)
}

put :: proc(f: ^Fixture, name, text: string) {
	testing.expect_value(f.t, os.write_entire_file(in_dir(f, name), text), nil)
}

got :: proc(f: ^Fixture, name: string) -> string {
	data, err := os.read_entire_file(in_dir(f, name), f.a)
	return string(data) if err == nil else ""
}

// note writes a note into the vault, with its folders.
note :: proc(f: ^Fixture, path, text: string) {
	name := strings.concatenate({"vault/", path}, f.a)
	if slash := strings.last_index_byte(name, '/'); slash > 0 && !os.exists(in_dir(f, name[:slash])) {
		testing.expect_value(f.t, os.make_directory_all(in_dir(f, name[:slash])), nil)
	}
	put(f, name, text)
}

config_text :: proc(f: ^Fixture) -> string {
	return fmt.aprintf(
		`{{"wiki":"%s/wiki","search":"search.json","vault":"%s/vault","modelUrl":"http://127.0.0.1:%d","searx":%s,"open":"%s","nvidiaSmi":"%s/nvidia-smi","journalctl":"%s/journalctl","refreshMs":%d,"silenceMs":%d,"think":%s}}`,
		f.dir, f.dir, f.port, fmt.aprintf(`"%s"`, f.searx, allocator = f.a) if f.searx != "" else "null", f.open, f.dir, f.dir, f.refresh, f.silence, "true" if f.think else "false",
		allocator = f.a,
	)
}

config :: proc(f: ^Fixture) -> ask.Config {
	c, why := ask.parse_config(config_text(f))
	testing.expect_value(f.t, why, "")
	return c
}

Result :: struct {
	code: int,
	out:  string,
	err:  string,
}

// run asks with the fixture's configuration; run_plain takes the arguments as
// they are.
run :: proc(f: ^Fixture, args: ..string) -> Result {
	put(f, "ask.json", config_text(f))
	all := make([dynamic]string, f.a)
	append(&all, "--config", in_dir(f, "ask.json"))
	append(&all, ..args)
	return run_plain(f, ..all[:])
}

run_plain :: proc(f: ^Fixture, args: ..string) -> Result {
	out, out_err := os.create(in_dir(f, "stdout"))
	errf, err_err := os.create(in_dir(f, "stderr"))
	if out_err != nil || err_err != nil {
		testing.fail_now(f.t, "cannot create the files for the output")
	}
	code := ask.run(args, {state_home = in_dir(f, "state")}, out, errf)
	os.close(out)
	os.close(errf)
	return {code, got(f, "stdout"), got(f, "stderr")}
}

expect_has :: proc(t: ^testing.T, text, part: string, loc := #caller_location) {
	testing.expectf(t, strings.contains(text, part), "%q is not in %q", part, text, loc = loc)
}

expect_lacks :: proc(t: ^testing.T, text, part: string, loc := #caller_location) {
	testing.expectf(t, !strings.contains(text, part), "%q is in %q", part, text, loc = loc)
}

// The pieces of a stream as llama-server sends them.
said :: proc(f: ^Fixture, text: string) -> string {
	b := strings.builder_make(f.a)
	strings.write_string(&b, `data: {"choices":[{"finish_reason":null,"index":0,"delta":{"content":`)
	ask.write_json_string(&b, text)
	strings.write_string(&b, "}}]}\n\n")
	return strings.to_string(b)
}

// The pieces of a thought, as llama-server sends them before the answer.
thought :: proc(f: ^Fixture, text: string) -> string {
	b := strings.builder_make(f.a)
	strings.write_string(&b, `data: {"choices":[{"finish_reason":null,"index":0,"delta":{"reasoning_content":`)
	ask.write_json_string(&b, text)
	strings.write_string(&b, "}}]}\n\n")
	return strings.to_string(b)
}

END :: `data: {"choices":[{"finish_reason":"stop","index":0,"delta":{}}],"timings":{"prompt_n":900,"predicted_n":12,"predicted_per_second":41.2}}` + "\n\ndata: [DONE]\n\n"
