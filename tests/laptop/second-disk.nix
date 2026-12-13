# `ravnix-second-disk format` on the disks of a VM, as the laptop installs it
# (hosts/laptop/second-disk-command.nix): it writes the layout of
# hosts/laptop/second-disk.nix to the second disk, and in every case where it
# should not, nobody writes one sector.
#
# The VM has two NVMe disks of one model, told apart by serial only. Which one
# becomes nvme0n1 is up to the boot, as on the laptop; the test logs the names
# and relies on neither. The first disk holds a running system, mounted
# read-only, so that any write to it changes its hash. The second one holds an
# older system, with a file system, a LUKS volume and swap, and below that the
# remains of a still older one, exactly where the new partitions begin. A USB
# disk carries the new layout's partition labels, as a clone would.
#
# That nothing was written is read from the kernel's counters of each disk,
# which no page cache and no equal content can hide, and from hashes.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  model = "QEMU NVMe Ctrl";
  firstSerial = "EXAMPLE0SERIAL";
  secondSerial = "EXAMPLE1SERIAL";
  first = "/dev/disk/by-id/nvme-QEMU_NVMe_Ctrl_${firstSerial}";
  second = "/dev/disk/by-id/nvme-QEMU_NVMe_Ctrl_${secondSerial}";
  qemuImg = "${pkgs.qemu_test}/bin/qemu-img";
