# The desktop of the laptop shape: where its workspaces live, and the seams
# that ravnix's own modules use to change what a key or a hook does. The
# first is a value a user may set in me.nix; the others are `internal` (they
# are not values to fill in) and are read by modules/desktop. They sit here,
# with the other options, so that me.nix is checked against the options module
# alone and so that home-manager sees them too.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  pci = import ../../lib/pci.nix { inherit lib; };

  # The bus id of the integrated GPU that NixOS's PRIME options hold, if any.
  # This module is also imported by home-manager, which has no `hardware`, so
  # the lookup tolerates its absence.
  primeBusId =
    let
      get = name: lib.attrByPath [ "hardware" "nvidia" "prime" name ] "" config;
    in
    if get "amdgpuBusId" != "" then get "amdgpuBusId" else get "intelBusId";
  ravnix = import ./types.nix { inherit lib; };

  workspace = types.submodule {
    options = {
      number = mkOption {
        type = types.ints.between 1 10;
        example = 2;
        description = "The workspace, 1 to 10: the bar shows exactly these ten.";
      };

      outputs = mkOption {
        # Written into Sway's config in double quotes: no quote, backslash or
        # line break, which would end the quote or the line.
        type = types.nonEmptyListOf (types.strMatching "[^\"\\\n]+");
        example = [
          "Example Corp Monitor 0x00000000"
          "eDP-1"
        ];
        description = ''
          The outputs the workspace prefers, the first connected one wins:
          a connector name (`eDP-1`) or a description as
          `swaymsg -t get_outputs` prints make, model and serial. Prefer the
          description: a connector name can change (the panel is `eDP-1` or
          `eDP-2` depending on which GPU registers first, and a monitor moves
          from HDMI to USB-C), a description does not. Put the built-in panel
          last so that every workspace is still reachable undocked.
        '';
      };
    };
  };
