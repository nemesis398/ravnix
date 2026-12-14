// The command: ravnix-second-disk format [--dry-run] and install-rescue
// SYSTEM. README.md has the exit codes and what each refusal is for;
// format.odin and install.odin do the work.
package ravnix_second_disk

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sys/linux"

// The lsblk that shows the disk. default.nix sets it to util-linux's store
// path.
LSBLK :: #config(LSBLK, "lsblk")

// What an installation (hosts/laptop/disko.nix), ravnix-rescue and a run of
// the local backup (modules/common/backup-local-scripts.nix) take before they
// touch a disk. Fixed, and no option moves it: another path would protect
// nothing.
LOCK :: "/run/lock/ravnix-huginn-disk.lock"

// When install-rescue last succeeded, in seconds since 1970. ravnix-update
// reads it and says when the rescue system is old.
STAMP :: "/var/lib/ravnix/rescue-installed"

BY_ID :: "/dev/disk/by-id/"

USAGE :: `usage: ravnix-second-disk format [--dry-run]
       ravnix-second-disk install-rescue SYSTEM

format erases the laptop's second disk, the one ravnix.laptop.secondDisk names by
model and serial, and partitions it for the rescue system and the local
backup. It shows the disk and what lies on it, asks for the last four
characters of the serial, and writes only then. It asks for the passphrase of
the rescue system while it formats.

install-rescue puts SYSTEM, the store path of a built rescue system
(nixosModules.rescue), onto that disk's rescue partition, for which it asks
the passphrase, and closes the partition again. Both need root.

  --dry-run  with format: show everything, ask nothing and write nothing

The disk cannot be given as an argument. These options are the laptop
configuration's, built into the command (hosts/laptop/second-disk-command.nix):

  --model MODEL             the disk's model, as lsblk prints it
  --serial SERIAL           its serial
  --system-serial SERIAL    the serial of the disk the laptop runs from
  --device PATH             the /dev/disk/by-id path that --format-program
                            writes
  --mapping NAME            the LUKS mapping that --format-program opens
  --guard PROGRAM           ravnix-disk-guard
  --format-program PROGRAM  erases the disk and writes the layout
  --partition LABEL=SIZE    a partition of the layout, in order; the size
                            100% is the rest of the disk
  --install-program PROGRAM puts the system it is given onto the partition

Exit status: 0 done; 1 refused; 2 refused, the disk is in use; 3 bad usage;
4 the formatting or the installation failed and is half done. Nothing was written to
any disk after 1, 2 and 3.`

// Everything of the machine that the command reads besides its arguments, so
// a test can stand in for it.
Env :: struct {
	uid:    int,
	lock:   string,
	stamp:  string,
	lsblk:  string,
	// The directory of the device mapper's names.
	mapper: string,
	// Whether the kernel would give the disk to one user alone.
	claim:  proc(device: string) -> Claim,
	stdin:  ^os.File,
	out:    ^os.File,
	errf:   ^os.File,
}

Partition :: struct {
	label: string,
	// As the layout has it, 40G, or 100% for the rest of the disk, which counts
	// no bytes.
	size:  string,
	bytes: i64,
}

Config :: struct {
	model, serial, system_serial: string,
	device, mapping:              string,
	guard, format_program:        string,
	install_program:              string,
	// The system to install; "" without install-rescue.
	system:                       string,
	partitions:                   [dynamic]Partition,
	format, dry_run, help:        bool,
}

run :: proc(args: []string, env: Env) -> int {
	// Everything the run allocates goes into one arena, freed at its end.
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		fmt.fprintln(env.errf, "ravnix-second-disk: there is no memory to run")
		return 1
	}
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	c, why := parse_args(args)
	if why != "" {
		fmt.fprintfln(env.errf, "ravnix-second-disk: %s", why)
		fmt.fprintln(env.errf, "run ravnix-second-disk --help for the usage")
		return 3
	}
	if c.help {
		fmt.fprintln(env.out, USAGE)
		return 0
	}
	return install_rescue(c, env) if c.system != "" else format(c, env)
}

