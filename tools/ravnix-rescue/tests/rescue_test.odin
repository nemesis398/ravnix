// The tests of ravnix-rescue: every refusal, what each command runs and in
// which order, and that a typed password is in no argument. All programs are
// scripts, which note each run in one log. tests/rescue/system.nix has the
// real ones, on the disks of a VM.
package ravnix_rescue_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:sys/posix"
import "core:testing"
import "core:thread"
import "core:time"
import tool ".."

FAKE :: #directory + "/testdata/fake-program"
DEVICE :: "/dev/disk/by-id/nvme-Example_SSD_1TB_EXAMPLE0SERIAL"
BACKUP :: "/dev/disk/by-id/nvme-Example_SSD_2TB_EXAMPLE1SERIAL-part3"

// What restic does by default: it reads both secrets, says them in its log,
// and has the path.
RESTIC_READS :: `IFS= read -r a < "$3" || :; IFS= read -r p < "$5" || :; echo "secrets <$a> <$p> env ${RESTIC_PASSWORD-none}" >> "$D/log"; `
RESTIC_OK :: RESTIC_READS + `case "$6" in ls) echo '{"snapshot":1}'; echo '{"path":1}' ;; *) echo restored ;; esac`

// One run: what the programs do beyond the note in the log, the input, and
// what is different from a machine where all is right.
Case :: struct {
	args:                                                 []string,
	input:                                                string,
	guard, cryptsetup, mount, umount, restic, erase:      string,
	install, self:                                        string,
	// Replaces the configuration's text.
	config:                                               string,
	repository:                                           string,
	uid:                                                  int,
	not_isolated, no_repository:                          bool,
	prepare:                                              proc(t: ^testing.T, dir: string),
}

Ran :: struct {
	code:          int,
	out, err, log: string,
}

run_case :: proc(t: ^testing.T, c: Case) -> (r: Ran) {
	context.allocator = context.temp_allocator
	dir, derr := os.make_directory_temp("", "rescue-test-*", context.allocator)
	testing.expect_value(t, derr, nil)
	defer os.remove_all(dir)
	at :: proc(dir, name: string) -> string {return strings.concatenate({dir, "/", name})}

	scripts := [?][3]string {
		{"guard", c.guard, "echo " + DEVICE},
		{"cryptsetup", c.cryptsetup, ":"},
		{"mount", c.mount, ":"},
		{"umount", c.umount, ":"},
		{"restic", c.restic, RESTIC_OK},
		{"erase", c.erase, ":"},
		{"install", c.install, ":"},
		{"self", c.self, ":"},
	}
	for s in scripts {
		testing.expect_value(t, os.symlink(FAKE, at(dir, s[0])), nil)
		body := s[1] if s[1] != "" else s[2]
		text := fmt.aprintf("D='%s'; echo \"%s $*\" >> \"$D/log\"\n%s\n", dir, s[0], body)
		testing.expect_value(t, os.write_entire_file(at(dir, strings.concatenate({s[0], ".sh"})), text), nil)
	}
	for d in ([]string{"mapper", "to", "scratch"}) {
		testing.expect_value(t, os.make_directory(at(dir, d)), nil)
	}
	if !c.no_repository {
		testing.expect_value(t, os.write_entire_file(at(dir, "scratch/config"), ""), nil)
	}
	testing.expect_value(t, os.write_entire_file(at(dir, "stdin"), c.input), nil)
	config := c.config
	if config == "" {
		config, _ = strings.replace_all(CONFIG, "DIR", dir)
		config, _ = strings.replace_all(config, "REPOSITORY", c.repository)
	}
	testing.expect_value(t, os.write_entire_file(at(dir, "config"), config), nil)
	if c.prepare != nil {
		c.prepare(t, dir)
	}

	args := make([dynamic]string)
	append(&args, "--config", at(dir, "config"))
	for a in c.args {
		with_dir, _ := strings.replace_all(a, "DIR", dir)
		append(&args, with_dir)
	}
	stdin, _ := os.open(at(dir, "stdin"))
	out, _ := os.create(at(dir, "stdout"))
	errf, _ := os.create(at(dir, "stderr"))
	r.code = tool.run(
		args[:],
		{
			uid = c.uid,
			self = at(dir, "self"),
			lock = at(dir, "lock"),
			mapper = at(dir, "mapper"),
			scratch = at(dir, "scratch"),
			isolate = (proc() -> bool {return false}) if c.not_isolated else (proc() -> bool {return true}),
			stdin = stdin,
			out = out,
			errf = errf,
		},
	)
	os.close(stdin)
	os.close(out)
	os.close(errf)
	read :: proc(dir, name: string) -> string {
		data, _ := os.read_entire_file(strings.concatenate({dir, "/", name}), context.allocator)
		text, _ := strings.replace_all(string(data), dir, "DIR")
		return text
	}
	r.out, r.err, r.log = read(dir, "stdout"), read(dir, "stderr"), read(dir, "log")
	return
}

