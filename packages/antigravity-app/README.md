# antigravity-app

The Antigravity desktop App, the Electron window ("the Hub") in which the
agent runs, from the `Antigravity.AppImage` that Google's App update manifest
lists on its public `antigravity-hub` bucket. nixpkgs has no App; its
`antigravity-ide` is the VS Code fork, a different download and build. ravnix
installs the App on the laptop shape through Task 2.3's
`ravnix.antigravity.app.enable`.

The pin is `pin.json`: version, URL and the base64 SHA-512 of the AppImage, as
the manifest gives them. Up to 2.41.3 the package was built from the `.deb`; since
2.43.1 the manifest lists the AppImage alone, and only what it lists has a
published hash. A pin whose URL is not a
plain path under `https://storage.googleapis.com/antigravity-public/` is
refused at evaluation with a message naming that prefix (`lib/antigravity-pin.nix`,
shared with `antigravity-cli`).

## What the package does

- Unpacks the AppImage (`appimageTools.extract`, which never runs it), copies
  its tree into `lib/antigravity-app/` without what makes it an AppImage
  (`AppRun`, its menu entry, `usr/`), and installs the icon. It patches every ELF
  with `autoPatchelfHook` (the Electron binary `antigravity-app`, `language_server`,
  `chrome_crashpad_handler`, `libffmpeg.so`, `libvk_swiftshader.so`,
  `libvulkan.so.1`), keeping the `$ORIGIN` rpath so the bundled
  `libffmpeg.so` is found. `libffmpeg.so` is the one dependency not in the
  store.
- Fails the build when there is a `resources/package-type`. The `.deb` had one,
  and without it `electron-updater` takes its `AppImageUpdater` path, which is
  inert without `APPIMAGE`.
- Installs `bin/antigravity-app`, a wrapper that seeds the App's updater
  switch off, unsets `APPIMAGE`, and adds `--ozone-platform-hint=auto` before
  the user's arguments (so a later flag the user passes wins). Sandbox flags:
  no `--no-sandbox` is added. `chrome-sandbox` is mode 0755 and
  cannot be setuid in the store, so Electron uses the user-namespace sandbox,
  which NixOS allows by default; a host that disables unprivileged user
  namespaces needs `--no-sandbox` passed by the user. The package was built
  and checked, but the App was **not started**: the test environment has no
  display and no sign-in.
- Writes `share/applications/antigravity-app.desktop` (`Name=Antigravity`,
  `Exec=<package>/bin/antigravity-app %U`, `Icon=antigravity-app`,
  `StartupWMClass=antigravity-app`, `MimeType=x-scheme-handler/antigravity;`,
  `Categories=Development;`); the AppImage's own entry runs
  `AppRun --no-sandbox`, so the package replaces it with one pointing at the
  wrapper. The App gives its windows the name of that entry (`desktopName` in its
  `package.json`, since 2.43.1 at the latest). The icon is
  `share/icons/hicolor/512x512/apps/antigravity-app.png`.

### Theme injection (Task 2.8)

- The package takes `themeCss ? null` (a path). Null builds the App unpatched.
  A non-null stylesheet rewrites `resources/app.asar` in the install phase
  (`passthru.patchAsar`): `asar extract`, check `package.json` (`main` must be
  `dist/main.js` and `type` must not be `module`, or the `require` on line 2
  of an ES module would throw before the App starts), copy `ravnix-theme.js`
  and the CSS to `dist/ravnix-theme.js` and `dist/ravnix-theme.css`, insert
  `require('./ravnix-theme.js');` as line 2 of `dist/main.js`, then pack into
  a temporary asar and check that its unpacked set equals the original's.
  Only `app.asar` is replaced: the original `app.asar.unpacked` tree stays
  untouched, so its file modes and sizes survive. The patch step fails the
  build, naming the anchor, unless line 1 of `dist/main.js` is exactly
  `"use strict";`, and names `package.json` on a wrong `main` or a `module`
  type.
- `ravnix-theme.js` reads `ravnix-theme.css` next to it once, hooks
  `app.on('web-contents-created', ...)` and on each `dom-ready` calls
  `contents.insertCSS(css, { cssOrigin: 'user' })` when the URL is `http:` on
  host `127.0.0.1` (the language server's origin). Every exception is caught
  and logged, never thrown: the App starts without its theme rather than not
  at all.
- `modules/desktop/antigravity-app-theme.nix` generates the stylesheet from
  `ravnix.theme.{roles,palette}` and `modules/desktop/antigravity-app.nix`
  passes it as `themeCss`. The App's `~/.gemini/config/config.json` (the file
  with the login) is never written. Colors become the shadcn and SDK custom
  properties, every radius variable is `0`, a universal rule squares anything
  that still sets a literal radius, and shadows and backdrop blur are off. The
  variables are set on the App's re-declaring selectors, not `:root` alone:
  `:root, .dark, .dark-theme, .vscode-dark, .vscode-light, [data-theme],
  [data-agy-theme], .theme-dark, .theme-light, .agy-inset-shell,
  [class*="agy-session-tone-"], [style*="--"]` (its own theme classes, data
  attributes and inline variables from the theme picker). The App's seasonal
  decoration, the `data-testid` values starting `holiday-` (a WebGL frost
  overlay and a snow ridge on the composer, animated and translucent), is
  hidden by `[data-testid^="holiday-"] { display: none !important; }`. The
  universal rule also sets `transition: none` and `animation: none`
  (`!important`), so CSS motion is off.
