# rbw-ng's source at the reviewed tag (packages/rbw-ng/README.md), for
# callPackage: the VM test reads tools/scripting-check from it, and the
# package builds from it, so both pin the same tree.
{ fetchFromGitHub }:
fetchFromGitHub {
  owner = "TimotheFCN";
  repo = "rbw-ng";
  tag = "1.20.0";
  hash = "sha256-q2ackTZ+YGkiH3DIAHe2WSBxwYtBGCBgWSsm5pAUQiw=";
}