CONFIG :: `{
	"model": "Example SSD 1TB", "serial": "EXAMPLE0SERIAL",
	"device": "` + DEVICE + `", "partition": "` + DEVICE + `-part2", "mapping": "cryptroot",
	"mountPoint": "DIR/huginn",
	"mounts": [
		{"source": "/dev/mapper/cryptroot", "target": "", "type": "btrfs", "options": "subvol=@"},
		{"source": "/dev/mapper/cryptroot", "target": "/home", "type": "btrfs", "options": "subvol=@home"},
		{"source": "` + DEVICE + `-part1", "target": "/boot", "type": "vfat", "options": "umask=0077"}
	],
	"backup": "` + BACKUP + `",
	"repository": "REPOSITORY", "login": "huginn",
	"flake": "/nix/store/x-source", "host": "huginn", "home": "/home/alice",
	"erase": ["DIR/erase", "--serial", "EXAMPLE0SERIAL", "format"],
	"guard": "DIR/guard", "cryptsetup": "DIR/cryptsetup", "mount": "DIR/mount", "umount": "DIR/umount",
	"restic": "DIR/restic", "nixosInstall": "DIR/install"
}`

GUARDED :: "guard --model Example SSD 1TB --serial EXAMPLE0SERIAL --print-device\n"
RO :: ",ro,rescue=nologreplay /dev/mapper/cryptroot DIR/huginn"
CLOSED :: "umount -R DIR/huginn\ncryptsetup close cryptroot\n"

has :: proc(t: ^testing.T, text, part: string, loc := #caller_location) {
	testing.expectf(t, strings.contains(text, part), "no %q in: %s", part, text, loc = loc)
}

@(private = "file")
refused :: proc(t: ^testing.T, c: Case, code: int, says: string, loc := #caller_location) -> Ran {
	r := run_case(t, c)
	testing.expect_value(t, r.code, code, loc)
	has(t, r.err, says, loc)
	if code != 3 {
		testing.expectf(t, strings.has_suffix(r.err, ". Nothing was written.\n"), "stderr: %s", r.err, loc = loc)
	}
	return r
}

@(test)
open_mounts_everything_read_only :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {args = {"open"}, input = "pass phrase\n", cryptsetup = "IFS= read -r p; echo \"got <$p>\""})
	testing.expect_value(t, r.code, 0)
	testing.expect_value(
		t,
		r.log,
		GUARDED +
		"cryptsetup open --readonly " + DEVICE + "-part2 cryptroot\n" +
		"mount -t btrfs -o subvol=@" + RO + "\n" +
		"mount -t btrfs -o subvol=@home" + RO + "/home\n" +
		"mount -t vfat -o umask=0077,ro " + DEVICE + "-part1 DIR/huginn/boot\n",
	)
	has(t, r.out, "got <pass phrase>")
	has(t, r.out, "read-only")
	has(t, r.out, "umount -R DIR/huginn && cryptsetup close cryptroot")
}

