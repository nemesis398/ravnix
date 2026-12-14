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

// The newest backup and an older one, as restic ls names them in its first line.
NEW_ID :: "4e3c000000000000000000000000000000000000000000000000000000000001"
OLD_ID :: "01d0000000000000000000000000000000000000000000000000000000000002"
NEW :: `{"time":"2026-12-13T03:00:12.123456789+01:00","paths":["/home/alice"],"id":"` + NEW_ID + `","struct_type":"snapshot"}`
OLD :: `{"time":"2026-11-02T04:05:06Z","paths":["/home/alice"],"id":"` + OLD_ID + `","struct_type":"snapshot"}`

// What restic does by default: it reads both secrets, says them in its log,
// and has the path in both backups.
RESTIC_READS :: `IFS= read -r a < "$3" || :; IFS= read -r p < "$5" || :; echo "secrets <$a> <$p> env ${RESTIC_PASSWORD-none}" >> "$D/log"; `
RESTIC_OK :: RESTIC_READS + `case "$6" in ls) case "$9" in latest) echo '` + NEW + `' ;; *) echo '` + OLD + `' ;; esac; echo '{"path":1}' ;; *) echo "restic did $6" ;; esac`

// One run: what the programs do beyond the note in the log, the input, and
// what is different from a machine where all is right.
Case :: struct {
	args:                                                 []string,
	input:                                                string,
	guard, cryptsetup, mount, umount, restic, erase:      string,
	install:                                              string,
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
	config := c.config if c.config != "" else CONFIG
	config, _ = strings.replace_all(config, "DIR", dir)
	config, _ = strings.replace_all(config, "REPOSITORY", c.repository)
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
			lock = at(dir, "lock"),
			mapper = at(dir, "mapper"),
			scratch = at(dir, "scratch"),
			isolate = (proc() -> (linux.Fd, bool) {return -1, false}) if c.not_isolated else (proc() -> (linux.Fd, bool) {return -1, true}),
			rejoin = proc(outside: linux.Fd) -> bool {return true},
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
	"flake": "/nix/store/x-source", "flakeDate": "2026-12-13", "host": "huginn", "home": "/home/alice",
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
	r := run_case(t, {args = {"reinstall"}, input = WITHOUT, prepare = hold})
	linux.close(held)
	testing.expect_value(t, r.code, 4)
	testing.expect_value(t, r.log, GUARDED + ERASED + CLOSED)
}

@(test)
open_leaves_nothing_open_when_it_fails :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	wrong := refused(t, {args = {"open"}, cryptsetup = "exit 2"}, 1, "did not open")
	testing.expect(t, !strings.contains(wrong.log, "mount"))
	// Without the root there is nothing to show.
	root := refused(t, {args = {"open"}, mount = "exit 32"}, 1, "root file system")
	testing.expect(t, strings.has_suffix(root.log, "DIR/huginn\ncryptsetup close cryptroot\n"))
	// Writable, something may have been written: 4.
	r := run_case(t, {args = {"open", "--rw"}, mount = "exit 32", cryptsetup = `[ "$1" = open ]`})
	testing.expect_value(t, r.code, 4)
	has(t, r.err, "still open. To close it: umount -R DIR/huginn && cryptsetup close cryptroot")
}

// A damaged ESP or a lost subvolume is a reason to look at the rest.
@(test)
open_leaves_out_what_it_cannot_mount :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for args in ([][]string{{"open"}, {"open", "--rw"}}) {
		one := run_case(t, {args = args, mount = `case "$*" in *@home*) exit 32 ;; esac`})
		testing.expect_value(t, one.code, 0)
		has(t, one.log, "DIR/huginn/boot\n")
		testing.expect(t, !strings.contains(one.log, "umount"))
		has(t, one.out, "Left out, since it cannot be mounted: DIR/huginn/home\n")
		has(t, one.out, "umount -R DIR/huginn && cryptsetup close cryptroot")
		both := run_case(t, {args = args, mount = `case "$*" in */huginn/*) exit 32 ;; esac`})
		testing.expect_value(t, both.code, 0)
		has(t, both.out, "DIR/huginn/home, DIR/huginn/boot\n")
	}
	whole := run_case(t, {args = {"open"}})
	testing.expect(t, !strings.contains(whole.out, "Left out"))
}

