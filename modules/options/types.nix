# The value types the option modules share, so one rule has one spelling,
# and the tests on their values that more than one module makes. Not a
# module: each option file imports it with
#   ravnix = import ./types.nix { inherit lib; };
{ lib }:
let
  inherit (lib) types;

  # A DNS name, an ssh alias or an IPv4 address: no colon, and no leading
  # dash, which ssh and other tools would read as an option.
  name = "[A-Za-z0-9][A-Za-z0-9._-]*";
  # An IPv6 address: two colons at least.
  ipv6 = "[0-9A-Fa-f.]*:[0-9A-Fa-f.]*:[0-9A-Fa-f:.]*";
  octet = "(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])";
  ipv4 = "${octet}[.]${octet}[.]${octet}[.]${octet}";
  user = "[A-Za-z0-9_][A-Za-z0-9_.-]*";
in
{
  # Where a host is reached: an IPv4 or IPv6 address or a DNS name, without
  # a scheme, a port or a prefix length (`ip` and `netbird status` print
  # one, `/16`; it does not belong here), because URLs and ssh targets are
  # built from it.
  address = types.strMatching "${name}|${ipv6}" // {
    description = "IP address or DNS name, without a port or prefix length";
  };

  # What ssh takes as its destination: `[user@]host`, where host is an
  # address or an ssh alias, or `ssh://[user@]host[:port]` when a port is
  # needed (an IPv6 address in brackets there). No spaces, so no options.
  sshTarget =
    types.strMatching "(${user}@)?(${name}|${ipv6})|ssh://(${user}@)?(${name}|[[]${ipv6}[]])(:[0-9]{1,5})?"
    // {
      description = "ssh destination, [user@]host or ssh://[user@]host[:port]";
    };

  mail = types.strMatching "[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+" // {
    description = "mail address";
  };

  url = types.strMatching "https?://[^[:space:]]+" // {
    description = "http or https URL";
  };

  # A path on the host as a string, for what tools read or write at runtime:
  # a Nix path would be copied into the store, read-only.
  absolutePath = types.strMatching "/.+" // {
    description = "absolute path, as a string";
  };

  # An SSH public key as one line of its .pub file: the type, the key, and
  # a comment if any, on one line. Nothing before the type, so a value
  # cannot carry options of its own (from=, command=) into an
  # authorized_keys line. A security key's types (sk-...) are keys too.
  sshPublicKey =
    types.strMatching "(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh[.]com|sk-ecdsa-sha2-nistp256@openssh[.]com) [A-Za-z0-9+/]+=*( [^\n]*)?"
    // {
      description = "SSH public key, one line of a .pub file";
    };

  # Whether a public key (a value of sshPublicKey) is a security key's: its
  # type word is sk-ssh-ed25519 or sk-ecdsa-sha2-nistp256, and its base64
  # begins with the same type, which the blob carries as its first string
  # (the length in four bytes, then the name). sshPublicKey reads the type
  # word alone, while ssh and pam_rssh read the type in the blob, so
  # `sk-ssh-ed25519@openssh.com` in front of a plain ed25519 key's base64 is
  # a plain key, which signs without a touch.
  isSecurityKey =
    key:
    let
      words = lib.splitString " " key;
      type = lib.head words;
      blob = if lib.length words > 1 then lib.elemAt words 1 else "";
      blobPrefix = {
        "sk-ssh-ed25519@openssh.com" = "AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29t";
        "sk-ecdsa-sha2-nistp256@openssh.com" = "AAAAInNrLWVjZHNhLXNoYTItbmlzdHAyNTZAb3BlbnNzaC5jb20";
      };
    in
    blobPrefix ? ${type} && lib.hasPrefix blobPrefix.${type} blob;

  # One machine's IPv4 or IPv6 address, as sshd compares it with where a
  # connection comes from. No name (a name is what the connecting side's DNS
  # says), no wildcard, no `!`, no list and no prefix length. The IPv6 half
  # checks only its characters and colons, so a malformed one such as `:::`
  # passes; sshd then matches it with nothing, and the rest of the from=
  # list still holds (OpenSSH 10.6, addr_match_list).
  ipAddress = types.strMatching "${ipv4}|${ipv6}" // {
    description = "IPv4 or IPv6 address, without a prefix length";
  };
}
