// The tests of ravnix-second-disk: every refusal, what it shows, what it asks
// and when it runs the one program that writes. The guard, lsblk and that
// program are scripts, which note each run in a file, so a test can say that
// the writer did not run. tests/laptop/second-disk.nix has the real ones, on
// the disks of a VM.
package ravnix_second_disk_tests

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:testing"
import "core:time"
import tool ".."

FAKE :: #directory + "/testdata/fake-program"
DEVICE :: "/dev/disk/by-id/nvme-Example_SSD_2TB_EXAMPLE1SERIAL"
TB :: "2000398934016"

// One run: the programs' scripts and the input, with what is right as the
// default, and afterwards what came of it.
Case :: struct {
	guard, lsblk_size, writer: string,
	input:                     string,
	uid:                       int,
	claim:                     proc(device: string) -> tool.Claim,
	// Replaces the value of one option; "" as the value drops the option.
	set_name, set_value:       string,
	extra:                     []string,
	// install-rescue instead of format, with a system whose RESCUE_DISK holds
	// this; "-" makes one without the file.
	rescue_disk:               string,
	// What the partitions' labels are, the shell's commands for the path $3.
	labels, installer:         string,
	// Runs in the scratch directory before the command does.
	prepare:                   proc(t: ^testing.T, dir: string),
}

Ran :: struct {
	code:     int,
	out, err: string,
	// Whether the program that writes was run, and how often the guard was.
	wrote:    bool,
	guarded:  int,
	// What the installer was given, and the stamp.
	installed, stamp: string,
}

free_disk :: proc(device: string) -> tool.Claim {return .Free}
held_disk :: proc(device: string) -> tool.Claim {return .Held}
no_disk :: proc(device: string) -> tool.Claim {return .Unreadable}

LABELS :: "case $3 in */nvme-Example_SSD_2TB_EXAMPLE1SERIAL-part1) echo disk-second-ESP ;; *-part2) echo disk-second-rescue ;; esac"
GUARD_OK :: "echo " + DEVICE + "; echo 'guard: found' >&2"

run_case :: proc(t: ^testing.T, c: Case) -> (r: Ran) {
	context.allocator = context.temp_allocator
	dir, derr := os.make_directory_temp("", "second-disk-test-*", context.allocator)
	testing.expect_value(t, derr, nil)
	defer os.remove_all(dir)
	at :: proc(dir, name: string) -> string {return strings.concatenate({dir, "/", name})}

	guard := c.guard if c.guard != "" else GUARD_OK
	size := c.lsblk_size if c.lsblk_size != "" else "echo " + TB
	writer := c.writer if c.writer != "" else ":"
	scripts := [?][2]string {
		{"guard", fmt.aprintf("echo \"$*\" >> '%s/guard.log'\n%s\n", dir, guard)},
		{"lsblk", fmt.aprintf("case \"$1\" in -bdno) %s ;; -dno) %s ;; *) echo \"TABLE $2\"; echo \"of $3\" ;; esac\n", size, c.labels if c.labels != "" else LABELS)},
		{"writer", fmt.aprintf("echo \"$# ${{IN_DISKO_TEST-unset}}\" > '%s/writer.log'\n%s\n", dir, writer)},
		{"installer", fmt.aprintf("echo \"$*\" > '%s/installer.log'\n%s\n", dir, c.installer if c.installer != "" else ":")},
	}
	for s in scripts {
		testing.expect_value(t, os.symlink(FAKE, at(dir, s[0])), nil)
		testing.expect_value(t, os.write_entire_file(at(dir, strings.concatenate({s[0], ".sh"})), s[1]), nil)
	}
	testing.expect_value(t, os.make_directory(at(dir, "mapper")), nil)
	testing.expect_value(t, os.write_entire_file(at(dir, "stdin"), c.input), nil)
	if c.prepare != nil {
		c.prepare(t, dir)
	}

	options := [?][2]string {
		{"--model", "Example SSD 2TB"},
		{"--serial", "EXAMPLE1SERIAL"},
		{"--system-serial", "EXAMPLE0SERIAL"},
		{"--device", DEVICE},
		{"--mapping", "rescue"},
		{"--guard", at(dir, "guard")},
		{"--format-program", at(dir, "writer")},
		{"--partition", "disk-second-ESP=1G"},
		{"--partition", "disk-second-rescue=40G"},
		{"--install-program", at(dir, "installer")},
	}
	args := make([dynamic]string)
	for o in options {
		value := o[1]
		if o[0] == c.set_name {
			value = c.set_value
			if value == "" {
				continue
			}
		}
		append(&args, o[0], value)
	}
	if c.rescue_disk != "" {
		etc := at(dir, "system/etc/ravnix")
		testing.expect_value(t, os.make_directory_all(etc), nil)
		if c.rescue_disk != "-" {
			testing.expect_value(t, os.write_entire_file(at(etc, "rescue-disk"), c.rescue_disk), nil)
		}
		append(&args, "install-rescue", at(dir, "system"))
		append(&args, ..c.extra)
	} else if c.extra != nil {
		append(&args, ..c.extra)
	} else {
		append(&args, "format")
	}

	stdin, _ := os.open(at(dir, "stdin"))
	out, _ := os.create(at(dir, "stdout"))
	errf, _ := os.create(at(dir, "stderr"))
	r.code = tool.run(
		args[:],
		{
			uid = c.uid,
			lock = at(dir, "lock"),
			stamp = at(dir, "state/ravnix/stamp"),
			lsblk = at(dir, "lsblk"),
			mapper = at(dir, "mapper"),
			claim = c.claim if c.claim != nil else free_disk,
			stdin = stdin,
			out = out,
			errf = errf,
		},
	)
	os.close(stdin)
	os.close(out)
	os.close(errf)
	read :: proc(path: string) -> string {
		data, _ := os.read_entire_file(path, context.allocator)
		return string(data)
	}
	r.out, r.err = read(at(dir, "stdout")), read(at(dir, "stderr"))
	r.installed, _ = strings.replace_all(read(at(dir, "installer.log")), dir, "DIR")
	r.stamp = read(at(dir, "state/ravnix/stamp"))
	if r.stamp != "" {
		info, _ := os.stat(at(dir, "state/ravnix/stamp"), context.allocator)
		testing.expect_value(t, info.mode, os.perm(0o644))
		info, _ = os.stat(at(dir, "state/ravnix"), context.allocator)
		testing.expect_value(t, info.mode, os.perm(0o755))
	}
	r.wrote = os.exists(at(dir, "writer.log"))
	if r.wrote {
		testing.expect_value(t, read(at(dir, "writer.log")), "0 unset\n")
	}
	log := read(at(dir, "guard.log"))
	r.guarded = strings.count(log, "\n")
	for line in strings.split_lines_iterator(&log) {
		testing.expect_value(t, line, "--model Example SSD 2TB --serial EXAMPLE1SERIAL --print-device")
	}
	return
}

