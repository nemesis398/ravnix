# Whether nixpkgs' rbw has caught up with ours: it is rbw-ng (its source URL
# or homepage names the fork) at our version or later. Then the fork's package
# and the default in modules/common/rbw.nix can go; tests/common/
# rbw-ng-upstream.nix fails the gate at that point.
{ lib }:
{ nixpkgsRbw, ours }:
let
  mentionsFork = s: lib.hasInfix "rbw-ng" (toString s);
in
(mentionsFork (nixpkgsRbw.src.url or "") || mentionsFork (nixpkgsRbw.meta.homepage or ""))
&& lib.versionAtLeast nixpkgsRbw.version ours.version