@(test)
open_rw_mounts_writable :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {args = {"open", "--rw"}})
	testing.expect_value(t, r.code, 0)
	has(t, r.log, "cryptsetup open " + DEVICE + "-part2 cryptroot\nmount -t btrfs -o subvol=@ /dev/mapper/cryptroot DIR/huginn\n")
	testing.expect(t, !strings.contains(r.log, ",ro"))
	has(t, r.out, "writable")
}

@(test)
open_refuses_without_the_one_disk :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	open := []string{"open", "--rw"}
	testing.expect_value(t, refused(t, {args = open, uid = 1000}, 1, "needs root").log, "")
	testing.expect_value(t, refused(t, {args = open, guard = "exit 1"}, 1, "did not find").log, GUARDED)
	testing.expect_value(t, refused(t, {args = open, guard = "exit 2"}, 2, "in use").log, GUARDED)
	for out in ([]string{":", "echo /dev/nvme0n1", "echo " + DEVICE + "; echo " + DEVICE}) {
		testing.expect_value(t, refused(t, {args = open, guard = out}, 1, "huginn's disk is").log, GUARDED)
	}
	already := refused(t, {args = open, prepare = proc(t: ^testing.T, dir: string) {
			testing.expect_value(t, os.symlink("../dm-9", fmt.tprintf("%s/mapper/cryptroot", dir)), nil)
		}}, 1, "is open already")
	testing.expect_value(t, already.log, "")
}

@(test)
the_lock_keeps_open_and_the_install_out :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	@(static) held: linux.Fd
	hold :: proc(t: ^testing.T, dir: string) {
		held, _ = linux.open(fmt.ctprintf("%s/lock", dir), {.RDWR, .CREAT, .CLOEXEC}, {.IRUSR, .IWUSR})
		testing.expect_value(t, linux.flock(held, {.EX, .NB}), linux.Errno.NONE)
	}
	testing.expect_value(t, refused(t, {args = {"open"}, prepare = hold}, 1, "is held").log, "")
	linux.close(held)
	// After the erasing, what it left open is closed.
	r := run_case(t, {args = {"reinstall"}, prepare = hold})
	linux.close(held)
	testing.expect_value(t, r.code, 4)
	testing.expect_value(t, r.log, "erase --serial EXAMPLE0SERIAL format\n" + CLOSED)
}

@(test)
open_leaves_nothing_open_when_it_fails :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	wrong := refused(t, {args = {"open"}, cryptsetup = "exit 2"}, 1, "did not open")
	testing.expect(t, !strings.contains(wrong.log, "mount"))
	// The first file system, and one after it.
	first := refused(t, {args = {"open"}, mount = "exit 32"}, 1, "not complete")
	testing.expect(t, strings.has_suffix(first.log, "huginn\ncryptsetup close cryptroot\n"))
	later := `case "$*" in *@home*) exit 32 ;; esac`
	second := refused(t, {args = {"open"}, mount = later}, 1, "not complete")
	testing.expect(t, strings.has_suffix(second.log, CLOSED))
	// Writable, something may have been written: 4.
	r := run_case(t, {args = {"open", "--rw"}, mount = later, umount = "exit 1"})
	testing.expect_value(t, r.code, 4)
	has(t, r.err, "still open. To close it: umount -R DIR/huginn && cryptsetup close cryptroot")
}

LOCAL := []string{"restore", "--from", "local", "--path", "/home/alice//a[1]*\\?.txt/", "--to", "DIR/to"}

@(test)
restore_from_the_second_disk :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {args = LOCAL, input = " pass word\n"})
	testing.expect_value(t, r.code, 0)
	files :: "--no-cache --repository-file FD --password-file FD "
	secrets :: "secrets <DIR/scratch> < pass word> env none\n"
	testing.expect_value(
		t,
		without_fds(r.log),
		"mount -t btrfs -o ro,rescue=nologreplay " + BACKUP + " DIR/scratch\n" +
		"restic " + files + "ls --json --no-lock latest /home/alice/a[1]*\\?.txt\n" + secrets +
		"restic " + files + "restore latest --target DIR/to --overwrite never --include /home/alice/a\\[1]\\*\\\\\\?.txt --no-lock\n" + secrets,
	)
	has(t, r.out, "--overwrite replaces them")
}