expect_refusal :: proc(t: ^testing.T, c: Case, code: int, says: string, loc := #caller_location) {
	r := run_case(t, c)
	testing.expect_value(t, r.code, code, loc)
	testing.expectf(t, !r.wrote && r.installed == "" && r.stamp == "", "it wrote", loc = loc)
	testing.expectf(t, strings.contains(r.err, says), "stderr lacks %q: %s", says, r.err, loc = loc)
	if code != 3 {
		testing.expectf(t, strings.has_suffix(r.err, ". Nothing was written.\n"), "stderr: %s", r.err, loc = loc)
	}
}

@(test)
writes_after_the_four_characters :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// The writer reads the passphrase from where the answer ended.
	r := run_case(t, {input = "RIAL\npass phrase\n", writer = "IFS= read -r p; echo \"got <$p>\""})
	testing.expect_value(t, r.code, 0)
	testing.expect(t, r.wrote)
	testing.expect_value(t, r.guarded, 2)
	testing.expect_value(t, r.err, "")
	for part in ([]string {
			"Model:   Example SSD 2TB\n",
			"Serial:  EXAMPLE1SERIAL\n",
			"Size:    2000.4 GB (2000398934016 bytes)\n",
			"TABLE NAME,SIZE,TYPE,FSTYPE,LABEL,PARTLABEL\nof " + DEVICE,
			"  disk-second-ESP 1G\n  disk-second-rescue 40G\n",
			"got <pass phrase>\n",
			"TABLE NAME,SIZE,SERIAL,PARTLABEL\n",
		}) {
		testing.expectf(t, strings.contains(r.out, part), "stdout lacks %q: %s", part, r.out)
	}
	// What is there now is shown before the question.
	testing.expect(t, strings.index(r.out, "TABLE NAME") < strings.index(r.out, "type the last four"))
}

