# nixosModules.common brings the service modules of the builder and the
# cache, so a private flake that turns them on in its me.nix gets them on
# both hosts. Without the import the options exist and do nothing: the
# host evaluates, builds everything itself and asks only the upstream
# cache, and no other check notices. This one evaluates a host made of
# nixosModules.common and compares what it gets with the module alone.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  host = import ./helpers/host.nix { inherit inputs lib self; };
  # base64 of "ssh-ed25519 AAAA…ExampleOnly… nix-builder\n"; not a real key.
  hostKey = "c3NoLWVkMjU1MTkgQUFBQUMzTnphQzFsWkRJMU5URTVBQUFBSUV4YW1wbGVPbmx5Tm90QVJlYWxLZXlFeGFtcGxlT25seU5vdEFSZWFsS2V5IG5peC1idWlsZGVyCg==";
  key = "cache.example.org-1:rL9Ff7wZpxDq4Wv3mN2hK5sT8yU1oE6aG0jC3bV7nXA=";
  values = {
    ravnix.hosts.box-a = {
      address = "198.51.100.7";
      runtime = "docker";
    };
    ravnix.services.nix-builder = {
      enable = true;
      host = "box-a";
      port = 2224;
    };
    ravnix.services.nix-cache = {
      enable = true;
      host = "box-a";
      port = 8501;
    };
    ravnix.nixBuilder.hostKey = lib.mkForce hostKey;
    ravnix.nixCache.publicKey = lib.mkForce key;
  };
  common = host [
    self.nixosModules.common
    values
  ];
  alone = host [
    ../../modules/services/nix-builder.nix
    ../../modules/services/nix-cache.nix
    values
  ];
  read = h: {
    distributedBuilds = h.config.nix.distributedBuilds;
    machines = h.config.environment.etc."nix/machines".text or null;
    substituters = h.config.nix.settings.substituters;
    trusted-public-keys = h.config.nix.settings.trusted-public-keys;
  };
  got = read common;
  want = read alone;
  failures =
    lib.optional (!want.distributedBuilds) "the modules alone do not turn the builder on; the test is wrong"
    ++ lib.concatMap (
      name:
      lib.optional (got.${name} != want.${name})
        "${name} through nixosModules.common: expected ${builtins.toJSON want.${name}}, got ${builtins.toJSON got.${name}}"
    ) (lib.attrNames want);
in
pkgs.runCommand "services-wired" { } (
  if failures == [ ] then
    "echo 'nixosModules.common carries the builder and the cache'; touch $out"
  else
    "echo ${lib.escapeShellArg (lib.concatStringsSep "\n" failures)} >&2; exit 1"
)
