# The Nextcloud calendar in Thunderbird, and the click on Waybar's clock that
# opens it (modules/desktop/mail.nix, modules/desktop/waybar.nix), evaluated
# with the template's me.nix and read from the files home-manager writes.
#
#   - ravnix.calendar becomes one CalDAV calendar of the Thunderbird profile:
#     the address is the CalDAV root with calendars/USER/NAME/ below it (the
#     way Nextcloud lays them out), the login is the user, and no password is
#     written anywhere: Thunderbird asks for it itself, once;
#   - a root with or without its closing slash is the same calendar, and one
#     without a defaultCalendar is Nextcloud's own "personal";
#   - the calendar is the default one for a new event, and its id does not
#     change with the address or the user, so Thunderbird keeps what it stored
#     for it (colors, the cache, the password's entry belongs to the address);
#   - the calendars a profile has already are not touched: the preferences
#     name no other calendar, and nothing is deleted;
#   - a name in shownCalendars is one more calendar of the same account, which
#     Thunderbird may only read, in a color of the palette that is not warm;
#   - no calendar option, no calendar in Thunderbird; no mail account, no
#     Thunderbird and so no calendar there;
#   - a click on the clock runs `thunderbird -calendar`, which a running
#     Thunderbird takes up itself (no second instance), and then brings the
#     window forward; without Thunderbird it is still khal over ssh;
#   - the server has no Thunderbird, and its calendar is vdirsyncer's, as it was.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  me = ../../templates/default/me.nix;
  template = (import me).ravnix;
  user = template.user.username;
  build =
    modules:
    (inputs.nixpkgs.lib.nixosSystem {
      modules = [
        me
        {
          nixpkgs.hostPlatform = system;
          system.stateVersion = "26.05";
        }
      ]
      ++ modules;
    }).config;
  laptop =
    modules:
    build (
      [
        self.nixosModules.laptop
        self.nixosModules.hardware-ideapad-pro-5-16ahp9
      ]
      ++ modules
    );
  server = build [
    self.nixosModules.server
    {
      boot.loader.grub.enable = false;
      fileSystems."/" = {
        device = "none";
        fsType = "tmpfs";
      };
    }
  ];

  # The template's own calendar, the way a private flake sets it, and variants.
  base = template.calendar;
  withCalendar = calendar: { ravnix.calendar = lib.mkForce calendar; };
  withMail = mail: { ravnix.mail = lib.mkForce mail; };

  one = laptop [ ];
  slashless = laptop [
    (withCalendar (
      base
      // {
        caldavUrl = "https://cloud.example.org/remote.php/dav";
        defaultCalendar = null;
      }
    ))
  ];
  renamed = laptop [
    (withCalendar (
      base
      // {
        defaultCalendar = "work";
        user = "bob";
      }
    ))
  ];
  shown = laptop [
    (withCalendar (
      base
      // {
        shownCalendars = [
          "plane-life"
          "birthdays"
        ];
      }
    ))
  ];
  noCalendar = laptop [ (withCalendar null) ];
  noMail = laptop [ (withMail { }) ];

  hm = c: c.home-manager.users.${user};
  failed = c: map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);
  userJs = c: (hm c).home.file.".thunderbird/ravnix/user.js".text or "";
  # user_pref("NAME", VALUE); as NAME -> VALUE.
  prefsOf =
    c:
    let
      read = line: builtins.match ''user_pref\("([^"]+)", (.*)\);'' line;
    in
    lib.listToAttrs (
      map (m: lib.nameValuePair (lib.head m) (builtins.fromJSON (lib.last m))) (
        lib.filter (m: m != null) (map read (lib.splitString "\n" (userJs c)))
      )
    );
  # The calendars the preferences name, by id.
  registry =
    prefs:
    lib.unique (
      lib.concatMap (
        k:
        let
          m = builtins.match "calendar[.]registry[.](calendar_[0-9a-f]+)[.].*" k;
        in
        if m == null then [ ] else m
      ) (lib.attrNames prefs)
    );
  calendarOf =
    c:
    let
      prefs = prefsOf c;
      ids = registry prefs;
      id = lib.head ids;
      get = key: prefs."calendar.registry.${id}.${key}" or null;
    in
    if lib.length ids != 1 then
      { ids = ids; }
    else
      {
        inherit id;
        type = get "type";
        uri = get "uri";
        username = get "username";
        main = get "calendar-main-default";
        readOnly = get "readOnly";
        order = prefs."calendar.list.sortOrder" or null;
      };

  # Every calendar of the preferences, by the name Thunderbird shows.
  byName =
    c:
    let
      prefs = prefsOf c;
    in
    lib.listToAttrs (
      map (
        id:
        let
          get = key: prefs."calendar.registry.${id}.${key}" or null;
        in
        lib.nameValuePair (get "name") {
          uri = get "uri";
          username = get "username";
          main = get "calendar-main-default";
          readOnly = get "readOnly";
          color = get "color";
        }
      ) (registry prefs)
    );

  # The command of the click on the clock, from the line of modules.jsonc.
  click =
    c:
    let
      text = (hm c).xdg.configFile."waybar/modules.jsonc".text;
      clock = lib.last (lib.splitString ''"custom/clock": {'' text);
      line = lib.head (lib.filter (l: lib.hasInfix ''"on-click": '' l) (lib.splitString "\n" clock));
    in
    (builtins.fromJSON "{${lib.removeSuffix "," (lib.trim line)}}").on-click;

  expect =
    what: got: want:
    lib.optional (got != want) "${what} is ${builtins.toJSON got}, want ${builtins.toJSON want}";
  check = cond: msg: lib.optional (!cond) msg;

  root = "https://cloud.example.org/remote.php/dav/";
  cool = with (hm one).ravnix.theme.palette; [
    teal
    sky
    sapphire
    blue
    lavender
    pink
  ];
  want = {
    type = "caldav";
    uri = "${root}calendars/alice/personal/";
    username = "alice";
    main = true;
    readOnly = null;
  };
  thunderbirdClick = "thunderbird -calendar; swaymsg -q '[app_id=\"^thunderbird$\" title=\"Mozilla Thunderbird$\"] focus'";

  failures =
    expect "the laptop's failed assertions" (failed one) [ ]
    ++ expect "the calendar of the profile" (removeAttrs (calendarOf one) [
      "id"
      "order"
    ]) want
    # Thunderbird finds the calendar by this id again after a restart, and
    # the list of the calendars starts with it.
    ++ expect "the order of the calendars" (calendarOf one).order (calendarOf one).id
    ++ check (
      lib.hasPrefix "calendar_" (calendarOf one).id
    ) "the calendar has no id: ${builtins.toJSON (calendarOf one)}"
    # No password, no token and no app password item anywhere in the profile.
    ++ check (
      !lib.hasInfix "password" (lib.toLower (userJs one))
      && !lib.hasInfix (lib.toLower base.passwordItem) (lib.toLower (userJs one))
    ) "the preferences hold a password or the name of its item"
    # The address only from the options: another one gives another calendar.
    ++ expect "the calendar's address without a closing slash and without a default" (calendarOf slashless).uri
      "${root}calendars/alice/personal/"
    ++ expect "the calendar's address for another user and calendar" (calendarOf renamed).uri
      "${root}calendars/bob/work/"
    ++ expect "the calendar's login for another user" (calendarOf renamed).username "bob"
    ++ expect "the id of the calendar, whatever its address" (calendarOf renamed).id (calendarOf one).id
    ++ expect "the calendars with two more shown" (lib.attrNames (byName shown)) [
      "birthdays"
      "nextcloud"
      "plane-life"
    ]
    ++ lib.concatMap (
      name:
      let
        found = (byName shown).${name} or { };
      in
      expect "the shown calendar ${name}" (removeAttrs found [ "color" ]) {
        uri = "${root}calendars/alice/${name}/";
        username = "alice";
        main = null;
        readOnly = true;
      }
      ++ check (lib.elem (found.color or null) cool) "${name} has the color ${
        builtins.toJSON (found.color or null)
      }, which is no cool color of the palette"
    ) [ "plane-life" "birthdays" ]
    ++ check (
      (byName shown).birthdays.color or 1 != (byName shown).plane-life.color or 2
    ) "two shown calendars have one color"
    ++ expect "the first calendar beside two more" (byName shown).nextcloud (byName one).nextcloud
    # Nothing declared, nothing written: the calendars Thunderbird has stay.
    ++ expect "the calendars of a laptop without ravnix.calendar" (registry (prefsOf noCalendar)) [ ]
    ++ check (
      !(prefsOf noCalendar ? "calendar.list.sortOrder")
    ) "the order of the calendars is written without a calendar"
    ++ expect "the calendars of a laptop without a mail account" (registry (prefsOf noMail)) [ ]
    ++ check (
      !(noMail.home-manager.users.${user}.programs.thunderbird.enable)
    ) "Thunderbird is on without a mail account"
    ++ expect "the failed assertions without a calendar" (failed noCalendar) [ ]
    ++ expect "the failed assertions without mail" (failed noMail) [ ]

    # The click.
    ++ expect "the click on the clock" (click one) thunderbirdClick
    ++ expect "the click on the clock without a calendar" (click noCalendar) thunderbirdClick
    ++ expect "the click on the clock without a mail account" (click noMail) (
      "ghostty-float -e ssh -t ${template.server.sshTarget} khal interactive"
    )

    # The server.
    ++ expect "the server's failed assertions" (failed server) [ ]
    ++ expect "the server's Thunderbird" (hm server).programs.thunderbird.enable false
    ++ check (
      lib.hasAttr "main" (hm server).accounts.calendar.accounts
    ) "the server has no calendar of vdirsyncer's";
in
pkgs.runCommand "desktop-mail-calendar" { } (
  if failures == [ ] then
    "touch $out"
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
