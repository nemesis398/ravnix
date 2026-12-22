# zxing-reader (packages/zxing-reader): the ZXingReader that skrá reads ASN
# stickers and separator sheets with, called the way skrá calls it (its
# internal/helper): the formats from its own help, then `-errors -json` on a
# picture.
{
  self,
  pkgs,
  system,
  ...
}:
pkgs.runCommand "packages-zxing-reader"
  {
    nativeBuildInputs = [
      self.packages.${system}.zxing-reader
      pkgs.jq
    ];
  }
  ''
    ZXingReader --help >help
    grep -q 'Supported formats are' help || { cat help >&2; exit 1; }

    ZXingWriter qrcode ASN00042 code.png
    ZXingReader -errors -json code.png >read.json
    jq -es 'any(.[]; .Text == "ASN00042" and .Format != null and .Position != null)' read.json >/dev/null ||
      { cat read.json >&2; exit 1; }
    touch $out
  ''
