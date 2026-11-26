# cdp-drive

A small client for the Chrome DevTools Protocol, carried over from the Fedora
setup (`stow/bin-cdp-drive`). It drives a browser that was started with a debug
port (`CDP_PORT`, 9444 by default), so that a secret goes from the clipboard
into a page and neither a command line nor a transcript holds it. `cdp-drive`
with no argument prints the usage and exits 2.

The package wraps the script with the store's `nodejs_22` and puts `nodejs` and
`wl-clipboard` at the end of the `PATH` (a `wl-paste` earlier on it wins, which
the test uses). `modules/desktop/cdp-drive.nix` puts it on the laptop's `PATH`.
The check `desktop-cdp-drive` (`tests/desktop/cdp-drive.nix`) runs every command
against a headless Helium with a debug port.

## What changed from the original

The test found each of these broken, and each is fixed in the script:

- A port with no browser ended in an uncaught `fetch failed` and a stack trace
  that named no port. It now says `no browser answers on the debug port N`, exit 1.
- A browser that went away mid-command left the command hanging, or Node ended
  with "unsettled top-level await" (exit 13): a closed socket drops what is
  sent without an error. Now every request that waits ends with `the browser on
  the debug port N went away`, and a send on a closed socket does the same.
- `download` closed its session at once, and Chromium forgets the download
  folder with the session, so nothing was written. It now waits for
  `Browser.downloadProgress` (30 s at most) and prints how the download ended.
- `upload` first read the foot after the file went in, so a page that
  answers at once showed no change. It reads the foot first now.
- An unknown command printed a line and exited 0. It now goes to stderr, exit 2.
- A command that throws (`goto` without a URL, say) ended in a stack trace; it
  is now `cdp-drive: MESSAGE`, exit 1.

## Findings that are not fixed

- `goto` waits a fixed 1200 ms instead of the load event, and ignores the
  `errorText` of `Page.navigate`: a failed navigation looks like a success.
- The commands work on the first page of the browser; with several tabs open
  there is no way to choose one.
- `wait` and the other commands that run JavaScript turn a page exception into a
  string `the page says: ...`, which is true for `wait`, so `wait` ends at once
  and prints the error.
- `clipboard()` turns a failed `wl-paste` into an empty text, so
  `fillclipboard` fills an empty value and says `0 characters` with exit 0.
- `typeclipboard` takes only an `INPUT` as the focused field, not a `TEXTAREA`
  or a content-editable element; `fill` needs an element with a `value`.
- `fill TEXT` puts the text on the command line, where every process of the user
  can read it: only `fillclipboard` and `typeclipboard` keep a secret out.
- `upload` always watches 4 seconds, and needs an element with the id `foot`
  (the original was written for one page); without it the command ends with the
  page's error text as the foot.
- The test browser runs with `--no-sandbox`, because the build sandbox has no
  user namespaces; the script itself starts no browser.