- Style exception (docs/style.md rule 9), stated in
  `modules/desktop/antigravity-app.nix`: motion the App drives from
  JavaScript (the WebGL effects, scripted scrolling) cannot be reached from
  CSS and stays; the translucent
  overlays and illustration variables in the theme module's skip set keep the
  App's values, since the palette has no translucent color and the
  illustrations are artwork.
- Known finding: every Tailwind step of a hue maps to one color, so a
  `bg-red-950 text-red-400` pair would show red on red (not seen in use).
- `tests/theme/antigravity-app.nix` checks the rendered CSS with the Mauve,
  Teal and Sky accents; `tests/antigravity/app-theme-hook.nix` checks the
  patched and unpatched asars.

## Facts for Tasks 2.7, 2.8 and 2.9

All of these are **read from the files** of the 2.41.1 `.deb` (its
`resources/app-update.yml`, `resources/app.asar`, and the strings of
`resources/bin/language_server`), not from a running App: no display and no
sign-in were available. Anything marked **not found** was searched for and
is absent from the files.

### Update source and published hash (Task 2.7)

**Read from the files, and from the manifest fetched on 2026-12-16.**
`resources/app-update.yml`:

```
provider: generic
url: https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/manifest/
updaterCacheDirName: antigravity-updater
```

`resources/app.asar`'s `dist/updater.js` sets
`autoUpdater.channel = \`latest-${process.arch}\`` on Linux (and macOS), so
the channel file on Linux x64 is
`https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/manifest/latest-x64-linux.yml`
(HTTP 200 on 2026-12-16; the shorter `latest-linux.yml` is 404). It is a YAML
file that named `version: 2.41.1` and two entries under `files:`, each with
`url`, `sha512` (base64) and `size`:

- `https://storage.googleapis.com/antigravity-public/antigravity-hub/2.41.1-6030960702128128/linux-x64/Antigravity.AppImage`
  (`size: 237976693`); its `sha512` is also the manifest's top-level `sha512`
  and `path: Antigravity.AppImage`;
- `https://storage.googleapis.com/antigravity-public/antigravity-hub/2.41.1-6030960702128128/linux-x64/Antigravity.deb`
  (`size: 197684508`).

So the source **publishes a hash**, but it is **base64 `sha512` for the
AppImage and the .deb only**. On 2026-12-27 the manifest of 2.43.1 listed the
AppImage alone. The package's pin is the AppImage entry; Task 2.7 checks a changed App pin against that entry in
`version`, `url` and `sha512`. **Not found:** any `sha256`, and any entry for
`Antigravity.tar.gz` (the tarball URL from the download page). The
`antigravity-hub-auto-updater` service also has `/releases`, which maps a
version to its execution id (used by `wsl.js` to locate artifacts); `wsl.js`
names the insiders channel at
`https://storage.googleapis.com/antigravity-public/insiders/latest-<arch>-linux.yml`.

The stale URL from the recon, `/api/update/linux-x64/stable/latest` (which
named 2.0.6), is **not** the App's updater: it appears only in
`dist/ideInstall/constants.js`, for the separately installed IDE
(`antigravity-ide-auto-updater-…`).

### Settings directory (Task 2.9's live check)

**Read from the files.** `dist/paths.js` and `dist/lsDefaults.js`:

- App state: `~/.gemini/antigravity/` (`getAppDataDir`: `app.getName()` is
  `Antigravity` from `package.json`, lowercased; the language server is
  started with `--app_data_dir antigravity`). Its `system/brain/artifacts`,
  `builtin/`, and `transcript.jsonl` sit there.
- Shared settings state: `~/.gemini/config/config.json` (`getSettingsPbPath`).
- Electron user data, under `$XDG_CONFIG_HOME` (default `~/.config`):
  `~/.config/Antigravity/`, holding `app_storage.json` (the UI's key-value
  store the updater switch lives in), `window_state.json`,
  `DevToolsActivePort`, and logs under `logs/`.

