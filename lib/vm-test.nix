# The pkgs that the checks get (checkArgs in flake.nix): the same pkgs, with a
# pkgs.testers.runNixOSTest that gives every node of every ravnix VM test the
# defaults below, so no test has to remember them.
#
# The VMs often run nested, in a VM that is itself a build host, and two
# things made the timing gates (common-shell's bash start) slow there:
#   - QEMU's `-cpu max` gives the guest a virtual PMU, and hyperfine counts
#     perf events, so each context switch costs a nested exit (`hyperfine -N
#     true` measured 26 ms in the test VM, 6.9 ms with pmu=off, 2.0 ms on the
#     host). The last `-cpu` on QEMU's command line wins.
#   - nixpkgs' test-instrumentation.nix boots every test VM with
#     `clocksource=acpi_pm`, 14.5 us per clock read against under 1 us with
#     kvm-clock. The last `clocksource=` wins, so ours goes last (mkAfter).
# Measured nested, common-shell's `bash -i` median went from 503.8 ms to
# 116.8 ms with pmu=off alone (prompt 159.7 ms, still over the 150 ms that
# the median was held to then) and to 81.4 ms, prompt 113.4 ms, with both.
#
# The cost: without a PMU, hyperfine reports no instruction counts, so
# common-shell's instruction-count gate is skipped and only its wall-clock
# gate runs, as on a builder without counters. And with kvm-clock the guest
# keeps the host's time, so a test's timeouts no longer stretch when the
# build host is loaded.
{ lib }:
pkgs:
pkgs
// {
  testers = pkgs.testers // {
    runNixOSTest =
      test:
      pkgs.testers.runNixOSTest {
        _file = "lib/vm-test.nix";
        imports = [
          (lib.setDefaultModuleLocation "the argument that was passed to pkgs.testers.runNixOSTest" test)
        ];
        defaults =
          { lib, ... }:
          {
            virtualisation.qemu.options = [ "-cpu max,pmu=off" ];
            boot.kernelParams = lib.mkAfter [ "clocksource=kvm-clock" ];
          };
      };
  };
}
