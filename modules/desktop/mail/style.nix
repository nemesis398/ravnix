# Thunderbird's look, from the roles of the theme: the text of userChrome.css
# (its windows) and of userContent.css (the pages it draws in a tab, such as
# the settings). A data file of ../mail.nix, which lib/import-dir.nix does not
# import (there is no default.nix here).
#
#   import ./mail/style.nix { inherit lib; inherit (cfg) palette roles; }
#   => { chrome = "..."; content = "..."; }
#
# Thunderbird draws its own widgets and colors them from custom properties
# (chrome/classic/skin/classic/messenger/{colors,layout,variables}.css in its
# omni.ja), so most of the style is those properties with our values. They are
# `!important` because a user sheet has to say so to win over the program's.
# The program picks between a light and a dark value of each color; here both
# are the role, so the sheet knows no flavor: it reads nothing but the palette
# it is given, and any flavor that fills the roles gives a readable window.
{
  lib,
  palette,
  roles,
}:
let
  block =
    selector: values:
    "${selector} {\n"
    + lib.concatStrings (lib.mapAttrsToList (k: v: "  ${k}: ${v} !important;\n") values)
    + "}\n";
  same = value: names: lib.genAttrs names (_: value);

  tokens =
    # Surfaces. Background 0 is the content, 1 and 2 the panes beside it, 3
    # and 4 blocks and controls inside.
    {
      "--layout-background-0" = roles.canvas;
      "--layout-background-1" = roles.dock;
      "--layout-background-2" = roles.dock;
      "--layout-background-3" = roles.wash;
      "--layout-background-4" = roles.selected;
      "--layout-color-0" = roles.text;
      "--layout-color-1" = roles.text;
      "--layout-color-2" = roles.label;
      "--layout-color-3" = roles.secondary;
      "--layout-border-0" = roles.wash;
      "--layout-border-1" = roles.line;
      "--layout-border-2" = roles.line;
      "--color-surface-base" = roles.canvas;
      "--color-surface-raised" = roles.canvas;
      "--color-surface-subtle" = roles.wash;
      "--color-surface-lower" = roles.dock;
      "--color-surface-deep" = roles.selected;
      "--color-surface-border" = roles.wash;
      "--color-surface-border-intense" = roles.line;
      "--color-neutral-200" = roles.wash;
      "--color-text-base" = roles.text;
      "--color-text-base-inverted" = roles.deepest;
      "--color-text-secondary" = roles.label;
      "--color-text-muted" = roles.secondary;
      "--color-text-disabled" = roles.placeholder;
      "--chrome-content-separator-color" = roles.wash;
      "--toolbar-background-color" = roles.dock;
      "--toolbar-text-color" = roles.text;
      "--sidebar-background-color" = roles.dock;
      "--sidebar-text-color" = roles.text;
      "--sidebar-border-color" = roles.wash;
      "--input-background-color" = roles.canvas;
      "--input-text-color" = roles.text;
      "--input-border-color" = roles.line;
      "--search-field-placeholder" = roles.placeholder;
      # The pages in a tab (settings, add-ons).
      "--text-color" = roles.text;
      "--text-color-deemphasized" = roles.secondary;
      "--text-color-disabled" = roles.placeholder;
      "--in-content-page-color" = roles.text;
    }
    # The titlebar strip, focused or not.
    // same roles.dock [
      "--toolbox-background-color"
      "--toolbox-background-color-inactive"
      "--tabs-toolbar-background-color"
      "--spaces-bg-color"
    ]
    // same roles.text [
      "--toolbox-text-color"
      "--toolbox-text-color-inactive"
    ]
    // same "none" [
      "--tabs-toolbar-box-shadow"
      "--spaces-bg-image"
      "--button-primary-shadow"
      "--button-primary-hover-shadow"
      "--button-pressed-shadow"
      "--toolbarbutton-active-boxshadow"
    ]
    # The accent: focus and place, with Crust on it.
    // same roles.accent [
      "--selected-item-color"
      "--color-primary-default"
      "--color-primary-hover"
      "--color-primary-pressed"
      "--color-text-brand"
      "--color-text-highlight"
      "--color-accent-primary"
      "--link-color"
      "--link-color-active"
      "--button-link-text-color"
      "--button-link-active-text-color"
      "--button-primary-hover-background-color"
      "--button-primary-active-background-color"
      "--button-primary-border-color"
      "--accent-button-background-hover"
      "--accent-button-background-active"
      "--accent-button-background-focus"
      "--accent-button-border"
      "--accent-button-border-active"
      "--item-focus-selected-border-color"
      "--new-folder-color"
      "--tree-card-border-focus"
      "--folderpane-unread-new-count-background"
      # Icons: a folder of any kind, and the star of a new message (these two
      # names are the star's fill and line, and the next its line in a table).
      "--folder-color-archive"
      "--folder-color-draft"
      "--folder-color-folder"
      "--folder-color-folder-filter"
      "--folder-color-folder-rss"
      "--folder-color-inbox"
      "--folder-color-newsletter"
      "--folder-color-outbox"
      "--folder-color-rss"
      "--folder-color-sent"
      "--folder-color-spam"
      "--folder-color-template"
      "--folder-color-trash"
      "--color-yellow-30"
      "--color-amber-50"
      "--color-yellow-40"
      # The dot of an unread message.
      "--unread-indicator-fill"
      "--unread-indicator-stroke"
    ]
    // same roles.deepest [
      "--selected-item-text-color"
      "--button-primary-text-color"
      "--primary-button-color"
    ]
    // {
      "--color-primary-soft" = roles.wash;
    }
    # Buttons and hover: a grey wash.
    // same roles.wash [
      "--button-background-color"
      "--toolbar-button-hover-background-color"
      "--toolbarbutton-background-color-hover"
      "--listbox-hover"
      "--tree-view-header-hover-bg"
      "--treeitem-background-hover"
      "--treeitem-background-selected"
      "--list-container-background-hover"
      "--panel-background-color-dimmed"
    ]
    // same roles.selected [
      "--button-hover-background-color"
      "--button-active-background-color"
      "--toolbar-button-active-background-color"
      "--toolbar-button-hover-checked-color"
      "--toolbarbutton-background-color-active"
      "--toolbarbutton-checked-background"
      "--tree-view-header-hover-active-bg"
      "--panel-background-color-dimmed-further"
      "--panel-background-color-dimmed-even-further"
    ]
    // same roles.line [
      "--button-border-color"
      "--toolbar-button-hover-border-color"
      "--toolbar-button-active-border-color"
      "--toolbarbutton-hover-bordercolor"
      "--toolbarbutton-active-bordercolor"
      "--toolbarbutton-header-bordercolor"
    ]
    # Rows: Surface1 where the keyboard is, Surface0 elsewhere.
    // {
      "--listbox-selected-bg" = roles.wash;
      "--listbox-focused-selected-bg" = roles.selected;
      "--listbox-selected-color" = roles.text;
      "--listbox-focused-selected-color" = roles.text;
      "--treeitem-background-active" = roles.selected;
      "--treeitem-text-active" = roles.text;
      "--unread-color" = roles.text;
      "--new-color" = roles.text;
      "--new-subject-color" = roles.text;
      "--tree-card-background" = roles.canvas;
      "--tree-card-border" = roles.wash;
      "--tree-card-border-hover" = roles.line;
      "--tree-card-border-selected" = roles.line;
      "--tree-card-border-selected-unfocused" = roles.line;
      # The number is drawn in the ground's color on a filled badge, and in
      # the badge's color where only a frame is drawn.
      "--folderpane-unread-count-background" = roles.label;
      "--folderpane-unread-count-text" = roles.deepest;
      "--folderpane-total-count-background" = roles.wash;
      "--folderpane-total-count-text" = roles.label;
      "--thread-line-color" = roles.line;
    }
    // same roles.selected [
      "--tree-card-background-current"
      "--tree-card-background-selected"
      "--tree-card-background-selected-current"
      "--list-container-background-selected-focused"
      "--list-container-background-selected-current-focused"
    ]
    // same roles.wash [
      "--tree-card-background-current-unfocused"
      "--tree-card-background-selected-unfocused"
      "--tree-card-background-selected-current-unfocused"
      "--tree-card-background-selected-current-unfocused-hover"
      "--list-container-background-selected"
      "--list-container-background-selected-current"
    ]
    # States, and nothing but states, are warm, green or blue.
    // same palette.red [
      "--color-critical-default"
      "--color-critical-hover"
      "--color-critical-pressed"
      "--color-text-critical"
      "--thread-pane-spam-fill"
      "--thread-pane-spam-stroke"
      "--tree-row-delete-button-color"
      "--spaces-button-badge-bg-color"
    ]
    // same palette.peach [
      "--color-warning-default"
      "--color-warning-hover"
      "--color-warning-pressed"
      "--color-text-warning"
      "--folder-color-warning"
    ]
    // same palette.green [
      "--color-success-default"
      "--color-success-hover"
      "--color-success-pressed"
      "--color-text-success"
    ]
    // same palette.yellow [
      "--thread-pane-flag-fill"
      "--thread-pane-flag-stroke"
    ]
    // same roles.wash [
      "--color-critical-soft"
      "--color-warning-soft"
      "--color-success-soft"
    ]
    // {
      "--spaces-button-badge-text-color" = roles.deepest;
      # Otherwise the strip is faint while the window is not focused.
      "--spaces-button-opacity" = "1";
    };

  # The calendar's views. They mix grays and blues of Thunderbird's own into
  # the surfaces above, so the mixes are replaced: a day that is off lies one
  # step lower, what is selected is a wash, and what is dragged is the accent.
  calendar =
    same roles.dock [
      "--viewCalendarHeaderBackground"
      "--viewMonthDayOffLabelBackground"
      "--viewMonthDayOtherBackground"
      "--viewMonthOtherBackground"
      "--viewMonthWeekLabelBackground"
      "--viewOffTimeBackground"
      "--viewWeekendBackground"
    ]
    // same roles.wash [
      "--viewDayBoxOffSelectedBackground"
      "--viewDayBoxOtherSelectedBackground"
      "--viewDayBoxSelectedBackground"
      "--viewTodayBackground"
      "--viewTodayDayLabelBackground"
      "--viewTodayOffBackground"
      "--viewTodayWeekendBackground"
    ]
    // same roles.accent [
      "--viewDayLabelSelectedBackground"
      "--viewDragboxBackground"
      "--viewDropshadowBackground"
      "--viewHighlightBorderColor"
    ]
    // {
      "--viewHeaderSelectedBackground" = roles.selected;
      "--viewDayLabelSelectedColor" = roles.deepest;
      "--viewDragboxColor" = roles.deepest;
    };

  # The small month, also the one that opens below a date field. It sets its
  # colors on itself, so the root's would not reach it.
  month = {
    "--mmMainBackground" = roles.canvas;
    "--mmMainBorderColor" = roles.wash;
    "--mmMainBorderRadius" = "0";
    "--mmBoxBackground" = roles.wash;
    "--mmBoxItemColor" = roles.line;
    "--mmDayColor" = roles.text;
    "--mmDayOtherColor" = roles.placeholder;
    "--mmDayWeekColor" = roles.secondary;
    "--mmHighlightColor" = roles.deepest;
  }
  // same "transparent" [
    "--mmDayTodayBackground"
    "--mmDayTodayBorderColor"
  ]
  // same roles.selected [
    "--mmDaySelectedBackground"
    "--mmDaySelectedTodayBackground"
  ]
  // same roles.accent [
    "--mmDayBusyColor"
    "--mmDaySelectedBorderColor"
    "--mmDaySelectedColor"
    "--mmDaySelectedTodayBorderColor"
    "--mmDayTodayColor"
    "--mmHighlightBackground"
    "--mmHighlightBorderColor"
  ];

  # The button beside a calendar that is switched off.
  enable = {
    background-color = roles.accent;
    color = roles.deepest;
  };

  # A window of Thunderbird, and each dialog, is a page with this root. So is
  # an icon, which is an SVG and has to keep its own (the `:not(svg)` below).
  ground = {
    background-color = roles.canvas;
    color = roles.text;
  };

  paper = {
    "--color-gray-90" = roles.canvas;
    "--color-text-base-dark" = roles.text;
    "--color-text-highlight-dark" = roles.accent;
  };

  # The strip with the search field, which would take GTK's title bar color.
  strip = {
    background-color = roles.dock;
    color = roles.text;
  };

  # What floats has a frame in the accent.
  floating = {
    "--panel-background-color" = roles.canvas;
    "--panel-text-color" = roles.text;
    "--panel-border-color" = roles.accent;
    "--panel-border-radius" = "0";
    "--panel-shadow" = "none";
  };

  # The bar above a message (blocked pictures, an invitation): a wash, and the
  # icon alone says what kind it is.
  bar = {
    "--message-bar-background-color" = roles.wash;
    "--message-bar-text-color" = roles.text;
    "--icon-color-warning" = palette.peach;
    "--icon-color-critical" = palette.red;
    "--icon-color-success" = palette.green;
  };

  # The row under the pointer in a menu, which GTK would fill with the accent.
  row = {
    background-color = roles.selected;
    color = roles.text;
  };

  # Thunderbird draws a checkbox with round corners that no radius reaches.
  box = {
    appearance = "none";
    background-color = roles.canvas;
    border = "1px solid ${roles.line}";
  };
  boxChecked = {
    background = "${roles.accent} url(\"chrome://global/skin/icons/check.svg\") center / contain no-repeat";
    border-color = roles.accent;
    "-moz-context-properties" = "fill";
    fill = roles.deepest;
  };

  sheet = ''
    ${block ":root:not(svg)" (tokens // calendar // ground)}
    ${block "calendar-minimonth" month}
    ${block "#calendar-list > li > button.calendar-enable-button" enable}
    ${block "#navigation-toolbox" strip}
    ${block ":is(menupopup, panel, panel-list, tooltip):not(.autoscroller)" floating}
    ${block "notification-message" bar}
    ${block ":is(menu, menuitem)[_moz-menuactive]:not([disabled])" row}
    ${block ":is(input[type=\"checkbox\"]:not(.toggle-checkbox), .checkbox-check)" box}
    ${block ":is(input[type=\"checkbox\"]:not(.toggle-checkbox):checked, checkbox[checked] > .checkbox-check)" boxChecked}
    ${block "*:not(input[type=\"radio\"]), ::before, ::after" {
      border-radius = "0";
      box-shadow = "none";
      text-shadow = "none";
    }}
    ${block "::selection" {
      background-color = roles.accent;
      color = roles.deepest;
    }}
  '';
in
{
  chrome = sheet;
  content = ''
    @-moz-document url-prefix("about:"), url-prefix("chrome:") {
    ${sheet}
    }
    /* The paper of a new message, which has a gray of its own when dark. */
    @-moz-document url("about:blank?compose") {
    ${block "body" ground}
    }
    /* A mail that is read, where it sets no color of its own: the values that
       Thunderbird's messageBody.css takes when dark, and nothing else. */
    @-moz-document url-prefix("imap:"), url-prefix("mailbox:") {
    ${block ":root" paper}
    }
  '';
}
