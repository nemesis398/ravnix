# rbw-ng: nixpkgs' rbw built from the rbw-ng fork at a reviewed tag, so that
# `rbw add`, `rbw generate` and `rbw edit` work against Vaultwarden 1.37 and
# later (README.md has the why, the review and the bump procedure). The
# binaries are still rbw and rbw-agent.
{
  rbw,
  callPackage,
  rustPlatform,
}:
rbw.overrideAttrs (
  final: prev: {
    pname = "rbw-ng";
    version = "1.20.0";
    src = callPackage ./src.nix { };
    cargoDeps = rustPlatform.fetchCargoVendor {
      inherit (final) src;
      hash = "sha256-0sTDFBICWTucpUQqWUT1G6lFL8eH+n23aY1lKjmxRAk=";
    };
    passthru = (prev.passthru or { }) // {
      upstreamName = "rbw-ng";
    };
    meta = prev.meta // {
      homepage = "https://github.com/TimotheFCN/rbw-ng";
      changelog = "https://github.com/TimotheFCN/rbw-ng/blob/${final.version}/CHANGELOG.md";
    };
  }
)
