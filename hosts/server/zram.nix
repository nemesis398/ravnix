# The server's only swap: zram, compressed memory. Its size and algorithm are
# the maintainer's decision of 2026-12-02: half the RAM with no cap, zstd,
# priority 100. The laptop's zram (hosts/laptop/zram.nix) stops at 16 GiB;
# the server's has no cap, so it grows with the VM when its RAM grows, as
# muninn's did twice in November. The server had no swap before, so a build
# or a session that ran out of memory met the OOM killer at once; zram gives
# it a compressed cushion first, at the price of CPU time for zstd. A
# balloon that takes RAM back from the VM does not resize the device, whose
# size is read from the RAM at boot.
{
  zramSwap = {
    enable = true;
    # zram-generator's size is memoryPercent of the RAM, and with no
    # memoryMax that is all of it: half the RAM on any machine.
    memoryPercent = 50;
    memoryMax = null;
    algorithm = "zstd";
    priority = 100;
  };
}