LOCAL_MOUNT :: "mount -t btrfs -o ro,rescue=nologreplay " + BACKUP + " DIR/scratch\n"
FILES :: "--no-cache --repository-file FD --password-file FD "
LOCAL := []string{"restore", "--from", "local", "--path", "/home/alice//a[1]*\\?.txt/", "--to", "DIR/to"}

@(test)
restore_from_the_second_disk :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {args = LOCAL, input = " pass word\n"})
	testing.expect_value(t, r.code, 0)
	secrets :: "secrets <DIR/scratch> < pass word> env none\n"
	testing.expect_value(
		t,
		without_fds(r.log),
		LOCAL_MOUNT +
		"restic " + FILES + "ls --json --no-lock latest /home/alice/a[1]*\\?.txt\n" + secrets +
		"restic " + FILES + "restore " + NEW_ID + " --target DIR/to --overwrite never --include /home/alice/a\\[1]\\*\\\\\\?.txt --no-lock\n" + secrets,
	)
	has(t, r.out, "--overwrite replaces them")
	has(t, r.out, "the backup of 2026-12-13 03:00:12 +01:00 (4e3c0000)")
}

@(test)
restore_takes_an_older_backup :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	older := []string{"restore", "--from", "local", "--snapshot", "01d0", "--to", "DIR/to"}
	r := run_case(t, {args = older, input = "p\n"})
	testing.expect_value(t, r.code, 0)
	has(t, r.log, "ls --json --no-lock 01d0 /\n")
	has(t, r.log, "restore " + OLD_ID + " --target DIR/to")
	has(t, r.out, "the backup of 2026-11-02 04:05:06 UTC (01d00000)")
	gone := refused(t, {args = older, input = "p\n", restic = "echo 'no matching ID' >&2; exit 1"}, 1, "cannot read the backup 01d0")
	has(t, gone.err, "ID")
}

@(test)
snapshots_lists_the_backups :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	local := run_case(t, {args = {"snapshots", "--from", "local"}, input = "pw\n"})
	testing.expect_value(t, local.code, 0)
	testing.expect_value(
		t,
		without_fds(local.log),
		LOCAL_MOUNT + "restic " + FILES + "snapshots --no-lock\nsecrets <DIR/scratch> <pw> env none\n",
	)
	has(t, local.out, "restic did snapshots")
	nas := run_case(t, {args = {"snapshots", "--from", "nas"}, repository = "rest:http://nas.example/h/", input = "\nlogin\nrepo\n"})
	testing.expect_value(t, nas.code, 0)
	has(t, nas.log, "secrets <rest:http://huginn:login@nas.example/h/> <repo> ")
	refused(t, {args = {"snapshots", "--from", "local"}, input = "pw\n", restic = "exit 12"}, 1, "a wrong password")
	testing.expect_value(t, refused(t, {args = {"snapshots", "--from", "local"}, uid = 1000}, 1, "needs root").log, "")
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
	none := refused(t, {args = LOCAL, input = "p\n", restic = "echo '" + NEW + "'"}, 1, "is not in the backup of 2026-12-13 03:00:12 +01:00 (4e3c0000)")
	testing.expect(t, !strings.contains(none.log, "restore " + NEW_ID))
	refused(t, {args = LOCAL, input = "p\n", restic = "echo 'wrong password' >&2; exit 12"}, 1, "restic cannot read the repository")
	refused(t, {args = LOCAL, input = "p\n", restic = "kill -9 $$"}, 1, "restic cannot read the repository")
	// No ID, or one that would be an option.
	for first in ([]string{"", "{}", `{"time":"2026-12-13T03:00:12Z","id":"--target"}`}) {
		lines := fmt.tprintf("echo '%s'; echo '{{}}'", first)
		refused(t, {args = LOCAL, input = "p\n", restic = lines}, 1, "restic cannot read the repository")
	}
}

@(test)
a_long_listing_is_not_read_to_its_end :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	endless :: `case "$6" in ls) echo '` + NEW + `'; while :; do echo '{"path":1}'; done ;; esac`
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
	r := run_case(t, {args = LOCAL, input = "p\n", restic = RESTORE_FAILS + "exit 1 ;; esac"})
	testing.expect_value(t, r.code, 4)
	has(t, r.err, "half-written")
	has(t, r.err, "--overwrite")
}

RESTORE_FAILS :: `case "$6" in ls) echo '` + NEW + `'; echo ;; snapshots) ;; *) `

