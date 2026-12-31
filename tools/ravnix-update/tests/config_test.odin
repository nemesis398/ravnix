// The config the module writes: every field, and what is refused.
package ravnix_update_tests

import "core:mem/virtual"
import "core:strings"
import "core:testing"
import ru ".."

FULL :: `{
  "ravnixCheckout": "/r",
  "privateCheckout": "/p",
  "hosts": ["a", "b"],
  "inputs": ["nixpkgs", "x"],
  "applyCommands": ["switch a", "switch b"],
  "gateTimeoutMinutes": 45
}`

@(test)
parses_full_config :: proc(t: ^testing.T) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	cfg, err := ru.parse_config(transmute([]byte)string(FULL), virtual.arena_allocator(&arena))
	testing.expect_value(t, err, "")
	testing.expect_value(t, cfg.ravnix_checkout, "/r")
	testing.expect_value(t, cfg.private_checkout, "/p")
	testing.expect_value(t, len(cfg.hosts), 2)
	testing.expect_value(t, cfg.hosts[1], "b")
	testing.expect_value(t, len(cfg.inputs), 2)
	testing.expect_value(t, cfg.inputs[1], "x")
	testing.expect_value(t, len(cfg.apply_commands), 2)
	testing.expect_value(t, cfg.apply_commands[0], "switch a")
	testing.expect_value(t, cfg.gate_timeout_minutes, 45)
}

@(test)
rejects_missing_checkout :: proc(t: ^testing.T) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	_, err := ru.parse_config(transmute([]byte)string(`{"privateCheckout":"/p","hosts":["a"]}`), virtual.arena_allocator(&arena))
	testing.expect(t, contains(err, "ravnixCheckout"), err)
	_, err = ru.parse_config(transmute([]byte)string(`{"ravnixCheckout":"/r","hosts":["a"]}`), virtual.arena_allocator(&arena))
	testing.expect(t, contains(err, "privateCheckout"), err)
}

@(test)
rejects_empty_hosts :: proc(t: ^testing.T) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	_, err := ru.parse_config(transmute([]byte)string(`{"ravnixCheckout":"/r","privateCheckout":"/p","hosts":[]}`), virtual.arena_allocator(&arena))
	testing.expect(t, contains(err, "hosts"), err)
}

@(test)
rejects_bad_json :: proc(t: ^testing.T) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	for bad in ([]string{"", "{", "[1]", `{"hosts": 3}`, "null"}) {
		_, err := ru.parse_config(transmute([]byte)bad, virtual.arena_allocator(&arena))
		testing.expect(t, err != "", bad)
	}
}

@(test)
rejects_negative_timeout :: proc(t: ^testing.T) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	_, err := ru.parse_config(transmute([]byte)string(`{"ravnixCheckout":"/r","privateCheckout":"/p","hosts":["a"],"gateTimeoutMinutes":-1}`), virtual.arena_allocator(&arena))
	testing.expect(t, contains(err, "gateTimeoutMinutes"), err)
}

@(test)
defaults_inputs_and_timeout :: proc(t: ^testing.T) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	cfg, err := ru.parse_config(transmute([]byte)string(`{"ravnixCheckout":"/r","privateCheckout":"/p","hosts":["a"]}`), virtual.arena_allocator(&arena))
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(cfg.inputs), 4)
	testing.expect_value(t, cfg.inputs[0], "nixpkgs")
	testing.expect_value(t, cfg.inputs[1], "home-manager")
	testing.expect_value(t, cfg.inputs[2], "disko")
	testing.expect_value(t, cfg.inputs[3], "catppuccin")
	testing.expect_value(t, cfg.gate_timeout_minutes, 90)
	testing.expect_value(t, len(cfg.apply_commands), 0)
}

// The running system's update.json is older than the tool.
@(test)
a_config_without_an_unlock_command_has_rbw :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	start := `{"ravnixCheckout":"/a","privateCheckout":"/b","hosts":["h"]`
	for c in ([]struct {
			tail, want: string,
		}{{`}`, "rbw unlock"}, {`,"unlockCommand":[]}`, ""}, {`,"unlockCommand":["x","y"]}`, "x y"}}) {
		cfg, err := ru.parse_config(transmute([]byte)strings.concatenate({start, c.tail}))
		testing.expect_value(t, err, "")
		testing.expect_value(t, strings.join(cfg.unlock_command, " "), c.want)
	}
}