// The numbers of the pipes depend on the other tests that run.
without_fds :: proc(log: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	rest := log
	for {
		i := strings.index(rest, "/proc/self/fd/")
		if i < 0 {
			break
		}
		strings.write_string(&b, rest[:i])
		strings.write_string(&b, "FD")
		rest = strings.trim_left(rest[i + len("/proc/self/fd/"):], "0123456789")
	}
	strings.write_string(&b, rest)
	return strings.to_string(b)
}

@(test)
restore_everything_and_over_what_exists :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for path in ([][]string{{}, {"--path", "/"}, {"--path", "/./"}}) {
		args := make([dynamic]string, context.temp_allocator)
		append(&args, "restore", "--from", "local", "--to", "DIR/to", "--overwrite")
		append(&args, ..path)
		r := run_case(t, {args = args[:], input = "p\n"})
		testing.expect_value(t, r.code, 0)
		has(t, r.log, "latest /\n")
		has(t, r.log, "--overwrite always --no-lock\n")
		testing.expect(t, !strings.contains(r.out, "replaces them"))
	}
}

@(test)
restore_from_the_nas_asks_for_what_is_missing :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	args := []string{"restore", "--from", "nas", "--path", "/home/alice", "--to", "DIR/to"}
	asked := run_case(t, {args = args, input = "rest:https://nas.example:8000/huginn/\nal ice\np@ss/w:rd%\nrepo\n"})
	testing.expect_value(t, asked.code, 0)
	has(t, asked.log, "secrets <rest:https://al%20ice:p%40ss%2Fw%3Ard%25@nas.example:8000/huginn/> <repo> ")
	testing.expect(t, !strings.contains(asked.log, "mount"))
	// It sets restic's lock there.
	testing.expect_value(t, strings.count(asked.log, "--no-lock"), 1)
	for line in strings.split_lines(asked.log, context.temp_allocator) {
		testing.expect(t, strings.has_prefix(line, "secrets ") || !strings.contains(line, "w:rd") && !strings.contains(line, "w%3Ard"))
	}

	configured := run_case(t, {args = args, repository = "rest:http://nas.example/h/", input = "\nlogin pass\nrepo\n"})
	testing.expect_value(t, configured.code, 0)
	has(t, configured.log, "secrets <rest:http://huginn:login%20pass@nas.example/h/> <repo> ")

	for input in ([]string{"", "\n", "/srv/repo\n", "rest:ftp://x/\n", "rest:https:///x\n", "rest:https://u:p@nas/x/\n", "sftp:nas:/x\n"}) {
		testing.expect_value(t, refused(t, {args = args, input = input}, 1, "no address of a rest-server").log, "")
	}
	for input in ([]string{"", "\n", "\n\n", "\npass\n", "\npass\n\n"}) {
		testing.expect_value(t, refused(t, {args = args, repository = "rest:http://nas/h/", input = input}, 1, "there is no").log, "")
	}
}

@(test)
restore_says_when_there_is_nothing_to_restore :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	none := refused(t, {args = LOCAL, input = "p\n", restic = `echo '{"snapshot":1}'`}, 1, "is not in the newest backup")
	testing.expect(t, !strings.contains(none.log, "restore latest"))
	refused(t, {args = LOCAL, input = "p\n", restic = "echo 'wrong password' >&2; exit 12"}, 1, "restic cannot read the repository")
	refused(t, {args = LOCAL, input = "p\n", restic = "kill -9 $$"}, 1, "restic cannot read the repository")
}

@(test)
a_long_listing_is_not_read_to_its_end :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	endless :: `case "$6" in ls) while :; do echo '{"path":1}'; done ;; esac`
	r := run_case(t, {args = LOCAL, input = "p\n", restic = endless})
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.err, "")
}