@(test)
dry_run_shows_everything_and_stops :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {input = "RIAL\n", extra = {"format", "--dry-run"}})
	testing.expect_value(t, r.code, 0)
	testing.expect(t, !r.wrote)
	testing.expect(t, strings.contains(r.out, "Serial:  EXAMPLE1SERIAL\n") && strings.contains(r.out, "disk-second-rescue 40G"))
	testing.expect(t, strings.has_suffix(r.out, "Dry run: nothing was written.\n"))
	testing.expect(t, !strings.contains(r.out, "type the last four"))
	// A dry run refuses what the real one would.
	expect_refusal(t, {claim = held_disk, extra = {"--dry-run", "format"}}, 2, "in use")
}

@(test)
refuses_every_other_answer :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	long := strings.repeat("R", 100_000, context.temp_allocator)
	for input in ([]string{"", "\n", "RIAL", "rial\n", "yes\n", "ERIAL\n", "IAL\n", "EXAMPLE1SERIAL\n", "0000\nRIAL\n", "\x00RIAL\n", long}) {
		expect_refusal(t, {input = input}, 1, "not the last four characters")
	}
}

@(test)
refuses_the_disk_the_laptop_runs_from :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for serial in ([]string{"EXAMPLE1SERIAL", "example1serial"}) {
		expect_refusal(t, {input = "RIAL\n", set_name = "--system-serial", set_value = serial}, 1, "the disk the laptop runs from")
	}
}

@(test)
refuses_without_root :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_refusal(t, {input = "RIAL\n", uid = 1000}, 1, "needs root")
}

@(test)
refuses_while_the_lock_is_held_or_no_file :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	@(static) held: linux.Fd
	hold :: proc(t: ^testing.T, dir: string) {
		e: linux.Errno
		held, e = linux.open(fmt.ctprintf("%s/lock", dir), {.RDWR, .CREAT, .CLOEXEC}, {.IRUSR, .IWUSR})
		testing.expect_value(t, e, linux.Errno.NONE)
		testing.expect_value(t, linux.flock(held, {.EX, .NB}), linux.Errno.NONE)
	}
	expect_refusal(t, {input = "RIAL\n", prepare = hold}, 1, "is held")
	linux.close(held)
	expect_refusal(t, {input = "RIAL\n", prepare = proc(t: ^testing.T, dir: string) {
			_ = os.symlink("elsewhere", fmt.tprintf("%s/lock", dir))
		}}, 1, "cannot open the lock file")
}

@(test)
refuses_what_the_guard_refuses :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	in_use := run_case(t, {input = "RIAL\n", guard = "echo 'guard: p1 is mounted at /mnt/old' >&2; exit 2"})
	testing.expect_value(t, in_use.code, 2)
	testing.expect(t, !in_use.wrote)
	testing.expect(t, strings.contains(in_use.err, "p1 is mounted at /mnt/old\n"))

	expect_refusal(t, {input = "RIAL\n", guard = "exit 1"}, 1, "did not find the disk")
	expect_refusal(t, {input = "RIAL\n", guard = "exit 3"}, 1, "did not find the disk")
	expect_refusal(t, {input = "RIAL\n", guard = "kill -9 $$"}, 1, "did not find the disk")
	expect_refusal(t, {input = "RIAL\n", set_name = "--guard", set_value = "/no/such/guard"}, 1, "cannot run the disk guard")
	// An exit of 0 with a path that the writer does not have built in.
	for out in ([]string{":", "echo /dev/nvme1n1", "echo " + DEVICE + "_1", "echo " + DEVICE + "; echo " + DEVICE, "echo ' " + DEVICE + "'"}) {
		expect_refusal(t, {input = "RIAL\n", guard = out}, 1, "the layout is for")
	}
}

@(test)
refuses_a_disk_the_kernel_does_not_give_out :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_refusal(t, {input = "RIAL\n", claim = held_disk}, 2, "in use")
	expect_refusal(t, {input = "RIAL\n", claim = no_disk}, 1, "cannot open")
}

@(test)
checks_the_disk_again_after_the_answer :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// The guard's second answer is another one than its first: the log beside
	// it has two lines by then.
	second :: `n=0; while read -r _; do n=$((n+1)); done < "${0%/*}/guard.log"; [ "$n" = 2 ] && `
	expect_refusal(t, {input = "RIAL\n", guard = second + "exit 2; " + GUARD_OK}, 2, "in use")
	expect_refusal(t, {input = "RIAL\n", guard = second + "{ echo /dev/disk/by-id/nvme-other; exit 0; }; " + GUARD_OK}, 1, "the layout is for")
}

@(test)
refuses_a_mapping_of_the_new_name :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_refusal(t, {input = "RIAL\n", prepare = proc(t: ^testing.T, dir: string) {
			// As udev has it, a link, and here one that points nowhere.
			testing.expect_value(t, os.symlink("../dm-9", fmt.tprintf("%s/mapper/rescue", dir)), nil)
		}}, 1, "the new volume needs that name")
}

