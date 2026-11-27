# Where each service runs. A service names a host of ravnix.hosts (or, behind
# a name of its own, a publicUrl), and clients read only its url, so moving a service is a change of one
# line.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  hosts = config.ravnix.hosts;

  unknownHost =
    name: host:
    "ravnix.services.${name}.host is \"${host}\", which is not a host in ravnix.hosts (declared: ${
      if hosts == { } then "none" else lib.concatStringsSep ", " (lib.attrNames hosts)
    }).";

  needsPlace = name: "ravnix.services.${name} sets no publicUrl, so it needs both host and port.";

  # An IPv6 address goes in brackets in a URL (RFC 3986).
  inUrl = address: if lib.hasInfix ":" address then "[${address}]" else address;
in
{
  options.ravnix.services = mkOption {
    default = { };
    description = "The services ravnix places on your hosts, by the name the service's module reads.";
    type = types.attrsOf (
      types.submodule (
        { name, config, ... }:
        {
          options = {
            enable = lib.mkEnableOption "the service ${name}";

            publicUrl = mkOption {
              type = types.nullOr (types.strMatching "https://[^/[:space:]]+[^[:space:]]*");
              default = null;
              example = "https://atuin.example.org";
              description = "An explicit address clients reach the service at, for one that sits behind a name of its own (a reverse proxy with TLS). It is https only. When set, url is this and host and port may be left out; when null, url is derived from host and port.";
            };

            host = mkOption {
              type = types.nullOr types.nonEmptyStr;
              default = null;
              example = "nas";
              description = "The name of the host in ravnix.hosts that runs the service. Required unless publicUrl is set.";
            };

            port = mkOption {
              type = types.nullOr (types.ints.between 1 65535);
              default = null;
              example = 8080;
              description = "The port the service listens on. Required unless publicUrl is set.";
            };

            authority = mkOption {
              type = types.str;
              readOnly = true;
              default =
                if config.host == null || config.port == null then
                  throw (needsPlace name)
                else if hosts ? ${config.host} then
                  "${inUrl hosts.${config.host}.address}:${toString config.port}"
                else
                  throw (unknownHost name config.host);
              defaultText = lib.literalExpression ''"''${ravnix.hosts.''${host}.address}:''${toString port}"'';
              description = "The service's host and port as a URL writes them, an IPv6 address in brackets, for clients that speak something other than http (ssh-ng, for one). Derived like url. Read-only.";
            };

            url = mkOption {
              type = types.str;
              readOnly = true;
              default = if config.publicUrl != null then config.publicUrl else "http://${config.authority}";
              defaultText = lib.literalExpression ''if publicUrl != null then publicUrl else "http://''${authority}"'';
              description = "Where clients reach the service: publicUrl when set, else derived from its host and port. Read-only.";
            };
          };
        }
      )
    );
  };

  # Every service, enabled or not: a host that is not declared is a mistake
  # either way, and the url of such a service cannot be read.
  # A service with a publicUrl names no host, and needs none.
  config.assertions = lib.mapAttrsToList (name: service: {
    assertion =
      service.publicUrl != null || (service.host != null && service.port != null && hosts ? ${service.host});
    message = if service.host == null || service.port == null then needsPlace name else unknownHost name service.host;
  }) config.ravnix.services;
}
