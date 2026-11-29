# yazi with square popups. Yazi draws the border of its popups (input, confirm,
# pick, completion, which-key, tasks, help, notifications, spot) with
# ratatui's `BorderType::Rounded`, fixed in the Rust source and not a key of
# theme.toml, which only colors the border. docs/style.md has radius 0
# everywhere, so this patches the type to `Plain` (┌ ─ ┐ │ └ ┘, the single
# light line that docs/style.md names for a TUI) and rebuilds yazi from source,
# so it comes from no binary cache. Yazi's own `ui.Border` default is changed
# as well, for the plugins that draw one; a plugin that asks for `ROUNDED` by
# name still gets it.
#
# `programs.yazi.package` takes this, and home-manager's wrapper (plugins,
# flavors, init.lua) is applied on top through `.override`, as for `pkgs.yazi`.
{ yazi, yazi-unwrapped }:
yazi.override {
  yazi-unwrapped = yazi-unwrapped.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      for f in $(grep -rl 'BorderType::Rounded' yazi-fm/src yazi-plugin/src); do
        sed -i 's/BorderType::Rounded/BorderType::Plain/g' "$f"
      done
      substituteInPlace yazi-binding/src/elements/border.rs \
        --replace-fail \
          'Ok(Self { edge, r#type: ratatui_widgets::borders::BorderType::Rounded, ..Default::default() })' \
          'Ok(Self { edge, r#type: ratatui_widgets::borders::BorderType::Plain, ..Default::default() })'
      # A popup that stayed round would be a silent breach of the style.
      if grep -rn 'BorderType::Rounded' yazi-fm/src yazi-plugin/src; then
        echo "yazi-square: a rounded popup border is left" >&2
        exit 1
      fi
    '';
  });
}
