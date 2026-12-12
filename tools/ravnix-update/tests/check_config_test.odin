// --check-config PATH: parse the config and exit, with no terminal and no
// run (the module's check runs it on the file it writes).
package ravnix_update_tests

import "core:os"
import "core:path/filepath"
import "core:testing"
import ru ".."

check_config_with :: proc(t: ^testing.T, body: string) -> (status: int, p: Probe) {
	p = Probe{terminal = false}
	dir := scratch(t, context.temp_allocator)
	defer os.remove_all(dir)
	path := filepath.join({dir, "update.json"}, context.temp_allocator) or_else ""
	testing.expect(t, os.write_entire_file(path, transmute([]byte)body) == nil)
	status = ru.main_with({"--check-config", path}, probe_hooks(&p))
	return status, p
}

@(test)
check_config_accepts_a_good_file :: proc(t: ^testing.T) {
	status, p := check_config_with(
		t,
		`{"ravnixCheckout":"/home/alice/src/ravnix","privateCheckout":"/home/alice/src/private","hosts":["laptop"]}`,
	)
	defer probe_destroy(&p)
	testing.expect_value(t, status, 0)
	testing.expect_value(t, p.runs, 0)
}

@(test)
check_config_names_the_error :: proc(t: ^testing.T) {
	status, p := check_config_with(t, `{"ravnixCheckout":"/home/alice/src/ravnix","hosts":["laptop"]}`)
	defer probe_destroy(&p)
	testing.expect_value(t, status, 64)
	testing.expect(t, len(p.out) > 0 && contains(p.out[0], "privateCheckout"))
	testing.expect_value(t, p.runs, 0)
}

@(test)
check_config_refuses_a_missing_file :: proc(t: ^testing.T) {
	p := Probe{terminal = false}
	defer probe_destroy(&p)
	testing.expect_value(t, ru.main_with({"--check-config", "/nonexistent/update.json"}, probe_hooks(&p)), 64)
	testing.expect_value(t, ru.main_with({"--check-config"}, probe_hooks(&p)), 64)
}
