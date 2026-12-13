# helium-iso-dates

Dates as 2026-12-13 and times as 15:04 in the web pages of Helium: an unpacked
Chromium extension with one content script. `packages/helium` loads it at every
start beside the theme (`isoDatesExtension`), and `ravnix.apps.heliumIsoDates`
turns it on.

Chromium takes its date format from its interface language alone, never from
`LC_TIME`. It has only `en-US` and `en-GB`, and neither writes ISO dates. The
formats of `en-SE` (English in Sweden) do, and a page can ask for them although
the browser has no such interface. So the script changes what a page gets when
it leaves the format to the browser.

## What changes

- `Intl.DateTimeFormat` and the `toLocaleString` methods of `Date` and
  `Temporal` use `en-SE` when a page leaves the locale to the browser: it gives
  none, an empty list, or the array `navigator.languages` itself.
- A locale that a page names keeps its format, the browser's own included. In an
  `en-GB` browser, `d.toLocaleDateString("en-GB").split("/")` looks to the
  script just like `d.toLocaleDateString(navigator.language)`, and a wrong date
  is worse than one in another order.
- Words stay English: a page that asks for the month's name gets
  "13 December 2026".
- A format still reports the browser's own locale in `resolvedOptions()`.
  Pages hand that on to number formats, and `en-SE` writes 1 234,5.
- Only an English browser is changed. In any other language the script does
  nothing, because `en-SE` would put English words into its dates.

The extension has no permission, no storage and no network access, and
`navigator.language` is what it was. It runs in every frame, including
`about:blank`, `srcdoc`, `blob:` and `data:` frames.
`tests/desktop/helium-iso-dates.nix` runs the browser headless and compares
everything else a page can see (the type and message of errors, names, lengths,
property flags) with the same browser without the extension.

## Known gaps

- The browser's own parts keep the format of the interface language: the
  fields of `<input type="date">`, the history, the downloads.
- A page that passes on `navigator.language`, a copy of `navigator.languages` or
  the locale a format reports (Luxon does the last) keeps the browser's format:
  the script cannot tell these from a locale named for a fixed layout.
- `en-SE` has no ISO form for a day and month without a year (13/12) or for a
  range of days (`formatRange`: 13/12/2026 – 14/12/2026), nor for a date with
  its `era`. In an `en-US` browser these turn from month first to day first, so
  use `en_GB`.
- `en-SE` has no short names for British and American time zones: a page that
  asks for `timeZoneName` gets `GMT+1` instead of `BST`, `GMT-5` instead of
  `EST`.
- No content script runs in a worker (dedicated, shared or service), so a date
  formatted there keeps the browser's format. Shadow realms, which this
  Chromium does not have, would have their own `Intl` as well.
- A page that writes its dates itself, or with a library that brings its own
  formats, keeps them. So does one whose server writes them.
- `Function.prototype.toString` gives `function () { [native code] }` for the
  replaced functions, without the name, and the `stack` of an error they throw
  has a `chrome-extension://` line. A page can tell that the script is there.
- Private windows probably keep the browser's format, because Chromium leaves
  extensions out of them unless the user allows each. Not verified in a real
  one.
