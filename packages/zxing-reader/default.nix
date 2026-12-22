# ZXingReader, the barcode reader skrá's service calls by that name to read
# ASN stickers and separator sheets (modules/desktop/skra.nix). It is one of
# the example programs of zxing-cpp, which nixpkgs builds the library without,
# so this is nixpkgs' zxing-cpp with the examples on. ZXingWriter and
# ZXingBarcodeFormat come with them, into the same bin/. What they read images
# with, stb, is a build input of nixpkgs' package already.
# tests/packages/zxing-reader.nix reads a code with it the way skrá does.
{ lib, zxing-cpp }:
zxing-cpp.overrideAttrs (old: {
  pname = "zxing-reader";
  # The later definition of a CMake variable wins, so this turns the examples
  # on over nixpkgs' -DZXING_EXAMPLES=OFF.
  cmakeFlags = old.cmakeFlags ++ [ (lib.cmakeBool "ZXING_EXAMPLES" true) ];
  meta = old.meta // {
    description = "ZXingReader, the barcode reader among zxing-cpp's examples";
    mainProgram = "ZXingReader";
  };
})
