# The rescue system from end to end: the laptop installs it on its second
# disk, and it boots from there alone, with nothing but the firmware's
# fallback path to find it by. There it reinstalls the laptop onto an empty
# disk, restores the home from an older one of the two local backups, in a
# second try after one that ended early, opens the new disk read-only and takes
# single files out of both kinds of repository. At the end the reinstalled
# laptop boots.
#
# Two machines, never running at the same time, share the two NVMe disks: the
# laptop, whose own disk is the test framework's, and the empty machine that
# boots from the disks. What the rescue system installs is a small system and
# not the laptop shape, with the laptop's real disk layout; its flake has one
# locked GitHub input that no machine here could fetch, which shows that the
# sources travel with the rescue system.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  model = "QEMU NVMe Ctrl";
  huginnSerial = "EXAMPLE0SERIAL";
  secondSerial = "EXAMPLE1SERIAL";
  huginn = "/dev/disk/by-id/nvme-QEMU_NVMe_Ctrl_${huginnSerial}";
  second = "/dev/disk/by-id/nvme-QEMU_NVMe_Ctrl_${secondSerial}";
  qemuImg = "${pkgs.qemu_test}/bin/qemu-img";

  disks = {
    ravnix.laptop = {
      diskModel = lib.mkForce model;
      diskSerial = lib.mkForce huginnSerial;
      secondDisk = lib.mkForce {
        inherit model;
        serial = secondSerial;
      };
    };
  };
  # What the test driver needs in a system that boots from a disk, and none of
  # the firmware a real machine needs.
  inVm =
    { modulesPath, ... }:
    {
      imports = [
        "${modulesPath}/profiles/qemu-guest.nix"
        "${modulesPath}/testing/test-instrumentation.nix"
      ];
      nixpkgs.hostPlatform = system;
      system.stateVersion = "26.05";
      boot.initrd.availableKernelModules = [ "nvme" ];
      boot.loader.timeout = lib.mkForce 1;
      hardware.enableAllHardware = lib.mkForce false;
      hardware.enableRedistributableFirmware = lib.mkForce false;
      documentation.enable = false;
    };
  systemOf = modules: inputs.nixpkgs.lib.nixosSystem { modules = modules ++ [ inVm ]; };

  small = systemOf [
    inputs.disko.nixosModules.disko
    (import ../../hosts/laptop/disko.nix { device = huginn; })
    {
      networking.hostName = "huginn";
      boot.loader.systemd-boot.enable = true;
      boot.loader.efi.canTouchEfiVariables = false;
      users.users.alice = {
        isNormalUser = true;
        uid = 1000;
      };
    }
  ];

  lock = builtins.fromJSON (builtins.readFile ../../flake.lock);
  # The flake is named source, as Nix names one, or it would copy it and lose
  # its references.
  flakeFiles = {
    "flake.nix" = pkgs.writeText "flake.nix" ''
      {
        inputs.dependency = { url = "github:example/dependency"; flake = false; };
        outputs = { dependency, ... }: {
          nixosConfigurations.huginn.config.system.build.toplevel =
            assert builtins.readDir dependency != { };
            builtins.appendContext "${small.config.system.build.toplevel}" {
              "${small.config.system.build.toplevel}" = { path = true; };
            };
        };
      }
    '';
    "flake.lock" = pkgs.writeText "flake.lock" (
      builtins.toJSON {
        version = 7;
        root = "root";
        nodes = {
          root.inputs.dependency = "dependency";
          dependency = {
            flake = false;
            inherit (lock.nodes.galdr) locked;
            original = {
              type = "github";
              owner = "example";
              repo = "dependency";
            };
          };
        };
      }
    );
  };
  flake = {
    outPath = "${pkgs.runCommand "source" { } (
      "mkdir $out\n"
      + lib.concatStrings (lib.mapAttrsToList (name: file: "cp ${file} $out/${name}\n") flakeFiles)
    )}";
    inputs.dependency = inputs.galdr;
    lastModifiedDate = "20261102030405";
  };

  rescue = systemOf [
    self.nixosModules.rescue
    ../../templates/default/me.nix
    disks
    {
      ravnix.rescue = {
        inherit flake;
        repository = lib.mkForce null;
      };
      environment.systemPackages = [
        pkgs.restic-rest-server
        # chattr, which makes a file that a restore cannot replace.
        pkgs.e2fsprogs
      ];
    }
  ];

  nvme = name: serial: order: [
    "-drive if=none,id=${name},format=qcow2,file=$TMPDIR/${name}.qcow2,discard=unmap"
    "-device nvme,serial=${serial},drive=${name},bootindex=${toString order}"
  ];
  drives = nvme "huginn" huginnSerial 1 ++ nvme "second" secondSerial 2;
