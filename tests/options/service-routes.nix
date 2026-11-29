# ravnix.serviceRoutes says which host must reach which service: one route per
# client of each enabled service that has a host and a port, sorted by service
# and then client, with the addresses of both ends. A client that is the
# service's own host, a disabled service and a service behind a publicUrl give
# none; an unknown client fails and names the service, the client and the
# declared hosts. Moving a service moves its routes.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  eval = import ./helpers/eval.nix { inherit lib self; };
  template = ../../templates/default/me.nix;
  with' = modules: eval ([ template ] ++ modules);

  hosts = {
    ravnix.hosts = {
      a = {
        address = "198.51.100.7";
        runtime = "docker";
      };
      b = {
        address = "2001:db8::7";
        runtime = "proxmox-ct";
      };
      c = {
        address = "c.example.org";
        runtime = "external";
      };
    };
  };

  routesOf =
    modules:
    let
      got = builtins.tryEval (
        builtins.deepSeq (with' ([ hosts ] ++ modules)).config.ravnix.serviceRoutes
          (with' ([ hosts ] ++ modules)).config.ravnix.serviceRoutes
      );
    in
    if got.success then got.value else "an error";

  svc = attrs: { ravnix.services = attrs; };

  cacheOn = host: {
    cache = {
      enable = true;
      inherit host;
      port = 8501;
      clients = [
        "c"
        "a"
        "b"
      ];
    };
  };

  route = service: from: fromAddress: to: toAddress: protocol: port: {
    inherit
      service
      from
      fromAddress
      to
      toAddress
      protocol
      port
      ;
  };

  cacheRoutesToA = [
    (route "cache" "b" "2001:db8::7" "a" "198.51.100.7" "tcp" 8501)
    (route "cache" "c" "c.example.org" "a" "198.51.100.7" "tcp" 8501)
  ];
  # Moved to b: the route to a is gone, an IPv6 target stays unbracketed.
  cacheRoutesToB = [
    (route "cache" "a" "198.51.100.7" "b" "2001:db8::7" "tcp" 8501)
    (route "cache" "c" "c.example.org" "b" "2001:db8::7" "tcp" 8501)
  ];

  authorityOf =
    publicUrl:
    let
      got = builtins.tryEval (
        let
          services =
            (with' [
              hosts
              (svc {
                cache = {
                  enable = true;
                  inherit publicUrl;
                };
              })
            ]).config.ravnix.services;
        in
        builtins.deepSeq services services.cache.authority
      );
    in
    if got.success then got.value else "an error";

  expect =
    what: got: want:
    lib.optional (got != want) "${what}: got ${builtins.toJSON got}, wanted ${builtins.toJSON want}";

  # Sorted by service first, whatever the order of declaration.
  twoServices = svc {
    zeta = {
      enable = true;
      host = "a";
      port = 1;
      clients = [ "b" ];
    };
    alpha = {
      enable = true;
      host = "a";
      port = 2;
      clients = [ "c" ];
    };
  };

  unknownClient = with' [
    hosts
    (svc {
      cache = {
        enable = true;
        host = "a";
        port = 8501;
        clients = [ "nowhere" ];
      };
    })
  ];
  naming = lib.filter (
    m:
    lib.hasInfix "ravnix.services.cache" m && lib.hasInfix "\"nowhere\"" m && lib.hasInfix "a, b, c" m
  ) unknownClient.failed;
  unknownRoutes = builtins.tryEval (builtins.deepSeq unknownClient.config.ravnix.serviceRoutes true);

  failures =
    expect "a service on a" (routesOf [ (svc (cacheOn "a")) ]) cacheRoutesToA
    ++ expect "the same service moved to b" (routesOf [ (svc (cacheOn "b")) ]) cacheRoutesToB
    ++ expect "a disabled service" (routesOf [
      (svc {
        cache = (cacheOn "a").cache // {
          enable = false;
        };
      })
    ]) [ ]
    ++ expect "a service with a publicUrl" (routesOf [
      (svc {
        cache = {
          enable = true;
          publicUrl = "https://cache.example.org";
          clients = [ "a" ];
        };
      })
    ]) [ ]
    # A service behind a publicUrl names no host, so its authority comes
    # from the URL; forcing every value of the service must not throw.
    ++
      expect "the authority behind a publicUrl" (authorityOf "https://cache.example.org")
        "cache.example.org"
    ++
      expect "the authority behind a publicUrl with a port and a path"
        (authorityOf "https://cache.example.org:8443/x/y")
        "cache.example.org:8443"
    ++ expect "a service with no clients" (routesOf [
      (svc {
        cache = {
          enable = true;
          host = "a";
          port = 8501;
        };
      })
    ]) [ ]
    ++ expect "protocol udp" (routesOf [
      (svc {
        dns = {
          enable = true;
          host = "a";
          port = 53;
          protocol = "udp";
          clients = [ "b" ];
        };
      })
    ]) [ (route "dns" "b" "2001:db8::7" "a" "198.51.100.7" "udp" 53) ]
    ++ expect "two services" (routesOf [ twoServices ]) [
      (route "alpha" "c" "c.example.org" "a" "198.51.100.7" "tcp" 2)
      (route "zeta" "b" "2001:db8::7" "a" "198.51.100.7" "tcp" 1)
    ]
    ++
      lib.optional (naming == [ ])
        "no failed assertion names the service, the client and the declared hosts; failed: ${toString unknownClient.failed}"
    ++ lib.optional unknownRoutes.success "serviceRoutes evaluated with an unknown client"
    ++ lib.optional ((builtins.tryEval (
      builtins.deepSeq
        (with' [
          hosts
          (svc {
            cache = (cacheOn "a").cache // {
              protocol = "icmp";
            };
          })
        ]).config.ravnix.services
        true
    )).success
    ) "protocol icmp was accepted";
in
pkgs.runCommand "options-service-routes" { } (
  if failures == [ ] then
    "touch $out"
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
