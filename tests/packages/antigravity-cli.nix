# antigravity-cli (packages/antigravity-cli): the package is Google's unfree
# CLI, installed as bin/agy; its `--version` prints the version of its pin, its
# mainProgram is agy and its license unfree. A pin whose URL is outside the
# accepted download prefix is refused at evaluation, naming the prefix.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  unfree = import ../../lib/unfree.nix { inherit lib; };
  # The package is unfree, so this check builds it with a pkgs that allows the
  # names of lib/unfree.nix, as a VM node does (packages/README.md).
  pkgs' = import inputs.nixpkgs {
    inherit system;
    config.allowUnfreePredicate = unfree.predicate { };
    overlays = [ self.overlays.default ];
  };
  package = pkgs'.ravnix.antigravity-cli;
  acceptedPrefix = "https://storage.googleapis.com/antigravity-public/";
  version = package.passthru.pin.version;

  failures =
    lib.optional (package.meta.mainProgram != "agy")
      "meta.mainProgram is ${builtins.toJSON (package.meta.mainProgram or null)}, not agy"
    ++ lib.optional (package.meta.license != lib.licenses.unfree)
      "meta.license is not unfree";

  badUrls = [
    "https://example.invalid/antigravity-cli/${version}/linux-x64/cli_linux_x64.tar.gz"
    "${acceptedPrefix}../other-bucket/cli_linux_x64.tar.gz"
    "${acceptedPrefix}antigravity-cli/./x/cli_linux_x64.tar.gz"
    "${acceptedPrefix}antigravity-cli/x%2F..%2Fy.tar.gz"
    "${acceptedPrefix}"
  ];

in
pkgs.runCommand "packages-antigravity-cli"
  {
    nativeBuildInputs = [
      pkgs.nix
      pkgs.gnugrep
      pkgs.coreutils
    ];
  }
  (
    if failures != [ ] then
      ''
        printf '%s\n' ${lib.escapeShellArgs failures} >&2
        exit 1
      ''
    else
      ''
        export HOME=$TMPDIR NIX_STATE_DIR=$TMPDIR/state NIX_LOG_DIR=$TMPDIR/log
        failed=0
        fail() { printf 'FAIL: %s\n' "$*"; failed=1; }
        badPinExpr() {
          printf '%s' "let pkgs = import ${inputs.nixpkgs} { system = \"${system}\"; config.allowUnfree = true; };
            in (pkgs.callPackage ${self}/packages/antigravity-cli { }).override {
              pin = { version = \"${version}\"; url = \"$1\"; sha512 = \"${package.passthru.pin.sha512}\"; };
            }"
        }

        printed="$(${package}/bin/agy --version)"
        [ "$printed" = ${lib.escapeShellArg version} ] \
          || fail "agy --version printed '$printed', expected '${version}'"

        for url in ${lib.escapeShellArgs badUrls}; do
          if nix-instantiate --eval --strict --store dummy:// --expr "$(badPinExpr "$url")" >out.txt 2>err.txt; then
            fail "a pin with the url $url evaluated"
          else
            grep -qF -- ${lib.escapeShellArg acceptedPrefix} err.txt \
              || fail "the refusal of $url does not name the accepted prefix: $(cat err.txt)"
          fi
        done

        [ "$failed" = 0 ] && touch $out || exit 1
      ''
  )
