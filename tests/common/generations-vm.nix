# The boot menu on a machine that starts with systemd-boot
# (modules/common/generations.nix): seven systems, a prune, and a boot into
# every entry that is left.
#
#   - three real switches with notes, and three more: each entry gets its
#     title, and the menu still starts the newest system;
#   - a state file that is empty, as after a power cut, makes `titles` fail:
#     the switch does not, and the entries keep their titles. The weekly
#     garbage collection then stops before it collects anything;
#   - with a whole state, the prune deletes what does not stay. When the menu
#     cannot be written after it, a collection by hand keeps the systems that
#     are still in the menu, and one of them starts;
#   - the next run writes the menu without those entries, and their systems are
#     collected from the store;
#   - every entry that is left starts, the oldest one first.
#
# The test's own store is in the disk image, so that the garbage collection
# really deletes: with a store from the host, a deleted system would still be
# there to boot.
{
  self,
  lib,
  pkgs,
  ...
}:
pkgs.testers.runNixOSTest (
  { ... }:
  {
    name = "common-generations-vm";

    node.pkgs = lib.mkForce (pkgs.extend self.overlays.default);

    nodes.machine =
      { config, extendModules, ... }:
      let
        # The same machine with another file in /etc. Nothing in the machine's
        # own system names these, so a collection can delete them.
        variant =
          n:
          (extendModules {
            modules = [ { environment.etc."variant".text = lib.mkForce "v${toString n}\n"; } ];
          }).config.system.build.toplevel;
        variants = map variant (lib.range 1 6);
      in
      {
        imports = [ ../../modules/common/generations.nix ];
        options.test.variants = lib.mkOption {
          type = lib.types.listOf lib.types.package;
          default = variants;
        };
        config = {
          networking.hostName = "machine";
          virtualisation = {
            useBootLoader = true;
            useEFIBoot = true;
            memorySize = 1536;
            additionalPaths = config.test.variants;
          };
          boot.loader.systemd-boot.enable = true;
          boot.loader.timeout = 1;
          system.switch.enable = true;
          nix.enable = true;
          nix.gc.automatic = false;
          environment.etc."variant".text = "v0\n";
          # Kept between boots; must be a valid ID.
          environment.etc."machine-id".text = "1234567890abcdef1234567890abcdef\n";
          environment.systemPackages = [ pkgs.jq ];
        };
      };

    testScript =
      { nodes, ... }:
      ''
        import json

        variants = "${toString nodes.machine.test.variants}".split()
        STATE = "/var/lib/ravnix/generations.json"
        DAY = 24 * 60 * 60


        def entries():
            """The entry of each generation: its file's name and its lines."""
            found = {}
            for name in machine.succeed("ls /boot/loader/entries").split():
                if not name.endswith(".conf"):
                    continue
                lines = machine.succeed(f"cat /boot/loader/entries/{name}").split("\n")
                fields = dict(line.split(" ", 1) for line in lines)
                found[int(fields["version"])] = (name, fields)
            return found


        def booted():
            return machine.succeed("readlink /run/booted-system").strip()


        def restart():
            machine.shutdown()
            machine.start()
            machine.wait_for_unit("multi-user.target")


        machine.start()
        machine.wait_for_unit("multi-user.target")
        base = booted()
        systems = [base, *variants]
        assert len(set(systems)) == 7, systems
        # Written when the image was made, before there was a state.
        assert entries()[1][1]["title"].startswith("NixOS (Generation 1 "), entries()

        with subtest("the base system works for a day"):
            # The unit once; systemd refuses a unit that starts this often.
            machine.succeed("systemctl start ravnix-generations-worked.service")
            for _ in range(24):
                machine.succeed("ravnix-generations worked")
            machine.succeed("systemctl is-active ravnix-generations-worked.timer")

        with subtest("each switch writes a menu whose titles say what changed"):
            for n, path in enumerate(variants, 1):
                machine.succeed(f"nix-env -p /nix/var/nix/profiles/system --set {path}")
                machine.succeed(f"{path}/bin/switch-to-configuration switch")
                assert machine.succeed("cat /etc/variant") == f"v{n}\n"
                if n <= 3:
                    machine.succeed(f"ravnix-generations note 'Änderung {n}'")
            # 1 and 2 are from the same week, 3 is too old for any.
            now = int(machine.succeed("date +%s"))
            for n, age in ((1, 9), (2, 8), (3, 40)):
                machine.succeed(
                    f"touch -h -d @{now - age * DAY} /nix/var/nix/profiles/system-{n}-link"
                )
            before = entries()
            machine.succeed(f"{variants[-1]}/bin/switch-to-configuration boot")
            menu = entries()
            assert sorted(menu) == [1, 2, 3, 4, 5, 6, 7], menu
            for n, (name, fields) in menu.items():
                print(name, fields["title"])
                assert name == before[n][0], "an entry got another name"
                assert fields["options"].split()[0] == f"init={systems[n - 1]}/init", fields
            assert menu[1][1]["title"].startswith("machine, worked 1 day  "), menu[1]
            assert menu[2][1]["title"].startswith("machine, before        "), menu[2]
            assert "  Änderung 3  Linux ${nodes.machine.boot.kernelPackages.kernel.version}" in menu[4][1]["title"], menu[4]
            assert menu[7][1]["title"].startswith("machine                "), menu[7]
            default = machine.succeed("cat /boot/loader/loader.conf")
            assert f"default {menu[7][0]}" in default, default

        with subtest("the newest system starts by itself"):
            restart()
            assert booted() == variants[-1], booted()

        with subtest("a state that is empty fails no switch and collects nothing"):
            good = machine.succeed(f"cat {STATE}")
            dead = machine.succeed("echo dead > /tmp/dead; nix-store --add /tmp/dead").strip()
            machine.succeed(f"cp {STATE} /root/state; : > {STATE}")
            machine.fail("ravnix-generations titles")
            output = machine.succeed(f"{variants[-1]}/bin/switch-to-configuration boot 2>&1")
            assert "warning: the boot menu keeps the titles it has" in output, output
            assert entries() == menu, entries()
            machine.fail("systemctl start nix-gc.service")
            machine.succeed(f"test -e {dead}")
            assert entries() == menu, entries()
            machine.succeed(f"cp /root/state {STATE}; systemctl reset-failed")
            assert json.loads(good) == json.loads(machine.succeed(f"cat {STATE}"))

        with subtest("a menu that cannot be written keeps every system it lists"):
            print(machine.succeed("su nobody -s /bin/sh -c 'ravnix-generations prune --dry-run'"))
            assert sorted(entries()) == [1, 2, 3, 4, 5, 6, 7]
            # As when a switch runs at the same time.
            machine.succeed(
                "systemd-run --unit=other-switch"
                " flock /run/nixos/switch-to-configuration.lock"
                " /run/current-system/sw/bin/sleep infinity"
            )
            machine.wait_until_fails("flock -n /run/nixos/switch-to-configuration.lock true")
            machine.fail("systemctl start nix-gc.service")
            print(machine.succeed("journalctl -b --no-pager -u ravnix-generations-prune"))
            machine.succeed("systemctl is-active other-switch.service")
            machine.succeed("systemctl stop other-switch.service; systemctl reset-failed")
            for n in (2, 3):
                machine.fail(f"test -e /nix/var/nix/profiles/system-{n}-link")
            assert entries() == menu, entries()
            machine.succeed(f"test -e {dead}")
            machine.succeed("nix-collect-garbage")
            # It did collect, but nothing that the menu starts.
            machine.fail(f"test -e {dead}")
            for path in systems:
                machine.succeed(f"test -e {path}/init")
            machine.succeed(f"bootctl set-oneshot {menu[2][0]}")
            restart()
            assert booted() == systems[1], booted()
            assert machine.succeed("cat /etc/variant") == "v1\n"
            restart()
            assert booted() == variants[-1], booted()

        with subtest("the collection prunes first, and the menu follows"):
            dead = machine.succeed("echo dead > /tmp/dead; nix-store --add /tmp/dead").strip()
            machine.succeed("systemctl start nix-gc.service")
            print(machine.succeed("journalctl -b --no-pager -u ravnix-generations-prune -u nix-gc"))
            machine.fail(f"test -e {dead}")
            assert machine.succeed("ls /nix/var/nix/gcroots/ravnix-generations") == ""
            left = entries()
            # 1 has the hours of its week, 4 to 7 are the newest.
            assert sorted(left) == [1, 4, 5, 6, 7], left
            for n in (2, 3):
                machine.fail(f"test -e {systems[n - 1]}")
                machine.fail(f"test -e /nix/var/nix/profiles/system-{n}-link")
            state = json.loads(machine.succeed(f"cat {STATE}"))["systems"]
            assert set(state) == {systems[0], systems[3]}, state
            assert left[1][1]["title"].startswith("machine, worked 1 day  "), left[1]

        with subtest("every entry that is left starts, the oldest first"):
            for n in sorted(left):
                name, _ = left[n]
                machine.succeed(f"bootctl set-oneshot {name}")
                restart()
                assert booted() == systems[n - 1], f"generation {n} started {booted()}"
                assert machine.succeed("cat /etc/variant") == f"v{n - 1}\n"
      '';
  }
)