// parse_args reads the whole command line; why says what is wrong with it, ""
// when nothing is.
parse_args :: proc(args: []string) -> (c: Config, why: string) {
	for i := 0; i < len(args); i += 1 {
		arg := args[i]
		value: ^string
		switch arg {
		case "-h", "--help":
			c.help = true
			continue
		case "--dry-run":
			if c.dry_run {
				return c, "--dry-run given twice"
			}
			c.dry_run = true
			continue
		case "format":
			if c.format {
				return c, "format given twice"
			}
			c.format = true
			continue
		case "install-rescue":
			value = &c.system
		case "--model":
			value = &c.model
		case "--serial":
			value = &c.serial
		case "--system-serial":
			value = &c.system_serial
		case "--device":
			value = &c.device
		case "--mapping":
			value = &c.mapping
		case "--guard":
			value = &c.guard
		case "--format-program":
			value = &c.format_program
		case "--install-program":
			value = &c.install_program
		case "--partition":
			// Several are fine, but only the built-in ones, which come before
			// --install-program, as everything typed comes after it.
			if c.install_program != "" {
				return c, "--partition is built into the command"
			}
		case:
			if strings.has_prefix(arg, "-") {
				return c, fmt.aprintf("unknown option %q", arg)
			}
			return c, fmt.aprintf("unexpected argument %q: the disk is the one the laptop's configuration names by model and serial, never an argument", arg)
		}
		if i + 1 >= len(args) || args[i + 1] == "" {
			return c, fmt.aprintf("%s needs a value", arg)
		}
		i += 1
		if value == nil {
			p, ok := parse_partition(args[i])
			if !ok {
				return c, fmt.aprintf("--partition %q is not LABEL=SIZE with a size such as 40G or 100%%", args[i])
			}
			append(&c.partitions, p)
			continue
		}
		// A second --serial, typed after the built-in one, must not win.
		if value^ != "" {
			return c, fmt.aprintf("%s given twice%s", arg, ": it is built into the command" if arg[0] == '-' else "")
		}
		value^ = args[i]
	}
	if c.help {
		return
	}
	if c.format == (c.system != "") {
		return c, "say what to do: format or install-rescue"
	}
	if c.system != "" && c.dry_run {
		return c, "--dry-run is for format"
	}
	if c.system != "" && c.system[0] != '/' {
		return c, fmt.aprintf("the system %q is no absolute path", c.system)
	}
	if c.system != "" && c.install_program == "" {
		return c, "--install-program is missing"
	}
	needed := [?]struct {
		name, value: string,
	} {
		{"--model", c.model},
		{"--serial", c.serial},
		{"--system-serial", c.system_serial},
		{"--device", c.device},
		{"--mapping", c.mapping},
		{"--guard", c.guard},
		{"--format-program", c.format_program},
	}
	for n in needed {
		if n.value == "" {
			return c, fmt.aprintf("%s is missing: run the command that ravnix.laptop.secondDisk installs", n.name)
		}
	}
	if len(c.partitions) == 0 {
		return c, "--partition is missing"
	}
	if len(c.serial) < 4 {
		return c, "--serial is shorter than the four characters to type"
	}
	link := strings.trim_prefix(c.device, BY_ID)
	if link == c.device || link == "" || link == "." || link == ".." || strings.contains_rune(link, '/') {
		return c, fmt.aprintf("--device %q is no path under %s: a kernel name can be another disk after the next boot", c.device, BY_ID)
	}
	if c.mapping == "." || c.mapping == ".." || strings.contains_rune(c.mapping, '/') {
		return c, fmt.aprintf("--mapping %q is no name", c.mapping)
	}
	if c.guard[0] != '/' || c.format_program[0] != '/' || (c.install_program != "" && c.install_program[0] != '/') {
		return c, "--guard, --format-program and --install-program take an absolute path"
	}
	return
}

// parse_partition reads LABEL=SIZE, the size in sgdisk's form with a binary
// unit.
parse_partition :: proc(s: string) -> (p: Partition, ok: bool) {
	eq := strings.last_index_byte(s, '=')
	if eq < 1 || eq + 2 >= len(s) {
		return
	}
	p.label, p.size = s[:eq], s[eq + 1:]
	if p.size == "100%" {
		return p, true
	}
	unit: i64
	switch p.size[len(p.size) - 1] {
	case 'M':
		unit = 1 << 20
	case 'G':
		unit = 1 << 30
	case 'T':
		unit = 1 << 40
	case:
		return
	}
	n: i64
	for ch in transmute([]u8)p.size[:len(p.size) - 1] {
		if ch < '0' || ch > '9' || n > 1_000_000 {
			return
		}
		n = n * 10 + i64(ch - '0')
	}
	p.bytes = n * unit
	return p, n > 0
}

main :: proc() {
	os.exit(
		run(
			os.args[1:],
			Env {
				uid = int(linux.geteuid()),
				lock = LOCK,
				stamp = STAMP,
				lsblk = LSBLK,
				mapper = "/dev/mapper",
				claim = claim_device,
				stdin = os.stdin,
				out = os.stdout,
				errf = os.stderr,
			},
		),
	)
}