@(test)
refuses_a_disk_too_small_or_of_unknown_size :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// 41 GiB and the table's 2 MiB: one byte less is too small.
	expect_refusal(t, {input = "RIAL\n", lsblk_size = "echo 44025511935"}, 1, "the layout needs 44025511936")
	enough := run_case(t, {input = "RIAL\n", lsblk_size = "echo 44025511936"})
	testing.expect_value(t, enough.code, 0)
	for size in ([]string{"exit 1", ":", "echo 0", "echo -5", "echo 2T", "echo 1; echo 2"}) {
		expect_refusal(t, {input = "RIAL\n", lsblk_size = size}, 1, "how large")
	}
}

@(test)
says_when_the_formatting_failed :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for writer in ([]string{"exit 1", "exit 2", "kill -9 $$"}) {
		r := run_case(t, {input = "RIAL\n", writer = writer})
		testing.expect_value(t, r.code, 4)
		testing.expect(t, r.wrote)
		testing.expect(t, strings.contains(r.err, "half written"))
		testing.expect(t, !strings.contains(r.out, "Done"))
	}
	expect_refusal(t, {input = "RIAL\n", set_name = "--format-program", set_value = "/no/such/program"}, 1, "cannot start")
}

@(test)
bad_usage :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for extra in ([][]string {
			{"--dry-run"},
			{"format", "format"},
			{"format", "--dry-run", "--dry-run"},
			{"format", "/dev/nvme1n1"},
			{"format", "nvme1n1"},
			{"erase"},
			{"format", "--yes"},
			{"format", ""},
			// What is built in cannot be given again.
			{"format", "--serial", "EXAMPLE0SERIAL"},
			{"format", "--device", "/dev/nvme1n1"},
			{"format", "--system-serial", "X"},
			{"format", "--model"},
		}) {
		expect_refusal(t, {input = "RIAL\n", extra = extra}, 3, "ravnix-second-disk: ")
	}
	for extra in ([][]string {
			{"format", "--partition", "x=1G"},
			{"--partition", "x=1G", "format"},
			{"--partition", "x=100%", "format"},
		}) {
		expect_refusal(t, {input = "RIAL\n", extra = extra}, 3, "--partition is built into the command")
	}
	for partition in ([]string{"x", "x=G", "x=0G", "x=12", "x=-1G", "=1G", "x=99999999999999999999G", "x="}) {
		expect_refusal(t, {input = "RIAL\n", set_name = "--partition", set_value = partition}, 3, "LABEL=SIZE")
	}
	for name in ([]string{"--model", "--serial", "--system-serial", "--device", "--mapping", "--guard", "--format-program", "--partition"}) {
		expect_refusal(t, {input = "RIAL\n", set_name = name}, 3, "is missing")
	}
	for device in ([]string{"/dev/nvme1n1", "nvme1n1", "/dev/disk/by-id/", "/dev/disk/by-id/..", "/dev/disk/by-id/../../nvme1n1", "/dev/disk/by-partlabel/disk-second-ESP"}) {
		expect_refusal(t, {input = "RIAL\n", set_name = "--device", set_value = device}, 3, "no path under /dev/disk/by-id/")
	}
	expect_refusal(t, {input = "RIAL\n", set_name = "--serial", set_value = "ABC"}, 3, "shorter than the four")
	expect_refusal(t, {input = "RIAL\n", set_name = "--mapping", set_value = "../sda"}, 3, "is no name")
	expect_refusal(t, {input = "RIAL\n", set_name = "--guard", set_value = "guard"}, 3, "absolute path")
}

@(test)
a_partition_takes_the_rest_of_the_disk :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {input = "RIAL\n", set_name = "--partition", set_value = "disk-second-all=100%"})
	testing.expect_value(t, r.code, 0)
	testing.expect(t, strings.contains(r.out, "  disk-second-all 100%\n") && !strings.contains(r.out, "unallocated"))
	for size in ([]string{"x=99%", "x=100", "x=%", "x=1100%", "=100%"}) {
		expect_refusal(t, {input = "RIAL\n", set_name = "--partition", set_value = size}, 3, "LABEL=SIZE")
	}
}