// Ctrl-C goes to restic and to this program alike, and this one must live to
// say what is left.
@(test)
an_interrupted_restore_says_what_is_left :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {args = LOCAL, input = "p\n", restic = RESTORE_FAILS + "kill -INT $PPID; exit 130 ;; esac"})
	testing.expect_value(t, r.code, 4)
	has(t, r.err, "half-written")
}

ERASED :: "erase --serial EXAMPLE0SERIAL format\n"
INSTALLED :: "install --root DIR/huginn --flake /nix/store/x-source#huginn --no-root-password --no-channel-copy\n"
// The backup is opened, listed and looked into.
SECRETS :: "secrets <DIR/scratch> <pass> env none\n"
OPENED :: LOCAL_MOUNT + "restic " + FILES + "snapshots --no-lock\n" + SECRETS + "restic " + FILES + "ls --json --no-lock %s /home/alice\n" + SECRETS
RESTORED :: LOCAL_MOUNT + "restic " + FILES + "restore %s --target DIR/huginn --overwrite always --include /home/alice --no-lock\n" + SECRETS
PICK :: "local\npass\n\n"
WITHOUT :: "no\nerase without a backup\n"

@(test)
reinstall_goes_through_its_stages :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {args = {"reinstall"}, input = PICK + "RIAL\ny\nyes\n", erase = "read -r a; echo \"erase got $a\""})
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, without_fds(r.log), fmt.tprintf(GUARDED + OPENED + ERASED + INSTALLED + RESTORED + CLOSED, "latest", NEW_ID))
	// Which backup it is stands there before the disk is erased.
	date := strings.index(r.out, "from the backup of 2026-12-13 03:00:12 +01:00 (4e3c0000)")
	testing.expect(t, date >= 0 && date < strings.index(r.out, "erase got RIAL"))
	has(t, r.out, "efibootmgr --create --disk " + DEVICE + " --part 1")
	testing.expect(t, !strings.contains(r.out, "/home/alice is not restored"))
	has(t, r.out, "the rescue system was built, last changed on\n2026-12-13.")
	has(t, r.out, "/var/lib/ravnix")

	config, _ := strings.replace_all(CONFIG, `"flakeDate": "2026-12-13"`, `"flakeDate": ""`, context.temp_allocator)
	undated := run_case(t, {args = {"reinstall"}, config = config, input = WITHOUT + "y\n"})
	has(t, undated.out, "the rescue system was built, the one in\n/etc/ravnix/flake.")

	older := run_case(t, {args = {"reinstall"}, input = "what\nlocal\npass\n01d0\nyes\nwhat\ny\n"})
	testing.expect_value(t, older.code, 0)
	testing.expect_value(t, without_fds(older.log), fmt.tprintf(GUARDED + OPENED + ERASED + INSTALLED + RESTORED + CLOSED, "01d0", OLD_ID))
	has(t, older.out, "the backup of 2026-11-02 04:05:06 UTC (01d00000)")

	not_now := run_case(t, {args = {"reinstall"}, input = PICK + "y\nno\n"})
	testing.expect_value(t, not_now.code, 0)
	testing.expect_value(t, without_fds(not_now.log), fmt.tprintf(GUARDED + OPENED + ERASED + INSTALLED + CLOSED, "latest"))
	has(t, not_now.out, "/home/alice is not restored")

	// What goes wrong after the erase does not say that nothing was written.
	no_lock := run_case(t, {args = {"reinstall"}, input = PICK, erase = "mkdir \"${0%/*}/lock\""})
	testing.expect_value(t, no_lock.code, 4)
	has(t, no_lock.err, "cannot open the lock file")
	testing.expectf(t, !strings.contains(no_lock.err, "Nothing was written"), "stderr: %s", no_lock.err)
}

