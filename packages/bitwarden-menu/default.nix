# bitwarden-menu (`bwm`, nixpkgs has it) with what it needs on its PATH, and
# its launcher. `modules/desktop/bitwarden-menu.nix` installs it.
#
# nixpkgs' package has no `bw` in its closure, though bwm runs the official CLI
# for everything it does; installed alone it fails at the first step. The
# wrapper puts these in front of the caller's PATH:
#
#   bw          bitwarden-cli, which sends `encryptedFor` (rbw's add and edit get
#               HTTP 422 from Vaultwarden 1.37.4 and later)
#   wtype       the type library of config.ini
#   fuzzel      the menu of config.ini
#   wl-copy     a stand-in for wl-clipboard's (below)
#
# bwm itself is patched to know fuzzel (see `patched` below).
#
# The clipboard. bwm copies a password by running a plain `wl-copy`, and clears
# the clipboard 30 seconds later by running it again with empty input (read
# from its source: `bwm/__init__.py`, `bwm/bwtype.py` in 0.6.0; its README says
# "after 1 paste on Wayland", the code does not use --paste-once). A history
# watcher (`wl-paste --watch cliphist store`, as the Sway session starts it)
# would record every password. wl-clipboard 2.3 has `wl-copy --sensitive`,
# which sets x-kde-passwordManagerHint=secret and makes `wl-paste --watch` run
# its command with CLIPBOARD_STATE=sensitive, which cliphist 0.7.0 honours (it
# stores nothing). bwm has no option for flags, so the stand-in adds it.
# --paste-once would be wrong: the watcher is a paste, and would use it up.
#
# The clear after 30 seconds is `wl-copy` with empty input, so the stand-in marks
# it sensitive too. With wl-clipboard 2.3 and cliphist 0.7.0 that changes
# nothing measurable (measured: a plain clear leaves the history as it is,
# because wl-paste reports an empty clipboard as CLIPBOARD_STATE=nil and
# cliphist 0.7.0 acts only on "clear"); it keeps a later cliphist that deletes
# the last entry on a clear from deleting an unrelated one. The check
# tests/desktop/bitwarden-menu-wrapper.nix requires the history to be the same
# before and after the clear.
{
  lib,
  symlinkJoin,
  makeWrapper,
  makeDesktopItem,
  writeShellApplication,
  bitwarden-menu,
  bitwarden-cli,
  wl-clipboard,
  wtype,
  fuzzel,
}:
let
  # bwm gives a question and hides typed input only for the menus it knows by
  # name (bwm/menu.py, dmenu_cmd: dmenu, rofi, bemenu and wofi). With
  # `fuzzel --dmenu` every question was fuzzel's bare "> ", and the `Password`
  # and `Verify password` prompts of an item whose password is typed by hand
  # showed what was typed. fuzzel 1.15 takes `--prompt=TEXT`, `--lines=N` and
  # `--password` (read from `fuzzel --help`; `--password` has an optional
  # argument, so it stands alone). The `=` form keeps a question that starts
  # with a dash from being read as a flag. The two replacements fail the build
  # when upstream changes the lines they match, so a newer bwm is looked at
  # and not silently left unpatched (tests/desktop/bitwarden-menu-prompts.nix).
  #
  # `hide_folders` in config.ini crashed the menu. bwm 0.6.0 hides an item
  # when `i["folder"]` names a hidden folder (bwm/bwm.py, dmenu_run), but an
  # item from `bw list items` has no `folder`, only `folderId`, and the folders
  # are a dict by id whose values have the `name` (bwcli.get_folders; "No
  # Folder" is the id null). Any `hide_folders`, even one that names no folder,
  # raised KeyError in the child process that runs the menu, right after the
  # unlock, and bwm sends that child's stderr to /dev/null: the login was the
  # last thing to show. The replacement looks the name up by `folderId`, as
  # bwm's own obj_name does everywhere else; an item whose folder is gone is
  # shown. It fails the build when upstream changes the line, so a fixed bwm
  # is noticed (tests/desktop/bitwarden-menu-hide-folders.nix).
  #
  # The pick of the main menu was read from the other list. `view_all_entries`
  # prints the index of each item in the list it is given, here `entries_hid`,
  # but `dmenu_run` looked the number up in `vault.entries` (bwm 0.6.0): with a
  # hidden folder that held items, a number named another item, and bwm typed
  # or copied that one. The pick now reads `entries_hid`. The other menus that
  # number a list read the same list they numbered: `dmenu_view` gets
  # `entries_hid` and indexes it, `dmenu_edit` gets `vault.entries` and
  # indexes it (it lists the hidden folders too, as bwm intends); bwm 0.6.0 has
  # no search menu of its own, the filter is the launcher's. The check picks
  # each visible item from the main menu and the view menu.
  patched = bitwarden-menu.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace bwm/menu.py \
        --replace-fail \
          '"dmenu": ["-p", str(prompt), "-l", str(num_lines)],' \
          '"dmenu": ["-p", str(prompt), "-l", str(num_lines)],
              "fuzzel": [f"--prompt={prompt} ", f"--lines={num_lines}"],' \
        --replace-fail \
          '"wofi": ["-P"],' \
          '"wofi": ["-P"],
              "fuzzel": ["--password"],'
      substituteInPlace bwm/bwm.py \
        --replace-fail \
          'entries_hid = [i for i in vault.entries if i["folder"] not in hid_fold]' \
          'entries_hid = [i for i in vault.entries if vault.folders.get(i.get("folderId"), {}).get("name") not in hid_fold]' \
        --replace-fail \
          'entry = vault.entries[int(sel.split("(", 1)[0])]' \
          'entry = entries_hid[int(sel.split("(", 1)[0])]'
      # `bwm -C` (copy, not type) is meant for one invocation, but the daemon
      # keeps it (`CLIPBOARD = dargs.get("clipboard") or CLIPBOARD`) and a
      # plain `bwm` sends it nothing: after one copy every menu copied. The
      # mode now ends with the run of the menu it was asked for; a daemon's
      # first run still takes it from the start, and a menu that goes on
      # (Run.CONTINUE, a vault switch) keeps it. It fails the build when the
      # line moves (tests/desktop/bitwarden-menu-clipboard-mode.nix). The
      # patterns are $'...' on one line: an indented Nix string would strip
      # their leading spaces.
      substituteInPlace bwm/bwm.py \
        --replace-fail \
          $'            self.server.start_flag.clear()\n\n    def cache_time(self):' \
          $'            bwm.CLIPBOARD = False\n            self.server.start_flag.clear()\n\n    def cache_time(self):'

      # The copy menu's two keys (`bwm -C`): Enter copies an item's user name,
      # Shift+Enter its password. bwm 0.6.0 copies `login.password` for any
      # pick (`type_entry`, bwtype.py) and `dmenu_select` drops the exit code
      # of the menu, so the pick could not tell the keys apart. fuzzel's
      # `custom-N` key prints the selection and exits with 9+N (fuzzel.ini(5):
      # custom-1 is 10). Now `dmenu_select` keeps the code in `bwm.MENU_RC`,
      # and the entry pick in `dmenu_run`, in copy mode only, copies the user
      # name of a login unless the code is 10; then `type_entry` copies the
      # password as before. Typing mode, cards and the daemon's mode reset are
      # as they were. The key itself is bound on the menu's command line
      # (modules/desktop/bitwarden-menu.nix), for bwm's fuzzel calls only.
      # Each replacement fails the build when its line moves
      # (tests/desktop/bitwarden-menu-clipboard-mode.nix).
      substituteInPlace bwm/menu.py \
        --replace-fail \
          $'    if res.returncode != 0 and res.stderr:' \
          $'    bwm.MENU_RC = res.returncode\n    if res.returncode != 0 and res.stderr:'
      substituteInPlace bwm/bwm.py \
        --replace-fail \
          'from bwm.bwtype import type_text, type_entry' \
          'from bwm.bwtype import type_text, type_entry, type_clipboard' \
        --replace-fail \
          $'        type_entry(entry, vault.autotype)\n        return Run.STOP\n    return options[sel]()' \
          $'        if (\n            bwm.CLIPBOARD is True\n            and entry["type"] == 1\n            and getattr(bwm, "MENU_RC", 0) != 10\n        ):\n            user = (entry.get("login") or {}).get("username")\n            if not user:\n                dmenu_err("This entry has no user name")\n            elif not type_clipboard(user):\n                dmenu_err(bwm.clipboard_missing_msg())\n            return Run.STOP\n        type_entry(entry, vault.autotype)\n        return Run.STOP\n    return options[sel]()'
    '';
  });

  copy = writeShellApplication {
    name = "wl-copy";
    # No runtimeInputs: the real one is called by its store path, and the
    # caller's PATH must stay what it was.
    text = ''
      exec ${wl-clipboard}/bin/wl-copy --sensitive "$@"
    '';
  };

  menu = makeDesktopItem {
    name = "bitwarden-menu";
    desktopName = "Bitwarden Menu";
    genericName = "Password Menu";
    comment = "Your vault in a keyboard menu (bwm)";
    exec = "bwm";
    tryExec = "bwm";
    icon = "dialog-password";
    terminal = false;
    categories = [
      "Utility"
      "Security"
    ];
    keywords = [
      "bitwarden"
      "bwm"
      "vault"
      "password"
      "passwort"
      "login"
    ];
  };
in
symlinkJoin {
  name = "bitwarden-menu-${patched.version}";
  paths = [
    patched
    menu
  ];
  nativeBuildInputs = [ makeWrapper ];
  postBuild = ''
    rm $out/bin/bwm
    makeWrapper ${lib.getExe patched} $out/bin/bwm \
      --prefix PATH : ${
        lib.makeBinPath [
          copy
          bitwarden-cli
          wtype
          fuzzel
        ]
      }
  '';
  meta = {
    inherit (bitwarden-menu.meta) description license;
    mainProgram = "bwm";
    platforms = lib.platforms.linux;
  };
}
