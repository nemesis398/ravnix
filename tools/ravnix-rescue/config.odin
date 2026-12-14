// What the rescue system's configuration builds into the command
// (hosts/rescue/default.nix), as JSON.
package ravnix_rescue

import "core:encoding/json"
import "core:fmt"
import "core:os"

Mount :: struct {
	source:  string,
	// Below the mount point: "" or /home.
	target:  string,
	type:    string,
	options: string,
}

Config :: struct {
	// huginn's disk, its LUKS partition, and the name that gets opened as.
	model, serial, device:     string,
	partition, mapping:        string,
	// Where huginn's file systems go, and which, the root first.
	mount_point:               string `json:"mountPoint"`,
	mounts:                    []Mount,
	// The second disk's backup partition.
	backup:                    string,
	// The repository on the NAS, "" to ask, and the login to offer for it.
	repository, login:         string,
	// What reinstall installs, and the directory it restores.
	flake, host, home:         string,
	// When the flake was last changed, YYYY-MM-DD, or "".
	flake_date:                string `json:"flakeDate"`,
	// ravnix-second-disk format for huginn's disk, with its arguments.
	erase:                     []string,
	guard, cryptsetup:         string,
	mount, umount:             string,
	restic:                    string,
	nixos_install:             string `json:"nixosInstall"`,
}

read_config :: proc(path: string) -> (c: Config, why: string) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		return c, fmt.aprintf("cannot read it: %s", os.error_string(err))
	}
	if jerr := json.unmarshal(data, &c); jerr != nil {
		return c, fmt.aprintf("bad JSON: %v", jerr)
	}
	needed := [?]struct {
		name, value: string,
	} {
		{"model", c.model},
		{"serial", c.serial},
		{"device", c.device},
		{"partition", c.partition},
		{"mapping", c.mapping},
		{"mountPoint", c.mount_point},
		{"backup", c.backup},
		{"login", c.login},
		{"flake", c.flake},
		{"host", c.host},
		{"home", c.home},
		{"guard", c.guard},
		{"cryptsetup", c.cryptsetup},
		{"mount", c.mount},
		{"umount", c.umount},
		{"restic", c.restic},
		{"nixosInstall", c.nixos_install},
	}
	for n in needed {
		if n.value == "" {
			return c, fmt.aprintf("%s is missing", n.name)
		}
	}
	if len(c.mounts) == 0 || c.mounts[0].target != "" {
		return c, "mounts does not begin with the root"
	}
	if len(c.erase) == 0 {
		return c, "erase is missing"
	}
	return
}