in
pkgs.testers.runNixOSTest {
  name = "rescue-system";
  node.pkgs = lib.mkForce (pkgs.extend self.overlays.default);

  nodes.laptop = {
    imports = [
      self.nixosModules.options
      ../../templates/default/me.nix
      (import ../../hosts/laptop/second-disk-command.nix { inherit inputs; })
      disks
    ];
    virtualisation = {
      memorySize = 2048;
      cores = 4;
      useEFIBoot = true;
      # Booted without its boot loader, from the test framework's own disk.
      qemu.options = map (lib.replaceStrings [ ",bootindex=1" ",bootindex=2" ] [ "" "" ]) drives;
      additionalPaths = [ rescue.config.system.build.toplevel ];
    };
    environment.systemPackages = [
      pkgs.restic
      pkgs.btrfs-progs
      pkgs.cryptsetup
    ];
  };

  nodes.empty = {
    virtualisation = {
      memorySize = 3072;
      cores = 4;
      useBootLoader = true;
      useEFIBoot = true;
      efi.keepVariables = false;
      useDefaultFilesystems = false;
      diskImage = null;
      qemu.options = drives;
      fileSystems."/" = {
        device = "/dev/disk/by-label/never-used";
        fsType = "ext4";
      };
    };
  };

  testScript = ''
    import base64
    import hashlib
    import json
    import shlex
    import subprocess

    HUGINN = "${huginn}"
    SECOND = "${second}"
    RESCUE = "${rescue.config.system.build.toplevel}"

    for name, size in [("huginn", "40G"), ("second", "400G")]:
        subprocess.run(["${qemuImg}", "create", "-q", "-f", "qcow2", str(laptop.state_dir / f"{name}.qcow2"), size], check=True)

    # One run of a command with its answers as the input, as a person would
    # type them.
    def run(machine, command, answers=""):
        machine.succeed(f"printf %s {shlex.quote(answers)} > /tmp/answers")
        status, _ = machine.execute(f"{command} < /tmp/answers > /tmp/out 2> /tmp/err", timeout=900)
        out, err = machine.succeed("cat /tmp/out"), machine.succeed("cat /tmp/err")
        machine.log(f"{command}: exit {status}\n{out}{err}")
        return status, out, err

    def expect(machine, status, says, command, answers=""):
        got, out, err = run(machine, command, answers)
        assert got == status, f"{command}: exit {got}, not {status}: {err}"
        assert says in out + err, f"{command} does not say {says!r}: {out}{err}"
        return out

    # The sectors written to the disk and discarded on it, and how many writes
    # and discards that were.
    def writes(machine, dev):
        machine.succeed("sync; udevadm settle")
        stat = machine.succeed(f"cat /sys/class/block/$(basename $(readlink -f {dev}))/stat").split()
        return [stat[i] for i in (4, 6, 11, 13)]

    def efi_variables(machine):
        return machine.succeed("cd /sys/firmware/efi/efivars && sha256sum Boot* $(ls | grep ^Loader || true)")

    def closed(machine, mapping, mount_point):
        machine.fail(f"test -e /dev/mapper/{mapping}")
        machine.fail(f"findmnt {mount_point}")
        machine.succeed("flock -n /run/lock/ravnix-huginn-disk.lock true")

    laptop.start()
    laptop.wait_for_unit("multi-user.target")
    laptop.wait_until_succeeds(f"test -e {HUGINN} && test -e {SECOND}")
    install = f"ravnix-second-disk install-rescue {RESCUE}"

    with subtest("the laptop does not install the rescue system where there is no place for it"):
        before = writes(laptop, SECOND)
        expect(laptop, 1, "ravnix-second-disk format", install, "rescue pass\n")
        assert writes(laptop, SECOND) == before, "it wrote"
        expect(laptop, 0, "Done", "ravnix-second-disk format", "RIAL\nrescue pass\nrescue pass\n")

    with subtest("it installs no other system there, and nothing with a wrong passphrase"):
        before = writes(laptop, SECOND)
        expect(laptop, 1, "no rescue system", "ravnix-second-disk install-rescue $(readlink -f /run/current-system)", "rescue pass\n")
        expect(laptop, 4, "failed", install, "wrong\nwrong\nwrong\n")
        assert writes(laptop, SECOND) == before, "it wrote"
        closed(laptop, "rescue", "/run/ravnix-rescue-install")
        laptop.fail("test -e /var/lib/ravnix/rescue-installed")

    with subtest("it installs the rescue system and leaves nothing open, and huginn's disk and firmware as they were"):
        # As an owner may have made it, for the secrets in it.
        laptop.succeed("install -d -m 700 /var/lib/ravnix")
        before, variables = writes(laptop, HUGINN), efi_variables(laptop)
        expect(laptop, 0, "installed", install, "rescue pass\n")
        closed(laptop, "rescue", "/run/ravnix-rescue-install")
        assert writes(laptop, HUGINN) == before, "it wrote to huginn's disk"
        assert efi_variables(laptop) == variables, "it changed the firmware's boot entries"
        age = int(laptop.succeed("date +%s")) - int(laptop.succeed("runuser -u nobody -- cat /var/lib/ravnix/rescue-installed"))
        assert 0 <= age < 600, f"the stamp is {age} seconds old"

    with subtest("the laptop backs its home up to the third partition"):
        laptop.succeed(
            "mkdir -p /home/alice/dir /srv/backup && chmod 700 /home/alice",
            "echo notes > /home/alice/notes.txt && echo deep > /home/alice/dir/deep.txt",
            "echo star > '/home/alice/a[1]*.txt' && echo plain > /home/alice/a1.txt",
            "echo older > /home/alice/changed.txt",
            "chown -R 1000:100 /home/alice",
            f"mount {SECOND}-part3 /srv/backup",
            "echo 'repo pass' > /tmp/repo-password",
            "restic init --no-cache -r /srv/backup -p /tmp/repo-password",
            "restic backup --no-cache -r /srv/backup -p /tmp/repo-password /home/alice",
            # A home that is damaged by the time of the next backup.
            "echo damaged > /home/alice/changed.txt",
            "restic backup --no-cache -r /srv/backup -p /tmp/repo-password /home/alice",
        )
        listed = json.loads(laptop.succeed("restic snapshots --json --no-cache -r /srv/backup -p /tmp/repo-password"))
        older, newest = sorted(listed, key=lambda snapshot: snapshot["time"])
        OLDER, NEWEST = older["short_id"], newest["short_id"]
        # As reinstall shows it.
        older_date = older["time"][:19].replace("T", " ")
        newest_date = newest["time"][:19].replace("T", " ")
        laptop.succeed("umount /srv/backup")
    laptop.shutdown()

    # The machine with nothing but the two disks.
    empty.state_dir = laptop.state_dir

    with subtest("the rescue system boots from its own disk with its passphrase, into a text console as root"):
        empty.start()
        empty.wait_for_console_text("enter passphrase for disk")
        empty.send_console("rescue pass\n")
        empty.wait_for_unit("multi-user.target")
        assert empty.succeed("hostname").strip() == "huginn-rescue"
        assert "/dev/mapper/rescue" in empty.succeed("findmnt -no SOURCE /")
        empty.fail("systemctl is-active graphical.target")
        empty.fail("systemctl cat sshd.service sshd.socket")
        empty.wait_until_tty_matches("1", "root@huginn-rescue")
        empty.wait_for_unit("NetworkManager.service")
        empty.succeed("systemctl --failed --no-legend | tee /dev/stderr | wc -l | grep -x 0")

    with subtest("a disk without a system is not opened"):
        expect(empty, 1, "cryptsetup", "ravnix-rescue open", "x\n")
        closed(empty, "cryptroot", "/mnt/huginn")

    with subtest("reinstall writes nothing without a backup that it can read, or without the last four characters of the serial"):
        before = writes(empty, HUGINN)
        expect(empty, 1, "there is no backup", "ravnix-rescue reinstall", "local\nwrong\nyes\n")
        expect(empty, 1, "there is no backup", "ravnix-rescue reinstall", "local\nrepo pass\nffffffff\nyes\n")
        out = expect(empty, 1, "not the last four characters", "ravnix-rescue reinstall", "local\nrepo pass\n\nyes\n")
        assert f"from the backup of {newest_date}" in out, "it does not say which backup the latest is"
        assert writes(empty, HUGINN) == before, "it wrote"
        closed(empty, "cryptroot", "/mnt/huginn")

    with subtest("reinstall that stops before the installation leaves the new disk where everyone sees it"):
        expect(
            empty, 4, "To install it by hand", "ravnix-rescue reinstall",
            "local\nrepo pass\n\nRIAL\nnew pass\nnew pass\nn\n",
        )
        empty.succeed("findmnt /mnt/huginn/home", "umount -R /mnt/huginn && cryptsetup close cryptroot")

    with subtest("reinstall shows the backup's date, erases, installs from the flake in the store, and restores the home"):
        variables = efi_variables(empty)
        second_before = writes(empty, f"{SECOND}-part3")

        # A conversation, since something happens between two answers.
        def answer(text):
            empty.succeed(f"printf %s {shlex.quote(text)} > /tmp/in")

        def asked(times):
            empty.wait_until_succeeds(
                f"test -e /tmp/status || test $(grep -c 'now: yes, no, or another' /tmp/out) = {times}", timeout=900
            )
            empty.log(empty.succeed("cat /tmp/out /tmp/err"))
            empty.fail("test -e /tmp/status")

        empty.succeed("mkfifo /tmp/in")
        empty.execute(
            "(ravnix-rescue reinstall <> /tmp/in > /tmp/out 2> /tmp/err; echo $? > /tmp/status) > /dev/null 2>&1 &"
        )
        answer(f"local\nrepo pass\n{OLDER}\nRIAL\nnew pass\nnew pass\ny\n")
        asked(1)

        # What a restore that ended early leaves. The first try cannot replace
        # it either, and the second one has to.
        half = "/mnt/huginn/home/alice/notes.txt"
        empty.succeed(f"mkdir -p $(dirname {half}) && printf no > {half} && chattr +i {half}")
        answer("yes\n")
        asked(2)
        assert "half-written" in empty.succeed("cat /tmp/err"), "it does not say what the first try left"
        assert empty.succeed(f"cat {half}") == "no"
        empty.succeed(f"chattr -i {half}")
        answer("yes\n")
        empty.wait_for_file("/tmp/status")
        out, err = empty.succeed("cat /tmp/out"), empty.succeed("cat /tmp/err")
        empty.log(out + err)
        assert empty.succeed("cat /tmp/status") == "0\n", err

        assert "${huginnSerial}" in out and "disk-huginn-luks 100%" in out and "efibootmgr" in out, out
        assert "2026-11-02." in out and "/var/lib/ravnix" in out, out
        assert f"from the backup of {older_date}" in out, "it does not show the backup's date"
        assert out.index(f"from the backup of {older_date}") < out.index("${huginnSerial}"), "it shows the date after the disk"
        closed(empty, "cryptroot", "/mnt/huginn")
        assert efi_variables(empty) == variables, "it changed the firmware's boot entries"
        assert writes(empty, f"{SECOND}-part3") == second_before, "it wrote to the backup"

    with subtest("reinstall and open refuse while huginn's disk is open"):
        expect(empty, 0, "read-only", "ravnix-rescue open", "new pass\n")
        expect(empty, 2, "Nothing was written", "ravnix-rescue reinstall", "RIAL\n")
        expect(empty, 1, "is open already", "ravnix-rescue open", "new pass\n")
        empty.succeed("umount -R /mnt/huginn && cryptsetup close cryptroot")

    with subtest("open shows huginn's whole system and writes nothing"):
        before = writes(empty, HUGINN)
        expect(empty, 0, "cryptsetup close cryptroot", "ravnix-rescue open", "new pass\n")
        assert empty.succeed("cat /mnt/huginn/home/alice/notes.txt /mnt/huginn/home/alice/changed.txt") == "notes\nolder\n"
        assert empty.succeed("stat -c %a:%u /mnt/huginn/home/alice").strip() == "700:1000"
        empty.succeed("test -d /mnt/huginn/nix/store && test -e /mnt/huginn/boot/EFI/BOOT/BOOTX64.EFI && test -d /mnt/huginn/var/log")
        for place in ["", "home/", "boot/", "nix/"]:
            empty.fail(f"touch /mnt/huginn/{place}new")
        empty.succeed("umount -R /mnt/huginn && cryptsetup close cryptroot")
        assert writes(empty, HUGINN) == before, "it wrote"

    with subtest("open leaves out a broken ESP and shows the rest"):
        empty.succeed(f"dd if={HUGINN}-part1 of=/root/esp bs=1M count=1 && dd if=/dev/zero of={HUGINN}-part1 bs=1M count=1 conv=fsync")
        out = expect(empty, 0, "/mnt/huginn/boot", "ravnix-rescue open", "new pass\n")
        assert "Left out, since it cannot be mounted: /mnt/huginn/boot\n" in out, out
        empty.succeed("test -e /mnt/huginn/home/alice/notes.txt", "umount -R /mnt/huginn && cryptsetup close cryptroot")
        empty.succeed(f"dd if=/root/esp of={HUGINN}-part1 bs=1M conv=fsync")

    with subtest("open --rw is writable"):
        expect(empty, 0, "writable", "ravnix-rescue open --rw", "new pass\n")
        empty.succeed("echo changed > /mnt/huginn/home/alice/from-rescue", "umount -R /mnt/huginn && cryptsetup close cryptroot")

    def restores(source, answers, path, *options):
        return f"ravnix-rescue restore --from {source} --path {shlex.quote(path)} --to /root/out {' '.join(options)}", answers

    LOCAL = "repo pass\n"
    with subtest("restore takes one path out of the local backup, literally"):
        empty.succeed("mkdir /root/out")
        command, answers = restores("local", LOCAL, "/home/alice/a[1]*.txt")
        expect(empty, 0, "estored", command, answers)
        assert empty.succeed("cd /root/out && find . -type f") == "./home/alice/a[1]*.txt\n"
        command, answers = restores("local", LOCAL, "/home/alice/dir/")
        expect(empty, 0, "estored", command, answers)
        assert empty.succeed("cat /root/out/home/alice/dir/deep.txt") == "deep\n"
        # Nobody else sees the repository mounted, and it does not stay so.
        empty.fail("grep ravnix-rescue /proc/self/mounts")

    with subtest("snapshots lists the backups, and restore takes an older one"):
        out = expect(empty, 0, "2 snapshots", "ravnix-rescue snapshots --from local", LOCAL)
        assert 0 <= out.index(OLDER) < out.index(NEWEST), out
        for options, content in [([], "damaged\n"), (["--overwrite", "--snapshot", OLDER], "older\n")]:
            command, answers = restores("local", LOCAL, "/home/alice/changed.txt", *options)
            expect(empty, 0, "estored", command, answers)
            assert empty.succeed("cat /root/out/home/alice/changed.txt") == content
        command, answers = restores("local", LOCAL, "/home/alice", "--snapshot", "ffffffff")
        expect(empty, 1, "cannot read the backup ffffffff", command, answers)

    with subtest("a path that is not in the backup is an error"):
        command, answers = restores("local", LOCAL, "/home/alice/nothing")
        expect(empty, 1, "is not in the", command, answers)

    with subtest("a file that is there stays, unless --overwrite says otherwise"):
        empty.succeed("echo mine > /root/out/home/alice/dir/deep.txt")
        command, answers = restores("local", LOCAL, "/home/alice")
        expect(empty, 0, "--overwrite", command, answers)
        assert empty.succeed("cat /root/out/home/alice/dir/deep.txt /root/out/home/alice/notes.txt") == "mine\nnotes\n"
        command, answers = restores("local", LOCAL, "/home/alice", "--overwrite")
        expect(empty, 0, "estored", command, answers)
        assert empty.succeed("cat /root/out/home/alice/dir/deep.txt") == "deep\n"

    with subtest("a wrong password is an error"):
        command, answers = restores("local", "wrong\n", "/home/alice")
        expect(empty, 1, "password", command, answers)

    with subtest("restore takes it from a rest-server too, with a login it asks for"):
        login = "p@ss/w:rd %41"
        hashed = base64.b64encode(hashlib.sha1(login.encode()).digest()).decode()
        empty.succeed(
            "rm -r /root/out && mkdir /root/out /root/nas /root/look",
            f"mount -o ro {SECOND}-part3 /root/look && cp -r /root/look /root/nas/huginn && umount /root/look",
            f"echo {shlex.quote('huginn:{SHA}' + hashed)} > /root/nas/.htpasswd",
            "systemd-run --unit=nas $(command -v rest-server) --path /root/nas --listen 127.0.0.1:8000 --private-repos",
        )
        empty.wait_for_open_port(8000)
        address = "rest:http://127.0.0.1:8000/huginn/\n"
        command, answers = restores("nas", address + "\n" + login + "\nrepo pass\n", "/home/alice/notes.txt")
        expect(empty, 0, "estored", command, answers)
        assert empty.succeed("cat /root/out/home/alice/notes.txt") == "notes\n"
        expect(empty, 0, "2 snapshots", "ravnix-rescue snapshots --from nas", address + "\n" + login + "\nrepo pass\n")
        command, answers = restores("nas", address + "huginn\nwrong\nrepo pass\n", "/home/alice/notes.txt")
        expect(empty, 1, "Unauthorized", command, answers)
    empty.shutdown()

    with subtest("the reinstalled huginn boots with its home"):
        empty.start()
        empty.wait_for_console_text("enter passphrase for disk")
        empty.send_console("new pass\n")
        empty.wait_for_unit("multi-user.target")
        assert empty.succeed("hostname").strip() == "huginn"
        assert empty.succeed("runuser -u alice -- cat /home/alice/notes.txt /home/alice/from-rescue") == "notes\nchanged\n"
  '';
}
