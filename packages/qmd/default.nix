# qmd, the search engine for Markdown notes that ravnix.wiki.search runs on
# the server. nixpkgs lacks it (checked 2026-12-19). Built as upstream's own
# flake builds it; README.md has the update steps and what is left out.
{
  lib,
  stdenv,
  stdenvNoCC,
  fetchFromGitHub,
  bun,
  makeWrapper,
  node-gyp,
  nodejs,
  python3,
  sqlite,
}:
let
  version = "2.9.0";
  src = fetchFromGitHub {
    owner = "tobi";
    repo = "qmd";
    tag = "v${version}";
    hash = "sha256-EMBy/6UJQhp0C/kTwnxc0eXnb4iDH6TEK/FaZH4fhRU=";
  };

  # What bun.lock pins, fetched once and checked by the hash of the whole
  # tree. No install script runs.
  nodeModules = stdenvNoCC.mkDerivation {
    pname = "qmd-node-modules";
    inherit version src;
    nativeBuildInputs = [ bun ];
    dontConfigure = true;
    buildPhase = ''
      export HOME=$(mktemp -d)
      bun install --backend copyfile --frozen-lockfile --ignore-scripts \
        --no-progress --production
    '';
    installPhase = ''
      mkdir -p "$out"
      cp -R node_modules "$out/"
    '';
    dontFixup = true;
    outputHash = "sha256-kJxkCAZSLpOnocrhhV+8MK1m+U1WMtp0YGINCgZIts8=";
    outputHashAlgo = "sha256";
    outputHashMode = "recursive";
  };
in
stdenv.mkDerivation {
  pname = "qmd";
  inherit version src;

  nativeBuildInputs = [
    bun
    makeWrapper
    node-gyp
    nodejs
    python3 # node-gyp compiles better-sqlite3
  ];
  buildInputs = [ sqlite ];

  dontConfigure = true;
  buildPhase = ''
    runHook preBuild
    export HOME=$(mktemp -d)
    cp -R ${nodeModules}/node_modules ./
    chmod -R u+w node_modules
    (cd node_modules/better-sqlite3 && node-gyp rebuild --release --nodedir=${nodejs})
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib/qmd" "$out/bin"
    cp -r node_modules src skills package.json "$out/lib/qmd/"
    makeWrapper ${lib.getExe bun} "$out/bin/qmd" \
      --add-flags "$out/lib/qmd/src/cli/qmd.ts" \
      --set LD_LIBRARY_PATH "${
        lib.makeLibraryPath [
          sqlite
          stdenv.cc.cc.lib
        ]
      }"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    export HOME=$(mktemp -d)
    mkdir -p "$HOME/notes"
    echo '# Rhubarb needs two winters' > "$HOME/notes/rhubarb.md"
    "$out/bin/qmd" --version | grep -F 'qmd ${version}'
    "$out/bin/qmd" collection add "$HOME/notes" --name notes
    "$out/bin/qmd" search rhubarb --files | grep -F 'qmd://notes/rhubarb.md'
    runHook postInstallCheck
  '';

  meta = {
    description = "Search engine for Markdown notes: keywords, embeddings and reranking";
    homepage = "https://github.com/tobi/qmd";
    license = lib.licenses.mit;
    mainProgram = "qmd";
    platforms = [ "x86_64-linux" ];
  };
}