@(test)
reinstall_erases_nothing_without_a_backup_or_the_sentence :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for input in ([]string{"", "no\n", "no\ny\n", "no\nyes\n", "no\nerase\n", "local\n", "local\npass\n"}) {
		r := refused(t, {args = {"reinstall"}, input = input}, 1, "no backup")
		testing.expect(t, !strings.contains(r.log, "erase "))
	}
	// A disk that is in use or not there is said before any question.
	testing.expect_value(t, refused(t, {args = {"reinstall"}, guard = "exit 2"}, 2, "in use").log, GUARDED)
	testing.expect_value(t, refused(t, {args = {"reinstall"}, guard = "exit 1"}, 1, "did not find").log, GUARDED)
	// A wrong password, a home that is not in it, no such disk, a bad ID.
	for c in ([]Case {
			{restic = "exit 12"},
			{restic = `case "$6" in ls) echo '` + NEW + `' ;; esac`},
			{mount = "exit 32"},
			{no_repository = true},
			{not_isolated = true},
		}) {
		c := c
		c.args = {"reinstall"}
		c.input = PICK + "yes\n"
		testing.expect(t, !strings.contains(refused(t, c, 1, "no backup").log, "erase "))
	}
	testing.expect(t, !strings.contains(refused(t, {args = {"reinstall"}, input = "local\npass\n--target\n\n"}, 1, "is no ID").log, "ls "))

	without := run_case(t, {args = {"reinstall"}, input = WITHOUT + "yes\n"})
	testing.expect_value(t, without.code, 0)
	testing.expect_value(t, without.log, GUARDED + ERASED + INSTALLED + CLOSED)
	has(t, without.out, "/home/alice is not restored")

	// Another try after one that failed.
	again := run_case(t, {args = {"reinstall"}, input = PICK + "\n" + PICK + "y\ny\n", mount = `[ -e "$D/m" ] || { : > "$D/m"; exit 32; }`})
	testing.expect_value(t, again.code, 0)
	testing.expect_value(t, strings.count(again.log, ERASED), 1)
}

@(test)
reinstall_stops_where_it_is_told_to :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// Nothing after an erasing that did not happen, and its exit status.
	for code in ([]int{1, 2, 3, 4}) {
		r := run_case(t, {args = {"reinstall"}, input = WITHOUT + "y\n", erase = fmt.tprintf("exit %d", code)})
		testing.expect_value(t, r.code, code)
		testing.expect_value(t, r.log, GUARDED + ERASED)
	}
	for input in ([]string{"", "\n", "n\n", "local\n"}) {
		r := run_case(t, {args = {"reinstall"}, input = strings.concatenate({WITHOUT, input}, context.temp_allocator)})
		testing.expect_value(t, r.code, 4)
		testing.expect_value(t, r.log, GUARDED + ERASED)
		has(t, r.err, "install --root DIR/huginn --flake /nix/store/x-source#huginn")
	}
	for input in ([]string{"", "another\n", "another\nlocal\n"}) {
		r := run_case(t, {args = {"reinstall"}, input = strings.concatenate({PICK, "y\n", input}, context.temp_allocator)})
		testing.expect_value(t, r.code, 4)
		has(t, r.err, "without its home, and open at DIR/huginn")
		testing.expect(t, !strings.contains(r.log, "umount"))
	}
	open := run_case(t, {args = {"reinstall"}, input = WITHOUT + "y\n", umount = "exit 1"})
	testing.expect_value(t, open.code, 4)
	has(t, open.err, "still open")
}

@(test)
reinstall_tries_again :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := run_case(t, {
		args = {"reinstall"},
		input = PICK + "y\ny\ny\nanother\nlocal\npass\n01d0\nanother\nno\ny\n",
		install = `[ -e "$D/i" ] || { : > "$D/i"; exit 1; }`,
		restic = RESTIC_OK + `; [ "$6" != restore ] || [ -e "$D/s" ] || { : > "$D/s"; exit 1; }`,
	})
	testing.expect_value(t, r.code, 0)
	testing.expect_value(
		t,
		without_fds(r.log),
		fmt.tprintf(GUARDED + OPENED + ERASED + INSTALLED + INSTALLED + RESTORED + OPENED + RESTORED + CLOSED, "latest", NEW_ID, "01d0", OLD_ID),
	)
	has(t, r.err, "half-written")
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
			{"snapshots"},
			{"snapshots", "--from", "usb"},
			{"snapshots", "--from", "local", "--path", "/home"},
			{"snapshots", "--from", "local", "--snapshot", "01d0"},
			{"reinstall", "--from", "local"},
			{"restore", "--from", "local", "--to", "DIR/to", "--snapshot", "--target"},
			{"restore", "--from", "local", "--to", "DIR/to", "--snapshot", "01d0:/home"},
			{"restore", "--from", "local", "--to", "DIR/to", "--snapshot", "yesterday"},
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
