# The local backup (modules/common/backup-local.nix) in a VM: a home, a
# second disk (NVMe) with the backup partition as hosts/laptop/second-disk.nix
# labels it, and a USB disk that becomes its clone. The desktop's and the
# room's programs are stand-ins that log what reaches them.
#
#   - an absent partition, a missing or readable password file, an empty home,
#     a partition that holds something else (many names too) or remains of
#     another file system, a clone on USB alone and a clone beside the real
#     one are each refused with one sentence, and neither disk is written;
#   - the first run creates the repository, also after an init that was cut
#     short. While it runs, the host has nothing mounted, and the login user
#     reads neither the repository nor the password, its cache or its
#     process;
#   - the lock of ravnix-second-disk is held while a run goes on, and while
#     another holds it, nothing is mounted and no alarm is raised;
#   - a killed run leaves nothing mounted, and the next one works;
#   - what is left out is not in the snapshot, ~/Git and ~/Nextcloud are;
#   - old snapshots are pruned, the last 12 stay;
#   - a full partition fails the run and keeps the old snapshots, and the
#     next run has the room again that the failed one took;
#   - a home that lost more than half of its files or bytes fails one run,
#     which like one that could not read every file prunes nothing;
#   - a file that vanishes while restic waits to read it fails nothing, and a
#     FUSE mount that root may not enter fails each run until it is left out;
#   - ravnix-backup-local-gaps with what the real restic says about files
#     that vanish while it runs, that nobody may read, and both, and restic's
#     words about the vanished file are those that common-backup-local-scripts
#     feeds to it (helpers/backup-local/). That needs the VM: the Nix sandbox
#     answers listxattr with ENOTSUP, and restic then notices no vanished file;
#   - a snapshot from a clock that ran ahead is not the newest one;
#   - on battery nothing runs until the newest snapshot is a day old, and a
#     week later the repository is checked again;
#   - a failed run reaches the desktop at once and the room when the vault is
#     open.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  template = import ../../templates/default/me.nix;
  user = template.ravnix.user.username;
  home = "/home/${user}";
  qemuImg = "${pkgs.qemu_test}/bin/qemu-img";

  # What the watcher of the user calls.
  fakeNotifySend = pkgs.writeShellScriptBin "notify-send" ''
    printf '%s\n' "$*" >>/tmp/desktop
  '';
  fakeRavnixNotify = pkgs.writeShellScriptBin "ravnix-notify" ''
    [ -e /tmp/unlocked ] || exit 75
    { printf '%s\n' "$*"; cat; } >>/tmp/room
  '';
  # For the command that writes the password file, as the option shows it.
  fakeRbw = pkgs.writeShellScriptBin "rbw" ''
    case "$1" in
      unlock) ;;
      get) echo local-secret ;;
      *) exit 2 ;;
    esac
  '';
  fakeSudo = pkgs.writeShellScriptBin "sudo" ''
    if [ "$1" = -v ]; then exit 0; fi
    exec "$@"
  '';
