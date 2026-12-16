# The URL rule of an Antigravity pin, shared by packages/antigravity-cli and
# packages/antigravity-app, and the same as tools/claude-roll/pin.odin's
# valid_pin_url: under Google's download prefix as a plain path. A bare prefix
# test would take https://storage.googleapis.com/antigravity-public/../x,
# which an HTTP client resolves outside the prefix.
{ lib }:
let
  prefix = "https://storage.googleapis.com/antigravity-public/";
  plainPath =
    url:
    let
      rest = lib.removePrefix prefix url;
      segments = lib.splitString "/" rest;
    in
    lib.hasPrefix prefix url
    && rest != ""
    && builtins.match ".*[][ \t\n\r\\\\%?#].*" rest == null
    && !(lib.any (s: s == "." || s == "..") segments);
in
{
  inherit prefix plainPath;

  # checkUrl WHO URL: URL, or an evaluation error naming WHO and the prefix.
  checkUrl =
    who: url:
    lib.throwIfNot (plainPath url)
      "${who}: pin.url must be a plain path under ${prefix}, got ${url}"
      url;
}
