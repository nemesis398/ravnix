// The difference of two flake.lock files: the top-level inputs that moved.
package ravnix_update_tests

import "core:fmt"
import "core:testing"
import ru ".."

// 2025-12-01 and 2025-12-10, 00:00 UTC.
DAY_OLD :: 1764547200
DAY_NEW :: 1765324800

// lock_json is a flake.lock whose root takes nixpkgs, disko and catppuccin
// itself and follows nixpkgs for home-manager's; nixpkgs_2 is a node only
// catppuccin reaches.
lock_json :: proc(nixpkgs, disko, catppuccin, nixpkgs_2: string, nixpkgs_date, disko_date: i64) -> string {
	return fmt.aprintf(
		`{{"nodes":{{` +
		`"root":{{"inputs":{{"nixpkgs":"nixpkgs","disko":"disko","catppuccin":"catppuccin","nixpkgs-follow":["catppuccin","nixpkgs"]}}}},` +
		`"nixpkgs":{{"locked":{{"lastModified":%d,"narHash":"sha256-x","owner":"o","repo":"nixpkgs","rev":"%s","type":"github"}}}},` +
		`"disko":{{"inputs":{{"nixpkgs":["nixpkgs"]}},"locked":{{"lastModified":%d,"rev":"%s","type":"github"}}}},` +
		`"catppuccin":{{"inputs":{{"nixpkgs":"nixpkgs_2"}},"locked":{{"lastModified":%d,"rev":"%s","type":"github"}}}},` +
		`"nixpkgs_2":{{"locked":{{"lastModified":%d,"rev":"%s","type":"github"}}}}` +
		`}},"root":"root","version":7}}`,
		nixpkgs_date,
		nixpkgs,
		disko_date,
		disko,
		DAY_OLD,
		catppuccin,
		DAY_OLD,
		nixpkgs_2,
	)
}

@(test)
lock_diff_lists_moved_inputs :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	old := lock_json("aaaaaaa1111111111111111111111111111111aa", "ddddddd1111111111111111111111111111111dd", "ccccccc1111111111111111111111111111111cc", "eeeeeee1111111111111111111111111111111ee", DAY_OLD, DAY_OLD)
	new := lock_json("bbbbbbb2222222222222222222222222222222bb", "fffffff2222222222222222222222222222222ff", "ccccccc1111111111111111111111111111111cc", "eeeeeee1111111111111111111111111111111ee", DAY_NEW, DAY_NEW)
	changes, err := ru.lock_diff(transmute([]byte)old, transmute([]byte)new, e.a)
	testing.expect_value(t, err, "")
	if !testing.expect_value(t, len(changes), 2) {
		return
	}
	testing.expect_value(t, changes[0].name, "disko")
	testing.expect_value(t, changes[1].name, "nixpkgs")
	testing.expect_value(t, changes[1].old_rev, "aaaaaaa1111111111111111111111111111111aa")
	testing.expect_value(t, changes[1].new_date, i64(DAY_NEW))
	testing.expect_value(t, ru.format_change(changes[1]), "nixpkgs 2025-12-01 aaaaaaa -> 2025-12-10 bbbbbbb")
}

@(test)
lock_diff_ignores_followed_nodes :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	// Only nixpkgs_2, which no top-level input names, moved.
	old := lock_json("aaaaaaa", "ddddddd", "ccccccc", "eeeeeee", DAY_OLD, DAY_OLD)
	new := lock_json("aaaaaaa", "ddddddd", "ccccccc", "9999999", DAY_OLD, DAY_OLD)
	changes, err := ru.lock_diff(transmute([]byte)old, transmute([]byte)new, e.a)
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(changes), 0)
}

@(test)
lock_diff_rejects_bad_json :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	good := lock_json("aaaaaaa", "ddddddd", "ccccccc", "eeeeeee", DAY_OLD, DAY_OLD)
	_, err := ru.lock_diff(transmute([]byte)string("{nodes"), transmute([]byte)good, e.a)
	testing.expect(t, err != "")
	_, err = ru.lock_diff(transmute([]byte)good, transmute([]byte)string(`{"version":7}`), e.a)
	testing.expect(t, err != "")
}
