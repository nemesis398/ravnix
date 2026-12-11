# Handy, the offline speech-to-text app: nixpkgs' package in the theme of the
# system.
#
# huginn takes Handy's settings over from Fedora, which ran 0.10.0: the
# Qwen3-ASR model, the post-processing provider and `--toggle-post-process`
# are 0.10.0's. Until nixpkgs had 0.10.0 this package carried 0.10.0 on
# nixpkgs' 0.9.8 recipe; nixpkgs has had 0.10.3 since the bump of 2026-12-11,
# and its recipe no longer sets WEBKIT_DISABLE_DMABUF_RENDERER, which the
# override used to drop so that Handy picks its WebKit renderer itself
# (src-tauri/src/webkit_renderer.rs). Evaluation stops if nixpkgs ever falls
# below 0.10.0 or sets that variable again.
#
# What stays is the interface in the theme of the system (theme.nix): the
# build appends a block of CSS made from ravnix.theme to Handy's theme.css,
# sets the four radius tokens of App.css to 0, makes the overlay's surface
# opaque and the primary button's text the background color. The CSS is the
# frontend, so it is embedded in the program, and a change of accent rebuilds
# Handy. With the default accent the block is the same text and the build the
# same derivation.
#
# Everything else is nixpkgs' recipe as it is: the wrapper with the updater
# off, the ALSA plugin directory, the Vulkan build of transcribe-cpp, the
# patched tray library, and the tests. A nixpkgs bump that moves Handy has to
# re-check what tests/desktop/handy.nix asserts about the source (the flags,
# the forwarding, SIGUSR2, the worker's process name, the PulseAudio client
# name, the model catalog).
{
  lib,
  writeText,
  handy,
  # { palette, roles, font } of config.ravnix.theme; the desktop module passes the
  # host's. Null is the theme module's own default (Mocha, the Mauve accent).
  theme ? null,
}:
let
  css = import ./theme.nix {
    inherit lib;
    theme = if theme == null then import ../../lib/default-theme.nix { inherit lib; } else theme;
  };
  themeCss = writeText "handy-theme.css" css.css;
  overlayCss = writeText "handy-overlay-theme.css" css.overlayCss;

  # Run in the unpacked source, by postPatch and by tests/desktop/handy-theme.nix.
  # Every substitution fails when its text is not found, so a newer Handy that
  # moved one stops the build instead of going unthemed. The radius tokens are
  # Tailwind's in App.css's @theme; the button text is the primary variant's;
  # the tooltip floats, so it is Base with a 1 px accent frame and no arrow
  # (docs/style.md rules 1 and 2), where Handy draws it as a Text-colored block.
  themePatch = ''
    cat ${themeCss} >> src/styles/theme.css
    cat ${overlayCss} >> src/overlay/RecordingOverlay.css
    substituteInPlace src/App.css \
      --replace-fail '--radius-panel: 16px;' '--radius-panel: 0;' \
      --replace-fail '--radius-card: 12px;' '--radius-card: 0;' \
      --replace-fail '--radius-control: 10px;' '--radius-control: 0;' \
      --replace-fail '--radius-chip: 6px;' '--radius-chip: 0;'
    substituteInPlace src/components/ui/Button.tsx \
      --replace-fail '"text-white bg-background-ui' '"text-background bg-background-ui'
    substituteInPlace src/components/ui/Tooltip.tsx \
      --replace-fail 'rounded-[9px] bg-plum px-[11px]' 'bg-background border border-logo-primary px-[11px]' \
      --replace-fail 'text-background shadow' 'text-text shadow' \
      --replace-fail 'rotate-45 rounded-[1.5px] bg-plum' 'rotate-45 hidden'
  '';
in
lib.throwIfNot (lib.versionAtLeast handy.version "0.10.0")
  "packages/handy: nixpkgs has Handy ${handy.version}, older than the 0.10.0 whose settings huginn takes over"
  lib.throwIf
  (lib.hasInfix "WEBKIT_DISABLE_DMABUF_RENDERER" (handy.preFixup or ""))
  "packages/handy: nixpkgs' Handy sets WEBKIT_DISABLE_DMABUF_RENDERER again, which overrides Handy's own choice of WebKit renderer; look at its preFixup"
  handy.overrideAttrs
  (prev: {
    # Handy in the theme of the system. The frontend's node_modules
    # (passthru.frontendDeps) is fetched from the same source and is not
    # touched by this.
    postPatch = (prev.postPatch or "") + themePatch;

    passthru = prev.passthru // {
      inherit themeCss overlayCss themePatch;
    };
  })
