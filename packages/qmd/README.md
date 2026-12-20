# qmd

[qmd](https://github.com/tobi/qmd), a search engine for Markdown notes: keywords
(SQLite FTS5), embeddings (sqlite-vec) and reranking. `ravnix.wiki.search` puts it on
the server, where `ravnix-wiki refresh` and `ravnix-wiki search` run it
(`tools/ravnix-wiki/README.md`). nixpkgs lacks it.

The build does what upstream's own flake does: `bun install` from the lock file in a
derivation whose whole output is checked by one hash, without install scripts, then
`better-sqlite3` compiled with node-gyp. The result is 0.9 GB, because
`node-llama-cpp` brings its libraries for every graphics card. Nothing is left out, so
that the output keeps the hash that upstream publishes.

## Updating

1. Set `version` in `default.nix`, and both hashes to `lib.fakeHash`.
2. `nix build .#qmd` names the hash of the source, then the one of `node_modules`.
   Compare the second with `nodeModulesHashes.x86_64-linux` in upstream's `flake.nix`
   at that tag. Another bun in our nixpkgs may give another one.
3. Read upstream's `CHANGELOG.md` for the lines that `ravnix-wiki` reads:
   `Indexed: …` of `qmd update`, `still failed` of `qmd embed`, and
   `#id,score,qmd://COLLECTION/PATH` of `qmd query --files`.
