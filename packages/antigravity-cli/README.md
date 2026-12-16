# antigravity-cli

Google's unfree terminal agent client, installed as `bin/agy`. The binary
comes from Google's public download bucket and is patched for the store by
`autoPatchelfHook`; the package checks its own version with `versionCheckHook`.

## The pin

`pin.json` holds the version, URL and SHA-512 (hex, as the manifest gives it)
of the Linux amd64 CLI:

    { "version", "url", "sha512" }

It is taken from Google's CLI update manifest:

    https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_amd64.json

The URL must start with `https://storage.googleapis.com/antigravity-public/`.
A pin with any other URL is refused at evaluation with a message naming that
prefix.

## Who moves the pin

The version in this file is the fallback for a checkout and for any host that
does not pass its own pin. The update timer (`tools/claude-roll update
--product antigravity`) moves the live pin in the private flake's pin file
(`ravnix.antigravity.pins`), not this one: it takes only the pin file from the
candidate and validates the URL and the manifest's SHA-512 before building.
A host passes its pin through `pkgs.ravnix.antigravity-cli.override { pin = …;
}`; `passthru.pin` is the pin the package was built with.
