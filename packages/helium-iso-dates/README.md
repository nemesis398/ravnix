# helium-iso-dates

Dates as 2026-12-13 and times as 15:04 in the web pages of Helium: an unpacked
Chromium extension with one content script. `packages/helium` loads it at every
start beside the theme (`isoDatesExtension`), and `ravnix.apps.heliumIsoDates`
turns it on.

Chromium takes its date format from its interface language alone, never from
`LC_TIME`. It has only `en-US` and `en-GB`, and neither writes ISO dates. The
formats of `en-SE` (English in Sweden) do, and a page can ask for them although
the browser has no such interface. So the script changes what a page gets when
it asks for the browser's own format.

## What changes

- `Intl.DateTimeFormat` and the `toLocaleString` methods of `Date` and
  `Temporal` use `en-SE` when a page gives no locale, or gives the browser's
  own: `navigator.language`, `navigator.languages` or the locale a format
  reports. Any other locale is untouched.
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
everything else a page can see (errors, names, lengths, property flags) with
the same browser without the extension.

## Known gaps

- The browser's own parts keep the format of the interface language: the
  fields of `<input type="date">`, the history, the downloads.
- A page that asks for `en-GB` by name in an `en-GB` browser gets ISO dates
  too: that cannot be told from `navigator.language`.
- `en-SE` has no ISO form for a day and month without a year (13/12) or for a
  range of days (`formatRange`: 13/12/2026 – 14/12/2026). In an `en-US` browser
  these turn from month first to day first, so use `en_GB`.
- No content script runs in a worker (dedicated, shared or service), so a date
  formatted there keeps the browser's format. Shadow realms, which this
  Chromium does not have, would have their own `Intl` as well.
- A page that writes its dates itself, or with a library that brings its own
  formats, keeps them. So does one whose server writes them.
- `Function.prototype.toString` gives `function () { [native code] }` for the
  replaced functions, without the name. A page can tell that they are replaced.
