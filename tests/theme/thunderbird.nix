# Thunderbird's style sheets, from the roles (modules/desktop/mail/style.nix).
# Rendered with the Mauve, the Teal and the Sky accent, they hold only palette
# colors and only the accent slots move. The tokens the window is made of are
# checked against the roles one by one, and rendered with the Latte palette the
# same sheet holds only Latte's colors, so nothing in it assumes a dark flavor.
# What it looks like no check can say.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  colors = import ./helpers/colors.nix { inherit pkgs lib; };
  hostModules = import ../flake/helpers/host-modules.nix { inherit lib; };
  host =
    accent:
    inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = hostModules ++ [
        self.nixosModules.desktop
        { ravnix.theme.accent = lib.mkForce accent; }
      ];
    };
  user = (import ../../templates/default/me.nix).ravnix.user.username;
  hm = accent: (host accent).config.home-manager.users.${user};
  mauve = hm "mauve";
  inherit (mauve.ravnix.theme) palette roles;

  sheet = file: c: c.home.file.".thunderbird/ravnix/chrome/${file}.css".text;
  both = c: sheet "userChrome" c + sheet "userContent" c;

  sets =
    name: value: text:
    lib.hasInfix "  ${name}: ${value} !important;\n" text;
  expected = {
    "--layout-background-0" = roles.canvas;
    "--layout-background-1" = roles.dock;
    "--layout-color-1" = roles.text;
    "--color-surface-base" = roles.canvas;
    "--selected-item-color" = roles.accent;
    "--selected-item-text-color" = roles.deepest;
    "--listbox-focused-selected-bg" = roles.selected;
    "--listbox-selected-bg" = roles.wash;
    "--panel-border-color" = roles.accent;
    "--color-text-critical" = palette.red;
    "--color-text-warning" = palette.peach;
    "--color-text-success" = palette.green;
    # No warm hue for an icon, and a warning's bar is a wash.
    "--folder-color-folder" = roles.accent;
    "--color-yellow-30" = roles.accent;
    "--unread-indicator-fill" = roles.accent;
    "--message-bar-background-color" = roles.wash;
    # The calendar, which brings grays and blues of its own.
    "--mmMainBackground" = roles.canvas;
    "--mmDayColor" = roles.text;
    "--mmDayTodayColor" = roles.accent;
    "--viewWeekendBackground" = roles.dock;
    "--viewDragboxBackground" = roles.accent;
    "border-radius" = "0";
    "box-shadow" = "none";
  };

  # The same roles by the same names, filled from the light flavor.
  latte =
    (builtins.fromJSON (builtins.readFile "${inputs.catppuccin.packages.${system}.palette}/palette.json"))
    .latte.colors;
  lightPalette = lib.mapAttrs (_: c: c.hex) latte;
  light = import ../../modules/desktop/mail/style.nix {
    inherit lib;
    palette = lightPalette;
    roles = lib.mapAttrs (
      name: value:
      let
        of = lib.filter (n: palette.${n} == value) (lib.attrNames palette);
      in
      if lib.isString value && of != [ ] then lightPalette.${lib.head of} else value
    ) roles;
  };

  extra =
    lib.concatMap (
      file:
      lib.mapAttrsToList (name: value: "${file}.css does not set ${name} to ${value}") (
        lib.filterAttrs (name: value: !(sets name value (sheet file mauve))) expected
      )
    ) [
      "userChrome"
      "userContent"
    ]
    # A mail is drawn by the same engine as a settings page: the sheet for
    # pages has to name the pages it is for, or it would repaint mails.
    ++ lib.optional (
      !lib.hasPrefix "@-moz-document url-prefix(\"about:\"), url-prefix(\"chrome:\") {" (
        sheet "userContent" mauve
      )
    ) "userContent.css is not limited to Thunderbird's own pages"
    # In a mail it only fills what Thunderbird itself would fill.
    ++ lib.optional (
      !lib.hasInfix (
        "@-moz-document url-prefix(\"imap:\"), url-prefix(\"mailbox:\") {\n:root {\n"
        + "  --color-gray-90: ${roles.canvas} !important;\n"
        + "  --color-text-base-dark: ${roles.text} !important;\n"
        + "  --color-text-highlight-dark: ${roles.accent} !important;\n}\n"
      ) (sheet "userContent" mauve)
    ) "userContent.css does not give a mail the ground of the window"
    ++ map (h: "the light rendering holds ${h}, which is no color of Latte") (
      lib.filter (h: !(lib.elem (lib.toLower h) (lib.attrValues lightPalette))) (
        lib.unique (colors.hexes (light.chrome + light.content))
      )
    );
in
colors.check "theme-thunderbird" {
  inherit palette extra;
  mauve = both mauve;
  teal = both (hm "teal");
  sky = both (hm "sky");
}
