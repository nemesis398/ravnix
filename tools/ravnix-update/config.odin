// The config the module writes as JSON (modules/workbench/update.nix), read
// when the tool starts.
package ravnix_update

import "core:encoding/json"
import "core:fmt"

DEFAULT_CONFIG :: "/etc/ravnix/update.json"
DEFAULT_GATE_TIMEOUT_MINUTES :: 90
// Where ravnix-second-disk install-rescue notes the time.
DEFAULT_RESCUE_STAMP :: "/var/lib/ravnix/rescue-installed"

@(rodata)
DEFAULT_INPUTS := [?]string{"nixpkgs", "home-manager", "disko", "catppuccin"}
@(rodata)
DEFAULT_UNLOCK := [?]string{"rbw", "unlock"}

Config :: struct {
	ravnix_checkout:      string `json:"ravnixCheckout"`,
	private_checkout:     string `json:"privateCheckout"`,
	hosts:                []string `json:"hosts"`,
	inputs:               []string `json:"inputs"`,
	apply_commands:       []string `json:"applyCommands"`,
	gate_timeout_minutes: int `json:"gateTimeoutMinutes"`,
	rescue_stamp:         string `json:"rescueStamp"`,
	second_disk:          bool `json:"secondDisk"`,
	// Unlocks the vault whose SSH agent signs (unlock.odin). Empty: the tool
	// only checks.
	unlock_command:       []string `json:"unlockCommand"`,
}

// parse_config reads the config from JSON. The error is "" when it is fine.
// Everything the config holds is allocated with allocator; free it by
// freeing the allocator (an arena), the defaults are static.
parse_config :: proc(data: []byte, allocator := context.allocator) -> (cfg: Config, err: string) {
	// A config without the key keeps this; an empty list replaces it.
	cfg.unlock_command = DEFAULT_UNLOCK[:]
	if uerr := json.unmarshal(data, &cfg, allocator = allocator); uerr != nil {
		return {}, fmt.aprintf("bad JSON: %v", uerr, allocator = allocator)
	}
	switch {
	case cfg.ravnix_checkout == "":
		return {}, "ravnixCheckout is missing"
	case cfg.private_checkout == "":
		return {}, "privateCheckout is missing"
	case len(cfg.hosts) == 0:
		return {}, "hosts is empty"
	case cfg.gate_timeout_minutes < 0:
		return {}, "gateTimeoutMinutes must not be negative"
	}
	if len(cfg.inputs) == 0 {
		cfg.inputs = DEFAULT_INPUTS[:]
	}
	if cfg.gate_timeout_minutes == 0 {
		cfg.gate_timeout_minutes = DEFAULT_GATE_TIMEOUT_MINUTES
	}
	if cfg.rescue_stamp == "" {
		cfg.rescue_stamp = DEFAULT_RESCUE_STAMP
	}
	return cfg, ""
}