@(test)
restore_refuses_before_it_reads :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for to in ([]string{"DIR/none", "DIR/stdin"}) {
		r := refused(t, {args = {"restore", "--from", "local", "--to", to}, input = "p\n"}, 1, "is no directory")
		testing.expect_value(t, r.log, "")
	}
	testing.expect_value(t, refused(t, {args = LOCAL, input = "p\n", not_isolated = true}, 1, "mount namespace").log, "")
	refused(t, {args = LOCAL, input = "p\n", mount = "exit 32"}, 1, "cannot mount the backup partition")
	refused(t, {args = LOCAL, input = "p\n", no_repository = true}, 1, "no restic repository")
	long := strings.repeat("p", 5000, context.temp_allocator)
	for input in ([]string{"", "\n", "no newline", long}) {
		testing.expect(t, !strings.contains(refused(t, {args = LOCAL, input = input}, 1, "there is no password").log, "restic"))
	}
}

@(test)
a_failed_restore_is_no_success :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {args = LOCAL, input = "p\n", restic = `case "$6" in ls) echo; echo ;; *) exit 1 ;; esac`})
	testing.expect_value(t, r.code, 4)
	has(t, r.err, "may hold a part of it")
}

ERASED :: "erase --serial EXAMPLE0SERIAL format\n"
INSTALLED :: "install --root DIR/huginn --flake /nix/store/x-source#huginn --no-root-password --no-channel-copy\n"
RESTORED :: "self --config DIR/config restore --from %s --path /home/alice --to DIR/huginn\n"

@(test)
reinstall_goes_through_its_stages :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {
		args = {"reinstall"},
		input = "RIAL\ny\nlocal\npass\n",
		erase = "read -r a; echo \"erase got $a\"",
		self = "read -r a; echo \"restore got $a\"",
	})
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.log, fmt.tprintf(ERASED + INSTALLED + RESTORED + CLOSED, "local"))
	has(t, r.out, "erase got RIAL")
	has(t, r.out, "restore got pass")
	has(t, r.out, "efibootmgr --create --disk " + DEVICE + " --part 1")

	without := run_case(t, {args = {"reinstall"}, input = "yes\nwhat\nno\n"})
	testing.expect_value(t, without.code, 0)
	testing.expect_value(t, without.log, ERASED + INSTALLED + CLOSED)
}

@(test)
reinstall_stops_where_it_is_told_to :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// Nothing after an erasing that did not happen, and its exit status.
	for code in ([]int{1, 2, 3, 4}) {
		r := run_case(t, {args = {"reinstall"}, input = "y\nno\n", erase = fmt.tprintf("exit %d", code)})
		testing.expect_value(t, r.code, code)
		testing.expect_value(t, r.log, ERASED)
	}
	for input in ([]string{"", "\n", "n\n", "local\n"}) {
		r := run_case(t, {args = {"reinstall"}, input = input})
		testing.expect_value(t, r.code, 4)
		testing.expect_value(t, r.log, ERASED)
		has(t, r.err, "install --root DIR/huginn --flake /nix/store/x-source#huginn")
	}
	r := run_case(t, {args = {"reinstall"}, input = "y\n"})
	testing.expect_value(t, r.code, 4)
	has(t, r.err, "without its home, and open at DIR/huginn")
	open := run_case(t, {args = {"reinstall"}, input = "y\nno\n", umount = "exit 1"})
	testing.expect_value(t, open.code, 4)
	has(t, open.err, "still open")
}

@(test)
reinstall_tries_again :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {
		args = {"reinstall"},
		input = "y\ny\nnas\nlocal\n",
		install = `[ -e "$D/i" ] || { : > "$D/i"; exit 1; }`,
		self = `[ -e "$D/s" ] || { : > "$D/s"; exit 1; }`,
	})
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.log, fmt.tprintf(ERASED + INSTALLED + INSTALLED + RESTORED + RESTORED + CLOSED, "nas", "local"))
}