### Does it read `~/.gemini/config` and `~/.gemini/antigravity-cli/settings.json`?

**Read from the files, not run in the App.** The App spawns
`resources/bin/language_server` (`dist/languageServer.js`); that same binary
is the CLI's language server. Its embedded strings and help text name, under
the global config directory `~/.gemini/config/`:

- MCP: `mcp_config.json` (`~/.gemini/config/mcp_config.json`);
- plugins: `plugins/<name>/`, `plugins/<plugin>/sidecars/`, `plugins/tasks/`;
- skills: `skills/<name>/SKILL.md`; workflows and `global_workflows/`;
- hooks: a `hooks.json` loader with the hook events and handler validation,
  and `~/.gemini/config/` as the location of the agent's hook/permission
  configuration; the config directory is also where `config.json` lives;
- rules: `~/.gemini/GEMINI.md` (the CLI recon confirmed it read a
  `~/.gemini/config/hooks.json` hook).

**Read from the files, not run in the App.** The same binary documents
`~/.gemini/antigravity-cli/settings.json` as "The CLI is configured via
**`~/.gemini/antigravity-cli/settings.json`**" and carries the permission
machinery (`permissions`, `toolPermission` with `always-proceed`, and the
permission-rule strings). The App passes `--subclient_type hub` to the
language server, so live confirmation that the App applies every one of these
is Task 2.2 Step 4 on huginn.

### The switch that turns its updater off, and what remains

**Read from the files.** The App's setting is `autoCheckForUpdates`
(`SettingsService` in `dist/services/settingsService.js`, default `true`),
stored in `~/.config/Antigravity/app_storage.json` as the **string**
`"false"` (or `"true"`; `SettingsService.getSetting` compares the stored
value with the string `'true'`). `dist/updater.js` reads it 10 s after startup
and on change; while false it stops the periodic check (every 60 min), so no
`update-available` state is broadcast and the App does not nag. The wrapper
writes `"autoCheckForUpdates": "false"` into `app_storage.json` before
launching only when the file or the key is absent (a corrupt or unreadable
file is left alone), so a user's later choice in the App is kept.

**Read from the files, what remains:**

- `autoUpdater.autoDownload = true` and `autoInstallOnAppQuit = true`; neither
  downloads without a check.
- Manual paths bypass the setting: the preload exposes
  `electronUpdater.checkForUpdates()` and `applyUpdate()` to the renderer,
  and the main process's host bridge gives the language server
  `getUpdateStatus` / `applyUpdate` (`dist/main.js`, `dist/updater.js`). The
  application menu adds "Check for Updates" **only on macOS**
  (`dist/menu.js`); on Linux it is not in the menu.
- On Linux `electron-updater` chooses `AppImageUpdater` (the AppImage
  has no `resources/package-type`, which would name another one). `AppImageUpdater.isUpdaterActive()` returns
  `false` and logs a warning when `APPIMAGE` is unset, so a store install can
  never download or replace itself; the wrapper also runs with `APPIMAGE`
  unset. If a host sets `APPIMAGE` for the App, that guard is gone and the
  AppImage would be replaced.

### How it takes a theme (Task 2.8)

**Read from the files, not run.**

- `dist/utils.js` `getThemeMode()` reads `~/.gemini/config/config.json`
  `userSettings.themeMode`. A value containing `INHERIT` follows the OS
  (`nativeTheme.shouldUseDarkColors`), one containing `LIGHT` is light,
  everything else is dark; a missing file gives dark. The language server's
  `jetbox_state_pb.ThemeMode` enum has `THEME_MODE_INHERIT`,
  `THEME_MODE_LIGHT` and `THEME_MODE_DARK`.
- The Hub window's backdrop can be set by `hubSurfaceBackgroundColor` (a
  six-digit RGB value written with a leading `#`) in `app_storage.json`;
  otherwise `dist/utils.js` uses its light constant `FAFAFA` or its dark
  constant `131313` (each written with a leading `#` in the source).
- The language server's `UserSettings` protocol carries custom theme seeds:
  `customThemeSeedsLight`, `customThemeSeedsDark`, `pluginThemeLight`,
  `pluginThemeDark`, each a `CustomThemeSeeds` with `background`, `primary`,
  `primaryForegroundOverride`, `foregroundOverride`, `codeForegroundOverride`
  and `preset`. These live in `~/.gemini/config/config.json`'s `userSettings`
  (the language server warns against hand-editing that file while it runs;
  its Appearance UI writes it).
- **Not found:** a CSS file, a VS Code-style theme extension or theme
  directory, or any other custom-theme mechanism in `resources/app.asar` or
  the language server strings. The renderer UI itself is served by the
  language server, not unpacked in `app.asar`, so how the Appearance screen
  writes the seeds is not read from a running App.