in
pkgs.testers.runNixOSTest {
  name = "laptop-second-disk";
  node.pkgs = lib.mkForce (pkgs.extend self.overlays.default);
  nodes.machine = {
    imports = [
      self.nixosModules.options
      ../../templates/default/me.nix
      ../../hosts/laptop/hide-other-disks.nix
      (import ../../hosts/laptop/second-disk-command.nix { inherit inputs; })
    ];
    ravnix.laptop = {
      diskSerial = lib.mkForce firstSerial;
      secondDisk = lib.mkForce {
        inherit model;
        serial = secondSerial;
      };
    };

    virtualisation = {
      memorySize = 2048;
      cores = 2;
      # The test makes the images before the VM starts.
      qemu.options = [
        "-drive if=none,id=first,format=qcow2,file=$TMPDIR/first.qcow2"
        "-device nvme,serial=${firstSerial},drive=first"
        "-drive if=none,id=second,format=qcow2,file=$TMPDIR/second.qcow2,discard=unmap"
        "-device nvme,serial=${secondSerial},drive=second"
        "-device qemu-xhci,id=ravnixusb"
        "-drive if=none,id=usb,format=qcow2,file=$TMPDIR/usb.qcow2"
        "-device usb-storage,drive=usb,bus=ravnixusb.0,serial=USB0SERIAL"
      ];
    };
    environment.systemPackages = [
      pkgs.cryptsetup
      pkgs.btrfs-progs
      pkgs.gptfdisk
      pkgs.e2fsprogs
      pkgs.lvm2
    ];
  };

  testScript = ''
    import shlex
    import subprocess

    FIRST = "${first}"
    SECOND = "${second}"

    for name, size in [("first", "3G"), ("second", "400G"), ("usb", "64M")]:
        subprocess.run(["${qemuImg}", "create", "-q", "-f", "qcow2", str(machine.state_dir / f"{name}.qcow2"), size], check=True)

    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_until_succeeds(f"test -e {FIRST} && test -e {SECOND}")
    USB = "/dev/" + machine.succeed("lsblk -dnro NAME,TRAN | awk '$2 == \"usb\" { print $1 }'").strip()
    disks = {"first": FIRST, "second": SECOND, "usb": USB}
    for name, dev in disks.items():
        machine.log(f"this boot: {name} is {machine.succeed(f'readlink -f {dev}').strip()}")

    # ext4 would zero its inode tables in the background after the first
    # mount.
    ext4 = "mkfs.ext4 -q -E lazy_itable_init=0,lazy_journal_init=0"

    def luks(dev, passphrase):
        return f"printf {passphrase} | cryptsetup -q luksFormat --type luks2 --pbkdf pbkdf2 --pbkdf-force-iterations 1000 {dev} -"

    # The sectors written to the disk and discarded on it since the boot, and
    # how many writes and discards that were.
    def writes(dev):
        stat = machine.succeed(f"cat /sys/class/block/$(basename $(readlink -f {dev}))/stat").split()
        return [stat[i] for i in (4, 6, 11, 13)]

    # What the disk itself holds: O_DIRECT reads past the page cache.
    def digest(dev, what=""):
        return machine.succeed(f"set -o pipefail; dd if={dev} iflag=direct bs=1M {what} status=none | sha256sum")

    # The second disk where anything could be: the start with both old systems
    # and the first two new partitions, the start of the third, the end.
    def second_digest():
        return [digest(SECOND, what) for what in ("count=2048", "skip=41984 count=64", "skip=409599")]

    def run(answer="", command="ravnix-second-disk format"):
        machine.succeed(f"printf %s {shlex.quote(answer)} > /tmp/answer")
        status, _ = machine.execute(f"{command} < /tmp/answer > /tmp/out 2> /tmp/err")
        out, err = machine.succeed("cat /tmp/out"), machine.succeed("cat /tmp/err")
        machine.log(f"{command}: exit {status}\n{out}{err}")
        return status, out, err

    def refuses(status, says, answer="RIAL\n", command="ravnix-second-disk format"):
        machine.succeed("sync; udevadm settle")
        before = {name: writes(dev) for name, dev in disks.items()}
        got, out, err = run(answer, command)
        machine.succeed("sync; udevadm settle")
        after = {name: writes(dev) for name, dev in disks.items()}
        assert after == before, f"it wrote: {before} became {after}"
        assert got == status, f"exit {got}, not {status}: {err}"
        assert says in err, f"it does not say {says!r}: {err}"
        return out

    # The command as installed, with some of its built-in options changed.
    wrapper = machine.succeed("cat $(readlink -f $(command -v ravnix-second-disk))")
    builtin = shlex.split(next(line for line in wrapper.splitlines() if line.startswith("exec ")))[1:-1]

    def changed(**options):
        args = list(builtin)
        for name, value in options.items():
            args[args.index("--" + name.replace("_", "-")) + 1] = value
        return shlex.join(args) + " format"

    with subtest("the first disk holds the running system, the second an old one over a still older one"):
        machine.succeed(
            f"sgdisk --clear --new=1:0:+256M --typecode=1:EF00 --new=2:0:0 {FIRST}",
            "udevadm settle",
            f"{ext4} -L firstboot {FIRST}-part1",
            luks(f"{FIRST}-part2", "first"),
            f"printf first | cryptsetup open --key-file - {FIRST}-part2 firstroot",
            f"{ext4} -L firstroot /dev/mapper/firstroot",
            "mkdir -p /srv/first /srv/old /srv/new",
            "mount /dev/mapper/firstroot /srv/first && echo 'the running system' > /srv/first/marker && umount /srv/first",
            "cryptsetup close firstroot",
        )
        # The older remains: the layout's own places, with other contents.
        machine.succeed(
            f"sgdisk --clear --new=1:0:+1G --new=2:0:+40G --new=3:0:+300G {SECOND}",
            "udevadm settle",
            f"{ext4} -L stale {SECOND}-part1",
            luks(f"{SECOND}-part2", "stale"),
            f"mkfs.btrfs -q -f -L stale {SECOND}-part3",
            f"sgdisk --zap-all {SECOND}",
            "udevadm settle",
            f"sgdisk --clear --new=1:0:+256M --new=2:0:+512M --new=3:0:+128M --typecode=3:8200 --new=4:0:+32M --typecode=4:8e00 {SECOND}",
            "udevadm settle",
            f"{ext4} -L oldboot {SECOND}-part1",
            luks(f"{SECOND}-part2", "old"),
            f"mkswap -q {SECOND}-part3",
        )
        for offset, kind in [(1025, "crypto_LUKS"), (41985, "btrfs")]:
            found = machine.succeed(f"blkid -p -o value -s TYPE -O {offset * 1024 * 1024} {SECOND}").strip()
            assert found == kind, f"no stale {kind} at {offset} MiB: {found!r}"
        machine.succeed(
            f"sgdisk --clear --new=1:0:+8M --change-name=1:disk-second-ESP --new=2:0:+24M --change-name=2:disk-second-rescue --new=3:0:0 --change-name=3:disk-second-backup {USB}",
            "udevadm settle",
            f"{ext4} -L clone {USB}2",
            # A volume group over both disks, not active: nothing holds the
            # second disk, and removing the group would write to the other one.
            f"vgcreate --yes spanning {SECOND}-part4 {USB}3",
            "udevadm settle; sync",
        )
        first_before, usb_before, second_before = digest(FIRST), digest(USB), second_digest()
        machine.succeed(
            f"printf first | cryptsetup open --readonly --key-file - {FIRST}-part2 firstroot",
            "mount -o ro,noload /dev/mapper/firstroot /srv/first",
        )

    with subtest("a dry run shows the disk and what lies on it, and writes nothing"):
        out = refuses(0, "", answer="", command="ravnix-second-disk format --dry-run")
        for part in ["${model}", "${secondSerial}", "429.5 GB", "oldboot", "crypto_LUKS", "swap", "disk-second-ESP 1G", "disk-second-rescue 40G", "disk-second-backup 300G", "Dry run: nothing was written."]:
            assert part in out, f"the dry run does not show {part!r}: {out}"
        assert "firstboot" not in out and "${firstSerial}" not in out, f"it shows the first disk: {out}"

    with subtest("it refuses without the last four characters of the serial"):
        for answer in ["", "\n", "RIAL", "yes\n", "rial\n", "EXAMPLE1SERIAL\n"]:
            refuses(1, "not the last four characters", answer=answer)

    with subtest("it refuses another disk: the one the laptop runs from, a kernel name, a serial no disk has"):
        refuses(1, "the disk the laptop runs from", command=changed(serial="${firstSerial}", device=FIRST))
        # Even a configuration that does not know the first disk: it is in use.
        refuses(2, "in use", command=changed(serial="${firstSerial}", device=FIRST, system_serial="NOSUCHSERIAL"))
        refuses(1, "the layout is for", command=changed(device=FIRST))
        refuses(1, "did not find the disk", command=changed(serial="NOSUCHSERIAL"))
        kernel = machine.succeed(f"readlink -f {SECOND}").strip()
        refuses(3, "never an argument", command=f"ravnix-second-disk format {kernel}")
        refuses(3, "given twice", command=f"ravnix-second-disk format --device {kernel}")
        refuses(3, "no path under", command=changed(device=kernel))

    with subtest("it refuses without root"):
        refuses(1, "needs root", command="runuser -u nobody -- ravnix-second-disk format")

    with subtest("it refuses while a partition is mounted, for every process or for one alone"):
        machine.succeed(f"mount -o ro,noload {SECOND}-part1 /srv/old")
        refuses(2, "is mounted at /srv/old")
        machine.succeed("umount /srv/old")
        machine.succeed(
            f"systemd-run --unit=alone --property=PrivateMounts=yes --property=Type=notify --property=NotifyAccess=all "
            f"$(command -v sh) -c 'PATH=/run/current-system/sw/bin; mount -o ro,noload {SECOND}-part1 /srv/old && systemd-notify --ready && sleep infinity'"
        )
        machine.fail("findmnt /srv/old")
        refuses(2, "the kernel does not give it out")
        machine.succeed("systemctl stop alone")

    with subtest("it refuses while a LUKS volume on it is open"):
        machine.succeed(f"printf old | cryptsetup open --key-file - {SECOND}-part2 oldroot")
        refuses(2, "oldroot")
        machine.succeed("cryptsetup close oldroot")

    with subtest("it refuses while swap on it is on"):
        machine.succeed(f"swapon {SECOND}-part3")
        refuses(2, "mounted at [SWAP]")
        machine.succeed(f"swapoff {SECOND}-part3")

    with subtest("it refuses while the install's lock is held"):
        machine.succeed("systemd-run --unit=lock $(command -v flock) /run/lock/ravnix-huginn-disk.lock $(command -v sleep) infinity")
        machine.wait_until_fails("flock -n /run/lock/ravnix-huginn-disk.lock true")
        refuses(1, "is held")
        machine.succeed("systemctl stop lock")

    with subtest("it refuses while another volume has the name of the new one"):
        machine.succeed("dmsetup create rescue --table '0 2048 zero'", "udevadm settle")
        refuses(1, "the new volume needs that name")
        machine.succeed("dmsetup remove rescue")

    with subtest("after all refusals the second disk is as it was"):
        assert second_digest() == second_before, "the second disk changed"

    def formatted(passphrase, old):
        # By the start sector: lsblk lists partitions made a moment ago in any
        # order.
        table = machine.succeed(f"udevadm settle; lsblk -bnro START,TYPE,SIZE,FSTYPE,PARTLABEL,LABEL {SECOND}").splitlines()
        rows = [row[1:] for row in sorted((line.split(" ") for line in table), key=lambda row: int(row[0] or 0))]
        gib = 1024**3
        assert rows[1:] == [
            ["part", str(gib), "vfat", "disk-second-ESP", ""],
            ["part", str(40 * gib), "crypto_LUKS", "disk-second-rescue", ""],
            ["part", str(300 * gib), "btrfs", "disk-second-backup", "ravnix-backup"],
        ], f"the second disk holds {rows}"
        machine.succeed(f"sgdisk --verify {SECOND} | grep -F 'No problems found'")
        machine.succeed(f"sgdisk --info=1 {SECOND} | grep -F '(EFI system partition)'")
        machine.succeed(f"cryptsetup luksDump {SECOND}-part2 | grep -x 'Version:\\s*2'")
        machine.fail("test -e /dev/mapper/rescue")
        check = f"cryptsetup open --test-passphrase --key-file - {SECOND}-part2"
        machine.succeed(f"printf %s {shlex.quote(passphrase)} | {check}")
        for other in [old, "disko", "stale"]:
            machine.fail(f"printf %s {shlex.quote(other)} | {check}")
        # What B5 mounts as / is there, and what B4 mounts takes files.
        machine.succeed(
            f"printf %s {shlex.quote(passphrase)} | cryptsetup open --key-file - {SECOND}-part2 look",
            "test \"$(lsblk -nro FSTYPE /dev/mapper/look)\" = btrfs",
            "mount /dev/mapper/look /srv/new && umount /srv/new",
            "cryptsetup close look",
            f"mount {SECOND}-part3 /srv/new && test -z \"$(ls /srv/new)\" && echo new > /srv/new/file && umount /srv/new",
            f"mount {SECOND}-part1 /srv/new && test -z \"$(ls /srv/new)\" && umount /srv/new",
        )
        for n in (1, 2, 3):
            assert "UDISKS_IGNORE=1" in machine.succeed(f"udevadm info --query=property --name={SECOND}-part{n}").splitlines(), f"udisks shows partition {n}"

    with subtest("after the four characters it writes the layout, and the passphrase is the one typed"):
        # With disko's own test variable set, whose passphrase is known. It is
        # the first run that writes, so it meets the remains of both systems.
        status, out, err = run("RIAL\nein längerer Satz\nein längerer Satz\n", command="IN_DISKO_TEST=1 ravnix-second-disk format")
        assert status == 0, f"exit {status}: {err}"
        assert "Done" in out, out
        formatted("ein längerer Satz", "old")

    with subtest("it refuses its own result while that is in use"):
        machine.succeed(f"mount -o ro {SECOND}-part3 /srv/new")
        refuses(2, "is mounted at /srv/new")
        machine.succeed("umount /srv/new")

    with subtest("a passphrase mistyped three times ends it, with nothing left open"):
        status, out, err = run("RIAL\na\nb\nc\nd\ne\nf\n")
        assert status == 4 and "half written" in err, f"exit {status}: {err}"
        machine.fail("test -e /dev/mapper/rescue")
        machine.succeed("flock -n /run/lock/ravnix-huginn-disk.lock true")

    with subtest("a half-written disk is formatted again"):
        status, out, err = run("RIAL\nanother one\nanother one\n")
        assert status == 0, f"exit {status}: {err}"
        formatted("another one", "ein längerer Satz")

    with subtest("the first disk and the USB disk are byte for byte as they were"):
        machine.succeed("test \"$(cat /srv/first/marker)\" = 'the running system'", "umount /srv/first", "cryptsetup close firstroot", "sync")
        assert digest(FIRST) == first_before, "the first disk changed"
        assert digest(USB) == usb_before, "the USB disk changed"
  '';
}
