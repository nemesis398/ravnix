# handy

Handy, the offline speech-to-text app
([cjpais/Handy](https://github.com/cjpais/Handy)): nixpkgs' package in the
theme of the system. The laptop shape takes Handy's settings over from an
existing 0.10.0 install (`~/.local/share/com.pais.handy/`), and those settings
name what only 0.10.0 and later have: the Qwen3-ASR model and the
post-processing provider fields. The hold-to-talk key also relies on
`handy --toggle-post-process`. Until nixpkgs had 0.10.0 this package built
0.10.0 on nixpkgs' 0.9.8 recipe; since the bump of 2026-12-11 nixpkgs has
0.10.3, and only the theme is ravnix's.

Nothing installs this package by itself: `handy-launch` runs it
(`ravnix.handy`), and `modules/desktop/apps.nix` installs `handy-launch`.

## The autostart is ravnix's, and Handy's own toggle stays off

ravnix starts Handy at login through `handy-launch`'s entry,
`/etc/xdg/autostart/handy.desktop`. Handy has an autostart switch of its own
(`autostart_enabled` in `settings_store.json`, off by default), and with it on,
every start of Handy writes `~/.config/autostart/Handy.desktop` through
tauri-plugin-autostart, with `Exec=` set to the running program, which on NixOS
is `bin/.handy-wrapped` in the store. That entry skips the wrapper (no updater
switch, no ALSA plugin directory, no GIO and GStreamer paths) and
`handy-launch` (no iGPU pin, no wtype on PATH), so it can keep the NVIDIA card
awake. Its name differs from ravnix's, so both run at login and race: when the
pinned one loses, it forwards to the unpinned one, which then shows its window.
So keep Handy's own switch off, also in settings carried over from another
install; turning it off makes Handy delete its own entry at the next start.

## What the override changes

Only the theme (below). Evaluation stops when nixpkgs' Handy is older than
0.10.0, and when its wrapper sets `WEBKIT_DISABLE_DMABUF_RENDERER` again:
Handy picks the WebKit renderer itself from the WebKitGTK it is linked against
(`src-tauri/src/webkit_renderer.rs`) and skips that choice whenever the
variable is set. On WebKitGTK 2.54 the old setting draws the recording overlay
as a half-transparent ghost, so Handy picks `WEBKIT_DMABUF_RENDERER_FORCE_SHM=1`
there.

## The theme

The interface is in the theme of the system (`theme.nix`, docs/style.md). The
build appends a block of CSS, made from `ravnix.theme`, to Handy's
`src/styles/theme.css`, where every color of the app lives as a
`--light-color-*` / `--dark-color-*` pair that the overlay imports as well:

- Both palettes get the Mocha roles, so Handy's own `theme` setting (system,
  light, dark) and the GTK preference change nothing: it is pinned dark, and
  the setting stays in the UI without effect. Text is Text, the background
  Base, the brand color and the primary action the accent, errors Red,
  warnings Peach, success Green.
- Secondary text, edges and hover fills, which Handy mixes from a mid grey
  into transparency, are solid roles.
- Every radius is 0: the four tokens of `App.css`, Tailwind's radius scale,
  and a `border-radius: 0 !important` for the literal ones. The overlay's
  surface is opaque, and the primary button's text is the background color
  instead of white. The tooltip, which floats, is Base with a 1 px accent frame
  and Text text, without its arrow, where Handy draws a Text-colored block.
- App.css sets color-scheme, the log surface and the scrollbar thumb again
  after the block, by the media query and by Handy's setting, so those are
  taken with `!important`; Tailwind's white and black (the switch knob, the
  radio mark, the dialog scrim) are Text and Crust.
  `tests/desktop/handy-theme-cascade.nix` builds the frontend and asks
  headless Helium for the computed values under Handy's "light" setting.
- The font is the theme's, in Tailwind's default family and Handy's stacks.

The CSS is the frontend, which is embedded in the program, so another accent
rebuilds Handy (about half an hour); with the default accent it is the same
derivation as `self.packages.handy`. `modules/desktop/apps.nix` passes the
host's theme through `handy-launch`. Every substitution fails the build when
its text is gone, so a bump that moves one stops instead of going unthemed.
`tests/desktop/handy-theme.nix` runs the patch on a copy of the source and
reads the result; it does not compile anything.

What stays Handy's, and why, is the Handy entry in the exception list of
`modules/desktop/apps.nix`: motion, shadows, Tailwind's alpha tints, the
mascot and wordmark, the tray icon, the CJK subset font and the onboarding
demo.

## What it costs

No binary cache has this Handy, since the theme changes its source, so the first build, and the check
`desktop-handy` that tests against it, compile it from source: about half an
hour at cores 4. The full gate (before a push to `main`, and detached after a
branch push) pays that again after every nixpkgs bump that changes one of its
inputs.

## A bump

A nixpkgs bump that moves Handy rebuilds it. Then build `desktop-handy`: it
reads in the source what `handy-ptt` relies on (`--toggle-post-process`
forwarded to the running instance, SIGUSR2 as the plain toggle, the
transcription worker's process name `Handy-worker`, the PulseAudio client name
`cpal-pulseaudio-PID` and the model catalog) and runs `handy --help` for the
flags. A failure there means the driver has to be looked at again, not the
test. `desktop-handy-theme` fails when a substitution of the theme no longer
finds its text in the new source.

## Findings that are not fixed

- Handy (0.10.0 and later) runs its transcription in a child process, which it names
  `Handy-worker`. `handy-ptt` asks `pgrep -x` for `.handy-wrapped` or `handy`,
  so the worker never matches (the check runs a decoy). A later Handy that
  renames it to `handy` would make `pgrep -o` pick whichever is older.
- Dropping `WEBKIT_DISABLE_DMABUF_RENDERER` keeps WebKit's compositor running
  on the GPU that `handy-launch` pins (Mesa through
  `__EGL_VENDOR_LIBRARY_FILENAMES`). Only huginn shows that the NVIDIA card
  stays suspended with it (Task 3.7 measures it, `packages/handy-launch`).
- The build runs Handy's cargo tests, as nixpkgs' recipe does, with the same
  two skipped.