@(test)
bad_usage :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for args in ([][]string {
			{},
			{"close"},
			{"open", "reinstall"},
			{"open", "/dev/nvme0n1"},
			{"open", "--rw", "--rw"},
			{"open", "--from", "local"},
			{"open", "--overwrite"},
			{"reinstall", "--rw"},
			{"reinstall", "--yes"},
			{"reinstall", "--to", "/mnt"},
			{"restore"},
			{"restore", "--from", "local"},
			{"restore", "--to", "DIR/to"},
			{"restore", "--from", "usb", "--to", "DIR/to"},
			{"restore", "--from", "local", "--from", "nas", "--to", "DIR/to"},
			{"restore", "--from", "local", "--to"},
			{"restore", "--from", "local", "--to", ""},
			{"restore", "--from", "local", "--to", "DIR/to", "--rw"},
			{"restore", "--from", "local", "--to", "DIR/to", "--path", "notes"},
			{"restore", "--from", "local", "--to", "DIR/to", "--path", "/home/../etc"},
			{"open", "--config", "DIR/config"},
		}) {
		testing.expect_value(t, refused(t, {args = args, input = "p\n"}, 3, "ravnix-rescue: ").log, "")
	}
}

@(test)
a_bad_configuration :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	guardless, _ := strings.replace_all(CONFIG, `"guard"`, `"other"`, context.temp_allocator)
	eraseless, _ := strings.replace_all(CONFIG, `"erase"`, `"other"`, context.temp_allocator)
	rootless, _ := strings.replace_all(CONFIG, `"target": ""`, `"target": "/nix"`, context.temp_allocator)
	for c in ([][2]string{{"{", "bad JSON"}, {"[]", ""}, {"{}", "model is missing"}, {guardless, "guard is missing"}, {eraseless, "erase is missing"}, {rootless, "the root"}}) {
		testing.expect_value(t, refused(t, {args = {"open"}, config = c[0]}, 3, c[1]).log, "")
	}
	gone := refused(t, {args = {"open"}, prepare = proc(t: ^testing.T, dir: string) {
			_ = os.remove(fmt.tprintf("%s/config", dir))
		}}, 3, "cannot read it")
	testing.expect_value(t, gone.log, "")
}

@(test)
help_needs_nothing :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {args = {"--help"}, uid = 1000, config = "{"})
	testing.expect_value(t, r.code, 0)
	testing.expect(t, strings.has_prefix(r.out, "usage: ravnix-rescue open"))
}

// On a terminal the password is not shown, and the terminal is afterwards as
// it was.
@(test)
a_terminal_does_not_show_the_password :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	master := posix.posix_openpt({.RDWR, .NOCTTY})
	if !testing.expect(t, master >= 0, "no pseudo terminal here") {
		return
	}
	defer posix.close(master)
	posix.grantpt(master)
	posix.unlockpt(master)
	terminal, err := os.open(string(posix.ptsname(master)), {.Read, .Write})
	testing.expect_value(t, err, nil)
	defer os.close(terminal)

	echoes :: proc(f: ^os.File) -> bool {
		s: posix.termios
		posix.tcgetattr(posix.FD(os.fd(f)), &s)
		return .ECHO in s.c_lflag
	}
	testing.expect(t, echoes(terminal))
	typing := thread.create_and_start_with_poly_data2(master, terminal, proc(master: posix.FD, terminal: ^os.File) {
		for _ in 0 ..< 1000 {
			if !echoes(terminal) {
				break
			}
			time.sleep(5 * time.Millisecond)
		}
		text := "pass word\n"
		posix.write(master, raw_data(text), len(text))
	})
	answer, ok := tool.ask_secret({stdin = terminal, out = terminal, errf = terminal}, "Password: ")
	thread.join(typing)
	thread.destroy(typing)
	testing.expect(t, ok)
	testing.expect_value(t, answer, "pass word")
	delete(answer)
	testing.expect(t, echoes(terminal))
	buf: [256]u8
	n := posix.read(master, raw_data(buf[:]), len(buf))
	testing.expect_value(t, string(buf[:max(n, 0)]), "Password: \r\n")
}