in
pkgs.testers.runNixOSTest {
  name = "common-backup-local";

  node.pkgs = lib.mkForce (
    (pkgs.extend self.overlays.default).extend (
      _: prev: {
        libnotify = fakeNotifySend;
        ravnix = prev.ravnix // {
          ravnix-notify = fakeRavnixNotify;
        };
      }
    )
  );

  nodes.machine =
    { config, options, ... }:
    let
      description =
        (options.ravnix.backup.local.type.nestedTypes.elemType.getSubOptions [ ]).passwordFile.description;
      setup = lib.head (lib.splitString "\n```" (lib.elemAt (lib.splitString "```sh\n" description) 1));
    in
    {
      imports = [
        inputs.home-manager.nixosModules.home-manager
        self.nixosModules.options
        ../../templates/default/me.nix
        ../../modules/common/backup-local.nix
      ];
      warnings = lib.mkForce [ ];
      networking.hostName = "machine";
      ravnix.backup.local = {
        partitionLabel = "disk-second-backup";
        exclude = [
          "~/Git/**/node_modules"
          "~/left-out"
        ];
      };
      users.users.${user} = {
        isNormalUser = true;
        linger = true;
      };
      home-manager = {
        useGlobalPkgs = true;
        users.${user}.home.stateVersion = "26.05";
      };
      services.timesyncd.enable = lib.mkForce false;
      # fusermount3, for the user's own mounts.
      programs.fuse.enable = true;

      environment.etc."setup-password".text = setup;
      environment.systemPackages = [
        fakeRbw
        fakeSudo
        pkgs.bindfs
        pkgs.btrfs-progs
        pkgs.gptfdisk
        pkgs.jq
        pkgs.restic
        (import ../../modules/common/backup-local-scripts.nix { inherit lib pkgs; } {
          cfg = config.ravnix.backup.local;
          inherit home;
          host = config.networking.hostName;
        }).gaps
      ];

      virtualisation = {
        memorySize = 2048;
        cores = 2;
        diskSize = 2048;
        qemu.options = [
          "-drive if=none,id=second,format=qcow2,file=$TMPDIR/second.qcow2"
          "-device nvme,serial=EXAMPLE1SERIAL,drive=second"
          "-device qemu-xhci,id=ravnixusb"
          "-drive if=none,id=usb,format=qcow2,file=$TMPDIR/usb.qcow2"
          "-device usb-storage,drive=usb,bus=ravnixusb.0,serial=USB0SERIAL"
        ];
      };
    };

  testScript = ''
    import json
    import subprocess

    UNIT = "ravnix-backup-local"
    LOCK = "/run/lock/ravnix-huginn-disk.lock"
    MOUNT = "/run/ravnix-backup-local"
    STATE = "/var/lib/ravnix-backup-local"
    PASSWORD = "/var/lib/ravnix/local-backup-password"
    USER = "${user}"
    HOME = "${home}"

    for name in ("second", "usb"):
        subprocess.run(["${qemuImg}", "create", "-q", "-f", "qcow2", str(machine.state_dir / f"{name}.qcow2"), "400M"], check=True)

    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit(f"user@$(id -u {USER}).service".replace(f"$(id -u {USER})", machine.succeed(f"id -u {USER}").strip()))
    machine.succeed(f"systemctl is-active {UNIT}.timer")
    # The test starts every run itself, at a time of day with no midnight near.
    machine.succeed(f"systemctl stop {UNIT}.timer", "date -s '2026-01-05 09:00:00'")
    SECOND = "/dev/disk/by-id/nvme-QEMU_NVMe_Ctrl_EXAMPLE1SERIAL"
    machine.wait_until_succeeds(f"test -e {SECOND}")
    USB = "/dev/" + machine.wait_until_succeeds("lsblk -dnro NAME,TRAN | awk '$2 == \"usb\" { print $1; f = 1 } END { exit !f }'").strip()
    PART = f"{SECOND}-part1"

    def status():
        lines = machine.succeed(f"cat {STATE}/status").splitlines()
        return dict(line.split("=", 1) for line in lines)

    def nothing_mounted():
        machine.fail("findmnt -rn -t btrfs")
        machine.fail("grep -l 'ravnix-backup-local\\| btrfs ' /proc/[0-9]*/mountinfo")

    def start():
        machine.succeed(f"systemctl reset-failed {UNIT} || true")
        code, _ = machine.execute(f"systemctl start {UNIT}")
        nothing_mounted()
        return code

    def works():
        assert start() == 0, machine.succeed(f"journalctl -u {UNIT} -n 30 --no-pager")
        found = status()
        assert found["result"] == "ok" and found["message"] == "", found

    # By the unit's name: for a run that ends at once, journald is too late to
    # learn the invocation's ID.
    def journal():
        return machine.succeed(f"journalctl --sync; journalctl _SYSTEMD_UNIT={UNIT}.service -o cat --no-pager")

    # The run fails, and what it says is one sentence, in the journal too.
    def fails(says):
        before = journal()
        assert start() != 0, f"the run did not fail: {says}"
        found = status()
        assert found["result"] == "failed" and says in found["message"], found
        log = journal()
        assert log.count(found["message"]) == before.count(found["message"]) + 1, log

    # Reads the repository as root, past the unit.
    def inspect(command):
        return machine.succeed(
            f"mkdir -p /srv/look && mount -t btrfs -o ro {PART} /srv/look"
            f" && {{ restic --no-lock --no-cache -r /srv/look --password-file {PASSWORD} {command}; r=$?; umount /srv/look; exit $r; }}"
        )

    def snapshots():
        return [s["id"] for s in json.loads(inspect("snapshots --json"))]

    def writes(dev):
        machine.succeed("sync; udevadm settle")
        return machine.succeed(f"cat /sys/class/block/$(basename $(readlink -f {dev}))/stat").split()[4:7:2]

    def partition(dev, label="disk-second-backup"):
        machine.succeed(f"sgdisk --zap-all {dev}; sgdisk --clear --new=1:0:0 --change-name=1:{label} {dev}", "udevadm settle")

    def as_user(command):
        return f"su - {USER} -s /bin/sh -c \"{command}\""

    machine.succeed(as_user(
        "mkdir -p Git/repo/node_modules Nextcloud .cache tagged Steam .local/share/Steam/steamapps .local/share/containers"
        " && echo source > Git/repo/results.go && echo module > Git/repo/node_modules/m"
        " && echo note > Nextcloud/note && echo cached > .cache/c && echo private > private && chmod 200 private"
        " && echo game > .local/share/Steam/steamapps/game && echo image > .local/share/containers/image"
        " && head -c 1M /dev/urandom > bulk"
        " && echo 'Signature: 8a477f597d28d172789f06886806bc55' > tagged/CACHEDIR.TAG && echo t > tagged/t"
    ))

    with subtest("the password file, as the option's description writes it"):
        fails(f"the local backup's password file {PASSWORD} is not there")
        # The state of the user's units lies beside it, so the directory is
        # for everyone to read, whatever the umask.
        machine.succeed("umask 077; bash /etc/setup-password")
        assert machine.succeed("stat -c '%u %a' /var/lib/ravnix") == "0 755\n"
        assert machine.succeed(f"stat -c '%u %a' {PASSWORD}; cat {PASSWORD}") == "0 600\nlocal-secret\n"
        machine.succeed(f"chmod 644 {PASSWORD}")
        fails("not root's with mode 600")
        machine.succeed(f"chmod 600 {PASSWORD}")

    with subtest("an absent partition fails, on the desktop at once and in the room once the vault is open"):
        machine.succeed("rm -f /tmp/desktop")
        fails("disk-second-backup is not there")
        machine.wait_until_succeeds("grep -q 'disk-second-backup is not there' /tmp/desktop", timeout=60)
        watch = f"systemctl --user -M {USER}@ start ravnix-backup-local-watch"
        machine.succeed(watch)
        machine.fail("test -e /tmp/room")
        machine.succeed("touch /tmp/unlocked", watch)
        machine.succeed("grep -q -- '--topic backups' /tmp/room", "grep -q 'disk-second-backup is not there' /tmp/room")
        # Once each.
        machine.succeed("rm /tmp/desktop /tmp/room", watch)
        machine.fail("cat /tmp/desktop /tmp/room | grep 'is not there'")

    with subtest("a partition that holds something else is refused and not touched"):
        partition(SECOND)
        machine.succeed(f"mkfs.ext4 -q -L ravnix-backup {PART}", "udevadm settle")
        before = writes(SECOND)
        fails("is not the backup partition")
        assert writes(SECOND) == before
        machine.succeed(f"wipefs -q -a {PART}", f"mkfs.btrfs -q -f -L other {PART}", "udevadm settle")
        fails("is not the backup partition")
        machine.succeed(
            f"mkfs.btrfs -q -f -L ravnix-backup {PART}", "udevadm settle",
            f"mkdir -p /srv/look && mount {PART} /srv/look && echo mine > /srv/look/file && umount /srv/look",
        )
        fails("holds something other than a restic repository")
        assert machine.succeed(f"mount {PART} /srv/look && ls -A /srv/look && cat /srv/look/file; umount /srv/look") == "file\nmine\n"

    with subtest("many names on it are refused with the same sentence"):
        machine.succeed(
            f"mkfs.btrfs -q -f -L ravnix-backup {PART}", "udevadm settle",
            f"mount {PART} /srv/look && (cd /srv/look && seq -f 'a-name-of-some-length-that-fills-a-pipe-%g' 5000 | xargs touch) && umount /srv/look",
        )
        fails("holds something other than a restic repository")

    with subtest("remains of another file system are named as what may hide the btrfs"):
        # The superblock of an ext4 in front of the btrfs's: libblkid names
        # neither.
        machine.succeed(
            f"wipefs -q -a {PART}", f"mkfs.ext4 -q {PART}", f"dd if={PART} of=/tmp/rest bs=4k count=1 status=none",
            f"mkfs.btrfs -q -f -L ravnix-backup {PART}", f"dd if=/tmp/rest of={PART} conv=notrunc,fsync status=none",
            f"udevadm trigger --settle $(readlink -f {PART})",
        )
        assert machine.succeed(f"lsblk -dnro FSTYPE,LABEL {PART}").strip() == ""
        before = writes(SECOND)
        fails("remains of another file system")
        assert writes(SECOND) == before
        machine.succeed(f"wipefs -q -a {PART}")

    with subtest("while the first run goes on, the user sees nothing, and killing it leaves nothing"):
        # As an init leaves it that was cut short.
        machine.succeed(
            f"mkfs.btrfs -q -f -L ravnix-backup {PART}", "udevadm settle",
            f"mount {PART} /srv/look && touch /srv/look/.ravnix-init && mkdir /srv/look/data /srv/look/keys && umount /srv/look",
        )
        machine.succeed(f"systemctl start --no-block {UNIT}")
        pid = machine.succeed("until p=$(pgrep -f '^restic backup '); do :; done; kill -STOP $p; echo $p").strip()
        machine.succeed(f"nsenter -t {pid} -m test -e {MOUNT}/config")
        machine.fail(f"flock -n {LOCK} true")
        assert "local-secret" not in machine.succeed(f"tr '\\0' ' ' < /proc/{pid}/cmdline; tr '\\0' ' ' < /proc/{pid}/environ")
        capabilities = machine.succeed(f"awk '/^Cap(Prm|Eff|Bnd)/ {{ print $2 }}' /proc/{pid}/status").split()
        assert capabilities == ["0000000000000004"] * 3, f"restic has more than CAP_DAC_READ_SEARCH: {capabilities}"
        machine.fail("findmnt -rn -t btrfs")
        machine.fail(f"test -e {MOUNT}/config")
        for command in (
            f"ls {MOUNT}",
            f"ls /proc/{pid}/root/",
            f"cat /proc/{pid}/environ",
            f"cat {PASSWORD}",
            "ls /var/cache/ravnix-backup-local",
            f"head -c 1 $(readlink -f {PART})",
            f"nsenter -t {pid} -m true",
        ):
            machine.succeed(as_user("true"))
            machine.fail(as_user(command))
        machine.succeed(f"systemctl kill -s KILL {UNIT}")
        machine.wait_until_succeeds(f"systemctl is-failed {UNIT}")
        nothing_mounted()
        machine.succeed(f"flock -n {LOCK} true")
        assert status()["result"] == "failed", status()
        works()

    with subtest("the snapshot holds the home without what can be had again"):
        names = inspect("ls latest").splitlines()
        for name in ("Git/repo/results.go", "Nextcloud/note", "private"):
            assert f"{HOME}/{name}" in names, f"{name} is missing"
        for name in (".cache", "Git/repo/node_modules", ".local/share/Steam/steamapps", ".local/share/containers", "tagged/t"):
            assert f"{HOME}/{name}" not in names, f"{name} is in the snapshot"
        assert int(status()["newest"]) > 0
        machine.succeed(f"test -s {STATE}/checked")

    with subtest("while ravnix-second-disk holds the lock, nothing is mounted and nobody is alarmed"):
        before = writes(SECOND)
        machine.succeed("rm -f /tmp/desktop", f"systemd-run --unit=lock $(command -v flock) {LOCK} $(command -v sleep) infinity")
        machine.wait_until_fails(f"flock -n {LOCK} true")
        assert start() != 0
        found = status()
        assert found["result"] == "busy" and LOCK in found["message"], found
        assert writes(SECOND) == before
        machine.succeed(watch)
        machine.fail("test -e /tmp/desktop")
        machine.succeed("systemctl stop lock")
        works()
        # The lock file is never opened through a link.
        machine.succeed(f"rm {LOCK} && ln -s /run/elsewhere {LOCK}")
        fails("could not be opened")
        machine.fail("test -e /run/elsewhere")
        machine.succeed(f"rm {LOCK}")
        works()
        assert machine.succeed(f"stat -c '%u %a %F' {LOCK}") == "0 600 regular empty file\n"

    with subtest("a wrong password is named"):
        machine.succeed(f"cp -p {PASSWORD} /root/password; echo wrong > {PASSWORD}")
        fails("does not open the repository")
        machine.succeed(f"mv /root/password {PASSWORD}")

    with subtest("an empty home makes no snapshot"):
        kept = snapshots()
        machine.succeed(f"mkdir /srv/empty && mount --bind /srv/empty {HOME}")
        fails("is empty")
        machine.succeed(f"umount {HOME}")
        assert snapshots() == kept

    with subtest("the last 12 stay, older ones of the same day go"):
        # restic lists them by time.
        made = snapshots()
        for _ in range(13):
            works()
            made += [s for s in snapshots() if s not in made]
        # The oldest stays too while the daily, weekly and monthly rules are
        # not full.
        assert snapshots() == made[:1] + made[-12:], (snapshots(), made)

    with subtest("a full partition fails and keeps the old snapshots"):
        kept = snapshots()
        machine.succeed(f"head -c 500M /dev/urandom > {HOME}/big")
        fails("the backup stopped")
        assert snapshots() == kept
        inspect("check")

    with subtest("the run after it has room again for new data"):
        machine.succeed(f"rm {HOME}/big; head -c 40M /dev/urandom > {HOME}/new")
        works()

    # The run saves a snapshot, fails and prunes nothing; the next one is good
    # and prunes again.
    def fails_once(says, between="true"):
        kept = snapshots()
        fails(says)
        now = snapshots()
        assert now[:-1] == kept and len(now) == len(kept) + 1, (kept, now)
        machine.succeed(between)
        works()
        assert len(snapshots()) < len(now) + 1

    with subtest("a home with less than half of its files alarms once"):
        machine.succeed(f"mkdir {HOME}/many && touch {HOME}/many/{{1..60}}")
        works()
        machine.succeed(f"rm -r {HOME}/many")
        fails_once("the home shrank")

    with subtest("a home with less than half of its bytes alarms once"):
        machine.succeed(f"rm {HOME}/new")
        fails_once("the home shrank")

    with subtest("a run that could not read every file prunes nothing"):
        # restic may not read the environment of another process.
        machine.succeed(f"touch {HOME}/unreadable && mount --bind /proc/1/environ {HOME}/unreadable")
        fails_once("some files could not be read", between=f"umount {HOME}/unreadable")

    with subtest("a file that vanishes during the run is no failure, and the run prunes"):
        # Two huge files keep restic's two readers busy, so it waits with the
        # third one open.
        kept = snapshots()
        machine.succeed(as_user("mkdir vanish && truncate -s 8G vanish/1 vanish/2 && touch vanish/3"), f"systemctl start --no-block {UNIT}")
        machine.succeed(
            "until p=$(pgrep -f '^restic backup '); do :; done;"
            f" until [ -n \"$(find /proc/$p/fd -lname {HOME}/vanish/3)\" ]; do :; done;"
            f" kill -STOP $p; rm {HOME}/vanish/3; truncate -s 0 {HOME}/vanish/1 {HOME}/vanish/2; kill -CONT $p",
            timeout=120,
        )
        # Waits for the run that goes on.
        works()
        log = journal()
        assert log.count("were deleted while the backup ran") == 1 and f"{HOME}/vanish/3: no such file or directory" in log, log
        now = snapshots()
        assert now[-1] not in kept and len(now) <= len(kept), (kept, now)
        # What restic had read of the huge files counts as the home's size.
        start()
        works()

    with subtest("gaps reads restic's words about files that vanish or may not be read"):
        # As the user, since root reads a file of mode 000 all the same, and
        # outside the home, which the subtests after this one back up.
        machine.succeed(
            as_user(
                "mkdir /tmp/vanish-cases && cd /tmp/vanish-cases"
                " && bash ${./helpers/backup-local/vanish-cases.sh} ${./helpers/backup-local/vanished.jsonl}"
            ),
            timeout=600,
        )

    with subtest("a mount of the user that root may not enter fails the run, unless it is left out"):
        machine.succeed(as_user("mkdir mount left-out && bindfs --no-allow-other Git left-out"))
        machine.fail(f"ls {HOME}/left-out")
        works()
        machine.succeed(as_user("bindfs --no-allow-other Git mount"))
        fails_once("some files could not be read", between=f"umount {HOME}/mount")
        assert f"{HOME}/mount: permission denied" in journal()
        machine.succeed(f"umount {HOME}/left-out")

    with subtest("a clone on USB is refused, beside the disk and alone"):
        partition(USB)
        machine.succeed(f"dd if={PART} of={USB}1 bs=1M status=none conv=fsync", f"udevadm trigger {USB}1", "udevadm settle")
        before = [writes(SECOND), writes(USB)]
        fails("2 partitions")
        machine.succeed(f"sgdisk --change-name=1:elsewhere {USB}", f"partprobe {USB} || true", "udevadm settle")
        before[1] = writes(USB)
        fails("2 partitions")
        machine.succeed(f"sgdisk --change-name=1:disk-second-backup {USB}", "udevadm settle")
        before[1] = writes(USB)
        machine.succeed(f"echo 1 > /sys/class/block/$(basename $(readlink -f {SECOND}))/device/device/remove")
        machine.wait_until_fails(f"test -e {SECOND}")
        fails("on a USB disk")
        assert writes(USB) == before[1]
        machine.succeed(f"sgdisk --zap-all {USB}", "udevadm settle", "echo 1 > /sys/bus/pci/rescan")
        machine.wait_until_succeeds(f"test -e {PART}")
        machine.succeed("udevadm settle")
        assert writes(SECOND) == ["0", "0"]
        works()

    with subtest("on battery only once a day, and a check of the data once a week"):
        checked = machine.succeed(f"cat {STATE}/checked")
        kept, before = snapshots(), status()
        machine.succeed("modprobe test_power", "echo off > /sys/module/test_power/parameters/ac_online", "echo off > /sys/module/test_power/parameters/usb_online || true", "echo discharging > /sys/module/test_power/parameters/battery_status")
        machine.fail("systemd-ac-power")
        machine.succeed(f"systemctl reset-failed {UNIT} || true", f"systemctl start {UNIT}")
        assert snapshots() == kept and status() == before
        machine.succeed("date -s '+25 hours'")
        works()
        assert snapshots() != kept
        assert machine.succeed(f"cat {STATE}/checked") == checked
        machine.succeed("date -s '+8 days'")
        works()
        assert machine.succeed(f"cat {STATE}/checked") != checked

    with subtest("a snapshot from a clock that ran ahead is not the newest"):
        machine.succeed("date -s '+30 days'")
        works()
        machine.succeed("date -s '-30 days'")
        works()
        ahead = int(status()["newest"]) - int(machine.succeed("date +%s"))
        assert -600 < ahead <= 0, ahead
  '';
}