@(test)
install_rescue_runs_the_installer_and_leaves_the_date :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	before := time.time_to_unix(time.now())
	r := run_case(t, {rescue_disk = DEVICE + "\n", input = "pass phrase\n", installer = "IFS= read -r p; echo \"got <$p>\""})
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.err, "")
	testing.expect(t, !r.wrote)
	testing.expect_value(t, r.installed, "DIR/system\n")
	testing.expect(t, strings.contains(r.out, "got <pass phrase>\n"))
	at, is_number := strconv.parse_i64(strings.trim_suffix(r.stamp, "\n"))
	testing.expectf(t, is_number && before <= at && at <= time.time_to_unix(time.now()), "the stamp is %q", r.stamp)

	// A directory that the owner made for root alone: run_case looks at its
	// mode.
	r = run_case(t, {rescue_disk = DEVICE, prepare = proc(t: ^testing.T, dir: string) {
			closed := fmt.tprintf("%s/state/ravnix", dir)
			testing.expect_value(t, os.make_directory_all(closed), nil)
			testing.expect_value(t, os.chmod(closed, os.perm(0o700)), nil)
		}})
	testing.expect_value(t, r.code, 0)
	testing.expect(t, r.stamp != "")
}

@(test)
install_rescue_refuses_what_format_refuses :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_refusal(t, {rescue_disk = DEVICE, uid = 1000}, 1, "needs root")
	expect_refusal(t, {rescue_disk = DEVICE, set_name = "--system-serial", set_value = "EXAMPLE1SERIAL"}, 1, "the disk the laptop runs from")
	expect_refusal(t, {rescue_disk = DEVICE, guard = "exit 1"}, 1, "did not find the disk")
	expect_refusal(t, {rescue_disk = DEVICE, guard = "exit 2"}, 2, "in use")
	expect_refusal(t, {rescue_disk = DEVICE, claim = held_disk}, 2, "in use")
	expect_refusal(t, {rescue_disk = DEVICE, prepare = proc(t: ^testing.T, dir: string) {
			testing.expect_value(t, os.symlink("../dm-9", fmt.tprintf("%s/mapper/rescue", dir)), nil)
		}}, 1, "needs that name")
	expect_refusal(t, {rescue_disk = DEVICE, set_name = "--install-program", set_value = "/no/such/program"}, 1, "cannot start")
}

@(test)
install_rescue_refuses_another_system_and_another_layout :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_refusal(t, {rescue_disk = "-"}, 1, "no rescue system")
	for disk in ([]string{"\n", "/dev/disk/by-id/nvme-Example_SSD_1TB_EXAMPLE0SERIAL\n", DEVICE + "\n" + DEVICE}) {
		expect_refusal(t, {rescue_disk = disk}, 1, "is the rescue system for")
	}
	for labels in ([]string{":", "echo disk-second-ESP", "exit 1", "echo disk-huginn-ESP"}) {
		expect_refusal(t, {rescue_disk = DEVICE, labels = labels}, 1, "run ravnix-second-disk format first")
	}
}

@(test)
a_failed_installation_leaves_no_date :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for installer in ([]string{"exit 1", "kill -9 $$"}) {
		r := run_case(t, {rescue_disk = DEVICE, installer = installer})
		testing.expect_value(t, r.code, 4)
		testing.expect_value(t, r.stamp, "")
		testing.expect(t, strings.contains(r.err, "the installation failed"))
	}
	// Installed, and the date cannot be written.
	r := run_case(t, {rescue_disk = DEVICE, prepare = proc(t: ^testing.T, dir: string) {
			testing.expect_value(t, os.write_entire_file(fmt.tprintf("%s/state", dir), "a file"), nil)
		}})
	testing.expect_value(t, r.code, 4)
	testing.expect(t, strings.contains(r.err, "is installed, but its date is not"))
}

@(test)
install_rescue_usage :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for extra in ([][]string {
			{"install-rescue"},
			{"install-rescue", ""},
			{"install-rescue", "result"},
			{"install-rescue", "/a", "format"},
			{"install-rescue", "/a", "install-rescue", "/b"},
			{"install-rescue", "/a", "--dry-run"},
			{"install-rescue", "/a", "/b"},
			{"install-rescue", "/a", "--install-program", "/b"},
		}) {
		expect_refusal(t, {extra = extra}, 3, "ravnix-second-disk: ")
	}
	expect_refusal(t, {rescue_disk = DEVICE, set_name = "--install-program"}, 3, "is missing")
	expect_refusal(t, {rescue_disk = DEVICE, set_name = "--install-program", set_value = "x"}, 3, "absolute path")
}

@(test)
help_needs_nothing :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {uid = 1000, extra = {"--help"}})
	testing.expect_value(t, r.code, 0)
	testing.expect(t, strings.has_prefix(r.out, "usage: ravnix-second-disk format"))
	testing.expect_value(t, r.guarded, 0)
}