in
{
  options.ravnix.desktop = {
    workspaceOutputs = mkOption {
      type = types.listOf workspace;
      default = [ ];
      description = ''
        Which output each workspace lives on, in Sway's `workspace N output
        ...` form. Empty means Sway decides: a workspace opens on the output
        that has the focus. Docked, you usually want the working workspaces on
        the large monitor and the browser on the panel; undocked, the panel is
        the second name in every list and takes them all.
      '';
    };

    terminal = {
      main = mkOption {
        type = types.nonEmptyStr;
        default = "ghostty";
        internal = true;
        example = "ghostty -e herdr --remote user@host";
        description = ''
          The command of the main terminal key (`$mod+Return`), as Sway's
          `exec` takes it. Until the glue (Task 5.2) sets it, it is a local
          terminal; the glue changes it to open herdr on the server. The
          session layout at login starts the same command on workspace 2.
        '';
      };

      plain = mkOption {
        type = types.nonEmptyStr;
        default = "env NO_MUX=1 ghostty";
        internal = true;
        example = "ghostty";
        description = ''
          The command of the key that opens a plain local shell
          (`$mod+Alt+Return`), whatever the main terminal does. `NO_MUX=1` is
          the escape hatch of the shell's terminal auto-attach.
        '';
      };

      mail = mkOption {
        type = types.nullOr types.nonEmptyStr;
        default = null;
        internal = true;
        example = "ghostty -e ravnix-mail";
        description = ''
          The command of the mail key (`$mod+Shift+e`), as Sway's `exec` takes
          it: a window that runs the mail program, which lives on the server.
          The glue sets it on the laptop. Null binds no key, and the Sway
          config says the letter is free.
        '';
      };
    };

    gpu.primary = mkOption {
      type = types.nullOr (types.strMatching "[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}[.][0-7]");
      default = if primeBusId == "" then null else pci.fromBusId primeBusId;
      defaultText = lib.literalMD ''
        `hardware.nvidia.prime.amdgpuBusId`, or `intelBusId` when there is no
        AMD one, converted from NixOS's decimal `PCI:54:0:0` (or `PCI:54@0:0:0`)
        to `0000:36:00.0`; null when neither is set or the id is not of that form
      '';
      internal = true;
      example = "0000:00:02.0";
      description = ''
        The PCI address of the GPU that Sway renders on and every display
        connector hangs off, as `lspci -D` prints it. A hybrid laptop's
        hardware module already names it, as the integrated GPU's PRIME bus
        id, and this takes it from there, so nothing sets it by hand; null
        on a host with one GPU, where Sway finds it. The desktop module
        warns when PRIME is on and this is still null. It gives that GPU a stable,
        colon-free device path (`/dev/dri/primary-gpu`, a udev rule matching
        the address, so a renumbered cardN cannot break it) and names it in
        `WLR_DRM_DEVICES`. The by-path name cannot be used there: wlroots
        splits the variable at every colon, and a PCI address is full of them.
      '';
    };

    ask = mkOption {
      type = types.nullOr (
        types.submodule {
          options = {
            url = mkOption {
              type = ravnix.url;
              example = "https://chat.example.org";
              description = ''
                The address of your Open WebUI, without a path. The popup talks
                to its API, and its Helium window is named after this host.
              '';
            };

            model = mkOption {
              type = types.strMatching "[A-Za-z0-9._:/-]+";
              example = "quick";
              description = "The id of the model the popup asks, as Open WebUI lists it.";
            };

            rbwItem = mkOption {
              type = types.strMatching "[^\"\\\n]+";
              example = "Open WebUI - API key";
              description = ''
                The Bitwarden item whose password is the API key. The popup
                reads it through rbw when you ask; the key is never written
                down.
              '';
            };
          };
        }
      );
      default = null;
      example = {
        url = "https://chat.example.org";
        model = "quick";
        rbwItem = "Open WebUI - API key";
      };
      description = ''
        The quick AI popup (`sway-ask`, `$mod+Shift+a`), a fuzzel window that
        sends your question to a model of your Open WebUI and shows the answer
        with a prompt for the follow-up. Null leaves it out: no launcher entry,
        and the key stays free. The command `sway-ask` stays, as a stand-in that
        says the popup is not set up and exits 1, so that a sector of your
        radial menu for it does not run a command that is not found.
      '';
    };

    keyring.autoUnlock.enable = mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = ''
        Unlock the login keyring after every login, also after one that
        gives PAM no password, such as a YubiKey tap at the greeter. Helium
        keeps its cookie key ("Chromium Safe Storage") in that keyring, and
        without the unlock it asks for the keyring's password at every
        start. The keyring stays encrypted with its password, but it now
        opens for whoever can log in as you, with a tap as well. The
        password is kept as a systemd credential of your user, encrypted
        for this machine: its TPM2 when it has one, the host key in
        `/var/lib/systemd/`, the machine ID, your UID and your user name.
        Right after the login, before the graphical session and the login
        layout start, the user service `ravnix-keyring-unlock` hands it to
        the gnome-keyring daemon that the login started. It does nothing
        (and says so in one line of the journal) when the credential is not
        there, when the keyring is already unlocked (a password login), or
        when the password is wrong.

        The keyring gets a password of its own, which you keep in your
        password manager: the password of the Bitwarden item that
        `ravnix.desktop.keyring.autoUnlock.rbwItem` names. Every program
        that runs as you can decrypt the credential again
        (`systemd-creds --user decrypt`), as it can read every secret of the
        unlocked keyring. If the keyring's password were your login
        password, which is how PAM creates it, such a program would learn
        your login password, and with it sudo. With a password of its own,
        no login unlocks the keyring but this service, so you never type
        that password again; you need it to redo the setup, and without it
        every item of the keyring is lost.

        Make that item first, with Bitwarden's password generator (in bwm or
        the web vault; Vaultwarden refuses `rbw add`), name it in `rbwItem`,
        and switch. Then run one command once, on the laptop, in a terminal
        of the graphical session, with the vault unlocked (`rbw unlock`):

        ```sh
        ravnix-keyring-unlock setup
        ```

        It reads the new password from the item through rbw, asks once for
        the keyring's current password (your login password, unless you
        gave the keyring another one), masked by `systemd-ask-password`, one
        asterisk per character, changes the keyring's password to the
        item's, stores it as the credential
        `~/.config/credstore.encrypted/ravnix-keyring-login`, and checks that
        the keyring opens with what the credential holds. Nothing is copied
        or pasted, and no password stands on a command line. A wrong current
        password changes nothing, and an item that holds your login password
        is refused (pam_unix's `unix_chkpwd` checks it). If the setup stops halfway, run it again:
        when the keyring has the item's password already, it asks for
        nothing and only stores the credential. `--item NAME` names another
        item.

        Run the setup again whenever the credential no longer decrypts:
        after the TPM was cleared (a firmware update or a firmware reset can
        clear a firmware TPM), after a reinstall, and on a new machine; and
        after the item's password changed, when it asks for the old one.
        Until then a tap leaves the keyring locked. After a change of the
        keyring's password the service warns that the stored one does not
        unlock the keyring; when the credential no longer decrypts, the
        service fails with systemd's decryption error, and
        `systemctl --user --failed` lists it. Read what it did with
        `journalctl --user -t ravnix-keyring-unlock`.

        The manual way, without the setup command: change the keyring's
        password to one of its own yourself, then store it with these lines.
        `systemd-ask-password` shows the input masked (press Tab first to
        show nothing at all), and the password never stands on a command
        line:

        ```sh
        mkdir -p -m 0700 ~/.config/credstore.encrypted
        systemd-ask-password -n 'Login keyring password:' |
          systemd-creds --user encrypt --name=ravnix-keyring-login - \
            ~/.config/credstore.encrypted/ravnix-keyring-login
        ```

        Deleting the file turns the unlock off without a rebuild.
      '';
    };

    keyring.autoUnlock.rbwItem = mkOption {
      type = types.nullOr (types.strMatching "[^\n]+");
      default = null;
      example = "GNOME Keyring - login (huginn)";
      description = ''
        The name or id of the Bitwarden item whose password the login keyring
        gets, which `ravnix-keyring-unlock setup` reads through rbw (see
        `ravnix.desktop.keyring.autoUnlock.enable`). Make it with Bitwarden's
        password generator before the setup. null names none; then the setup
        needs `--item NAME`.
      '';
    };

    sessionLayout.after = mkOption {
      type = types.listOf (types.strMatching "[A-Za-z0-9:_.@-]+[.](service|target)");
      default = [ ];
      internal = true;
      example = [ "ravnix-keyring.target" ];
      description = ''
        User units that the login layout (`sway-session-layout`, which
        starts Helium, the terminal, Obsidian and the music player) waits
        for: the user target `ravnix-session-layout-after.target` wants
        them and comes after them (and after `graphical-session.target`,
        which it is part of, so it also waits for a pending start of the
        session), Sway's config starts it with
        `systemctl --user start` and runs the layout once that has
        returned, whether they started or failed. Empty runs the layout at
        once, without the target.
      '';
    };

    kanshi.exec = mkOption {
      type = types.listOf types.nonEmptyStr;
      default = [
        "panel-crtc --fix"
        "energy refresh"
        "backdrop wallpaper"
      ];
      internal = true;
      description = ''
        What every kanshi profile runs once its outputs are set, in order,
        each as `command arguments`. A command that is not installed is
        skipped, so a module that provides one does not have to be there for
        the profile to apply. The defaults are the three that settle a layout:
        the panel back on the CRTC the console uses, the refresh rate of the
        power profile, and the wallpaper redrawn at the new size.
      '';
    };
  };
}
