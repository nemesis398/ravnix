# Your personal values, the only place ravnix reads them from. Every option
# ravnix has is listed here with what it is for; replace each example value
# with yours. The examples use addresses and names reserved for
# documentation (RFC 5737, RFC 2606), so nothing here reaches a real machine.
{
  ravnix = {
    # Who you are, as git commits, your account and the forges see you.
    user = {
      # Your full name.
      name = "Alice Example";
      # Your mail address, as your commits show it.
      email = "alice@example.org";
      # Your login name, the same on both hosts.
      username = "alice";
      # Your GitHub account name.
      githubUser = "alice-example";
      # The SSH public key your commits are signed with: one line of its
      # .pub file, without git's `key::` prefix. Not a real key.
      signingKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyNotARealKeyExampleOnlyNotARealKey alice@example.org";
    };

    # Your checkout of ravnix, if you work on ravnix itself: its git hooks
    # are turned on there and read your deny list. Absolute paths in
    # strings. Leave both null if you only use ravnix.
    dev = {
      # For example "/home/alice/src/ravnix".
      checkout = null;
      # For example "/home/alice/src/ravnix-private/deny-list.txt".
      denyList = null;
    };

    # The machines your hosts and services run on, by a name you choose.
    # address: where the host is reached (an IP address or a DNS name).
    # runtime: "nixos", "docker", "proxmox-ct" or "external".
    # sshTarget: how ssh reaches it (user@host or an ssh alias), or null.
    hosts = {
      # The laptop. Its address in your NetBird network, since it roams.
      huginn = {
        address = "198.51.100.10";
        runtime = "nixos";
        sshTarget = "alice@198.51.100.10";
      };
      # The server, a VM or a container that keeps your sessions running.
      muninn = {
        address = "192.0.2.20";
        runtime = "nixos";
        sshTarget = "alice@192.0.2.20";
      };
      # A NAS that runs containers: services go there as compose files.
      nas = {
        address = "192.0.2.30";
        runtime = "docker";
        sshTarget = "admin@nas.example.org";
      };
    };

    # Where each service runs, by the name its ravnix module reads: `host`
    # names an entry of `hosts`, and clients read the derived, read-only
    # `url`, so moving a service is a change of one line. For example:
    #   paperless = { enable = true; host = "nas"; port = 8000; };
    # The Nix binary cache and builder (deploy/compose/nix-builder) are the
    # services nix-cache and nix-builder:
    #   nix-cache = { enable = true; host = "nas"; port = 8501; };
    #   nix-builder = { enable = true; host = "nas"; port = 2224; };
    # The restic REST server the hosts back up to (deploy/compose/restic,
    # ravnix.backup.nas below) is the service restic-server, on its
    # RESTIC_PORT:
    #   restic-server = { enable = true; host = "nas"; port = 8000; };
    services = { };

    # What a host needs to use that cache and builder besides their place.
    # The container prints both keys at its first start. Without the two
    # services above, these values are not read.
    nixCache = {
      # The cache's public key, name:base64. Not a real key.
      publicKey = "cache.example.org-1:rL9Ff7wZpxDq4Wv3mN2hK5sT8yU1oE6aG0jC3bV7nXA=";
    };
    nixBuilder = {
      # The builder's SSH host key, the whole .pub line in base64, as the
      # container prints it. Not a real key.
      hostKey = "c3NoLWVkMjU1MTkgQUFBQUMzTnphQzFsWkRJMU5URTVBQUFBSUV4YW1wbGVPbmx5Tm90QVJlYWxLZXlFeGFtcGxlT25seU5vdEFSZWFsS2V5IG5peC1idWlsZGVyCg==";
      # The user the hosts log in as, and the private key root logs in with:
      # a root-only file on each host that you write by hand from your
      # password manager (`sudo install -m 600 /dev/stdin <path>`). It is a
      # file and not fetched at runtime, because the Nix daemon builds
      # unattended; the option's description says more.
      sshUser = "nix-builder";
      sshKey = "/etc/nix/nix-builder_ed25519";
      # Whether the builder can run nixosTests: its start log says whether
      # its build users can open /dev/kvm.
      kvm = false;
      # Builds a host runs there at once, and how Nix ranks the builder.
      maxJobs = 4;
      speedFactor = 1;
      systems = [ "x86_64-linux" ];
    };

    # The server.
    server = {
      # user@host or an ssh alias: the calendar that a click on Waybar's
      # clock opens on the server (khal over ssh) when there is no mail
      # account (with one, the click opens Thunderbird's calendar), and an ssh
      # of your own.
      sshTarget = "alice@192.0.2.20";
      # The server's address in your NetBird network. The main terminal key
      # opens herdr there, and the main connection goes there.
      netbirdAddress = "198.51.100.20";
      # The git repositories Claude Code's Remote Control works from on the
      # server, one unit each: every session you start from the phone gets a
      # worktree of its folder (worktree = false works in the folder itself,
      # which the vault, link.vault, must have). Absolute paths in strings;
      # an empty list leaves Remote Control off.
      remoteControlFolders = [ { path = "/home/alice/src/project"; } ];
      # The public keys that may deploy to the server as root, one line of
      # a .pub file each. Root's own, never one the account or an agent on
      # the server holds: a security key's, made with its PIN (ssh-keygen
      # -t ed25519-sk -O verify-required; without the flag the server
      # refuses it), or one that stays on the laptop. Empty, root takes no
      # key at all.
      deployKeys = [ ];
      # The addresses a deploy may come from, as the server sees them: the
      # laptop's in your NetBird network. Bare addresses, no names.
      deployFrom = [ "198.51.100.10" ];
      # The way the server's tools are meant to reach a Proxmox node: a
      # dedicated key, an SSH key item of your vault, which the server
      # offers to that node alone; the node runs one command for it
      # (command="...",restrict in its authorized_keys, which you set up
      # there). Not the only way: the server's agent serves every SSH key of
      # the vault, a node's root key too, so an agent there can log in to a
      # node as root while the vault is unlocked, wherever the network lets
      # it (an accepted gap; see the workbench README). For example:
      #   proxmoxUpdate = {
      #     alias = "proxmox-update";   # ssh proxmox-update
      #     hostName = "192.0.2.40";
      #     user = "root";
      #     publicKey = "ssh-ed25519 AAAA... update@server";
      #   };
      proxmoxUpdate = null;
    };

    # How the server reaches the laptop over NetBird to ask it a few
    # read-only calls (`ravnix-laptop ping`, `facts`, `battery`,
    # `charge-mode`, `power`; the laptop's gate refuses everything else),
    # with a key of its own. Make it on the
    # server with `ssh-keygen -t ed25519 -N "" -f <identityFile>`; neither
    # the YubiKey nor rbw's agent, which serves the vault's SSH keys, is
    # used. Each value can be null, which leaves that part out.
    laptopAccess = {
      # The private key, a file on the server only you can read. An absolute
      # path in a string.
      identityFile = "/home/alice/.ssh/ravnix-laptop";
      # Its public half, the line of the .pub file. The laptop accepts it
      # only from the server's NetBird address. Not a real key.
      publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyNotARealKeyExampleOnlyNotARealKey ravnix-laptop@example.org";
      # The laptop's host key (/etc/ssh/ssh_host_ed25519_key.pub on the
      # laptop). Null trusts the first key the laptop shows and remembers it.
      hostKey = null;
    };

    # How the laptop reaches the server over NetBird, for the main terminal
    # and the main connection, with a key of its own. Make it on the laptop
    # with `ssh-keygen -t ed25519 -N "" -f <identityFile>`; neither the
    # YubiKey nor rbw's agent, which serves the vault's SSH keys, is used.
    # Each value can be null, which leaves that part out. The laptop's
    # ~/.ssh/config is then home-manager's: move the host blocks of an
    # existing one, the git hosts' above all, into programs.ssh.matchBlocks
    # of your laptop's home-manager configuration before the first switch
    # (docs/install-from-another-distro.md in ravnix says how).
    serverAccess = {
      # The private key, a file on the laptop only you can read. An absolute
      # path in a string.
      identityFile = "/home/alice/.ssh/ravnix-server";
      # Its public half, the line of the .pub file, which the server accepts
      # for your account. Not a real key.
      publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyNotARealKeyExampleOnlyNotARealKey ravnix-server@example.org";
      # The server's host key (/etc/ssh/ssh_host_ed25519_key.pub on the
      # server). Null: the laptop never takes the first key the server
      # shows, since the main connection hands it your security key's agent.
      # It connects only once ~/.ssh/known_hosts has the key under the name
      # ravnix-server, which you add once by hand after comparing the
      # fingerprint (the option's description has the commands), and it
      # warns at every build until you copy the key in here.
      hostKey = null;
    };

    # The link between the hosts: the Obsidian vault, an absolute path in a
    # string, the same on both hosts when the file sync puts it in the same
    # place. On the server it is the git repository, where `vault-commit`
    # commits through the link's queue, once the Obsidian operations before
    # it have run on the laptop; on the laptop it is the copy without .git,
    # whose files a commit asked for there names, so the server waits until
    # the sync brings them.
    # null refuses vault-commit.
    link.vault = "/home/alice/notes";

    # The generated parts of that vault: at these times a timer on the server
    # writes Index.md, a block in each hub note, Topics/ and a line in the
    # night's log note (Log/), and commits them. It writes nothing else into
    # the vault. Off until you want it; the laptop ignores it.
    wiki = {
      enable = false;
      times = [ "03:30" ];

      # One more step at the end of the night's run: it commits the notes,
      # canvases, bases, pictures and PDFs that nobody committed and nobody
      # touched for that many hours, and lists in the night's log note which
      # notes changed without a line in the log. unlisted names folders whose
      # notes a program writes, which are never listed.
      leftovers = {
        enable = false;
        hours = 6;
        unlisted = [ ];
      };

      # One message a day to the room of a topic of matrix.rooms: a short
      # text by a language model about what the log notes say was done. The
      # lines of the log go to the model's server, Anthropic's unless
      # digest.model.url says otherwise, and its key is the Bitwarden item
      # digest.model.keyItem. It needs the room's id and wiki.enable.
      digest = {
        enable = false;
        time = "21:00";
        topic = "services";
        # A program that takes the message instead of the room, for a digest
        # that goes into a file or another chat, such as
        # pkgs.writeShellScript "keep-digest" "cat >~/digest.md".
        poster = null;
        # The server that writes the text. One of your own that answers the
        # same requests works too; null leaves a part of the request out. An
        # http address needs keyItem = null, so that no key goes out in clear.
        model = {
          url = "https://api.anthropic.com/v1/messages";
          name = "claude-sonnet-5-5";
          keyItem = "Anthropic - API key (ravnix-wiki)"; # a Bitwarden item, never the key
          thinking = "between_tools"; # no thinking first; other models refuse it
          effort = "low";
        };
      };

      # A search of the vault by meaning and by keywords, with qmd on the
      # server: `ravnix-wiki search QUESTION`. Every minute the notes that
      # changed go to the embedding server, which you run yourself; embed is
      # its address, a "#" and the model's name there. also names folders at
      # the vault's root to search beside the areas, records those that only
      # `-c records` finds. model is a chat model behind a llama.cpp router of
      # yours that guesses at the note first; it takes the card from no other
      # model. The last two models are files for qmd by hand.
      search = {
        enable = false;
        embed = null; # "http://llm.example.org:8081/v1#qwen3-embedding-0.6b"
        also = [ ];
        records = [ ];
        model = {
          url = null; # "http://llm.example.org:8082"
          name = null; # "granite-4.1-8b"
        };
        rerankModel = null;
        expansionModel = null;
      };
    };

    # The conversations with Claude Code and agy on both hosts, kept on the
    # server as Markdown with secrets masked. dir is an absolute path there,
    # in no synced folder, since a mask can miss one. wiki.search finds them.
    raw = {
      enable = false;
      dir = null; # "/home/alice/raw"
      time = "03:00";
    };

    # The security key for git. The laptop runs an agent of its own that
    # holds the key handles below and nothing else, and the main connection
    # forwards it to the server, so that git there signs in with a touch on
    # the key at the laptop, and never with rbw's agent, which serves the
    # vault's SSH keys, for the hosts below. Empty lists leave both hosts as
    # they are.
    skAgent = {
      # Each handle, the file `ssh-keygen -t ed25519-sk` wrote (the one
      # without .pub, made without a passphrase), as an absolute path on the
      # laptop in a string, and the line of its .pub file. Not a real key.
      # `label` is what the laptop's popup names before each signature;
      # `use = "sudo"` makes a key the server's sudo key instead of a git key
      # (it needs users.users.<name>.uid set on the server). One plain key
      # (ssh-keygen -t ed25519) may have `use = "sudo-password"`: the fallback
      # without the security key, signed after the laptop's password.
      keys = [
        {
          handle = "/home/alice/.ssh/keys/github-sk";
          publicKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tExampleOnlyNotARealKey alice@example.org";
          label = "git: GitHub";
        }
      ];
      # The git hosts that ssh on the server reaches with them, as your git
      # remotes name them.
      hosts = [
        "github.com"
        "git.example.org"
      ];
    };

    # A tap on your security key (a YubiKey) instead of the password on the
    # laptop: at the login screen, the lock screen, sudo (after Allow in a
    # popup that names the command), su and polkit. The password keeps
    # working. The key needs a mapping, made once as yourself on any machine
    # with this origin, or copied from one (until then the password is asked
    # for as before):
    #   mkdir -p ~/.config/Yubico
    #   pamu2fcfg -o pam://ravnix -i pam://ravnix > ~/.config/Yubico/u2f_keys
    #   chmod 600 ~/.config/Yubico/u2f_keys
    security.u2f = {
      enable = false;
      # What the key's credential is bound to, the -o and -i above. The
      # same value on every machine keeps one enrollment working on all.
      origin = "pam://ravnix";
    };

    # The laptop.
    laptop = {
      # The git hosts and, for each, the security key's handle files
      # (ssh-keygen -t ed25519-sk) that log in there. ssh on the laptop uses
      # them alone for these hosts, through the laptop's own agent
      # (sk-agent-local), never the vault's: a push over ssh shows the Allow
      # popup, then takes a touch, which then holds for ten minutes. While
      # that agent is down or does not hold the handle, ssh reads the files
      # and asks for the touch alone. With no screen for the window (a tty,
      # ssh into the laptop) the agent refuses: stop it with `systemctl
      # --user stop sk-agent-local`. A handle made with -O verify-required
      # does not work through the agent. The vault's agent keeps every other host. An HTTPS remote of
      # GitHub takes gh's token instead and no key. Host names in lowercase.
      gitKeys = {
        "github.com" = [ "/home/alice/.ssh/keys/github-sk" ];
        # GitHub's ssh on port 443, the same service under another name.
        "ssh.github.com" = [ "/home/alice/.ssh/keys/github-sk" ];
        "git.example.org" = [ "/home/alice/.ssh/keys/forge-sk" ];
      };
      # The one disk the installer may write, by model and serial as
      # `lsblk -o NAME,MODEL,SERIAL` prints them. Never by device name: an
      # nvme0n1 can be another disk after the next boot. huginn hides every
      # other internal disk from udisks by the serial.
      diskModel = "Example SSD 1TB";
      diskSerial = "EXAMPLE0SERIAL";
      # A second internal NVMe disk for the rescue system and the local
      # backup, named the same way, or null without one:
      #   secondDisk = { model = "Example SSD 2TB"; serial = "EXAMPLE1SERIAL"; };
      # It gives the laptop ravnix-second-disk, which erases that disk after
      # asking (format) and installs the rescue system on it
      # (install-rescue, tools/ravnix-rescue/README.md), and changes nothing
      # else.
      secondDisk = null;
      # The built-in keyboard's layout: "german", as printed, or
      # "colemak-dh", a Dygma Defy's layout with the symbols under the
      # Copilot key, on the IdeaPad Pro 5 16AHP9. The login screen gets it
      # too. Left Ctrl, Space and Esc together give the German keys back.
      keyboardLayout = "german";
      # Your monitor layouts, in order; kanshi applies the first whose
      # outputs are exactly the connected ones. criteria is a connector
      # name, a description as `swaymsg -t get_outputs` prints it, or "*".
      # status ("enable" or "disable"), mode, position and scale are
      # optional.
      kanshiProfiles = [
        {
          name = "laptop";
          outputs = [
            {
              criteria = "eDP-1";
              mode = "1920x1200@60Hz";
              position = "0,0";
              scale = 1.0;
            }
          ];
        }
        {
          name = "docked";
          outputs = [
            {
              criteria = "eDP-1";
              position = "2560,0";
              scale = 1.0;
            }
            {
              criteria = "Example Corp Monitor 0x00000000";
              mode = "2560x1440@60Hz";
              position = "0,0";
              scale = 1.0;
            }
          ];
        }
      ];
    };

    # Printing. Each printer is a CUPS queue that is created once the
    # printer can be reached: when a network comes up with it on, so a laptop
    # away from home neither fails nor retries. Name the queue as you like
    # (letters, digits, `.`, `_` and `-`); `uri` is what `lpinfo -v` shows for
    # the printer on your network, and `model` defaults to "everywhere", the
    # driverless protocol every recent printer answers.
    printing = {
      printers.office = {
        uri = "ipp://printer.example.org/ipp/print";
      };
      # One of the names above, or null for CUPS's own choice.
      defaultPrinter = "office";
      # skrá, the web interface for CUPS at http://127.0.0.1:7631/, with a
      # launcher. On by default; false leaves `lpadmin` and nothing else.
      skra.enable = true;
      # Your Paperless-ngx, for sending a scan there from skrá's Scan tab: its
      # address, and the file with your API token, which you make yourself
      # with mode 0600 before the first rebuild (the option's description has
      # the command). null leaves it out.
      skra.paperless = null;
      # The folders a scan can be saved to, each as { name = …; path = …; };
      # empty for skrá's default, ~/Nextcloud/Documents/Scans.
      skra.scanFolders = [ ];
      # Where the Scan tab's "another folder …" may go, each as
      # { name = …; path = …; }. null for skrá's default, your home folder;
      # [ ] turns the picker off.
      skra.folderRoots = null;
      # The archive serial numbers this machine prints labels for, as
      # { from = 1; to = 9999; printed = 189; }, where printed, which may be
      # left out, is the last number printed before skrá kept count. null has
      # no label section.
      skra.asnRange = null;
      # true when another skrá prints the labels for your Paperless.
      skra.asnElsewhere = false;
      # A language model that suggests titles, as { url = …; model = …; },
      # with tokenFile = … when it asks for a token: a file you make yourself
      # with mode 0600. The url is https, or http to this machine, and the
      # text of the page is sent there. null leaves it out.
      skra.titleAi = null;
    };

    # The VPNs. Secrets stay in Bitwarden: only item names or ids go here,
    # and rbw reads the value at the moment a command needs it.
    vpn = {
      # The NetBird management server your client enrolls with. For NetBird's
      # cloud that is "https://api.netbird.io:443".
      netbird.managementUrl = "https://netbird.example.org";
      # Your NordVPN account, for the `nord` command; null leaves it out.
      nord = {
        # Nord's id for the country the servers come from; 81 is Germany.
        countryId = 81;
        # The item with the access token `nord setup` uses once, and the name
        # of the item that gets a copy of the WireGuard key.
        tokenItem = "NordVPN - access token";
        keyItem = "NordVPN - NordLynx private key";
      };
      # The VPN gateway at home, for the `vpn-home` command; null leaves it out.
      home = {
        apiUrl = "http://gateway.example.org:8080";
        tokenItem = "VPN gateway - switch token";
      };
    };

    # Your NAS's SMB shares on the laptop, mounted when a program first opens
    # one and unmounted after 10 idle minutes; null mounts none. Each account
    # names the Bitwarden item with its password: the mount reads it from your
    # vault, so the first one after a boot needs ai-unlock, and later ones
    # work while the vault is locked too (modules/desktop/nas.nix). The
    # server is the address the NAS serves SMB on, which may not be the one
    # in `hosts`. For example:
    #   nas = {
    #     server = "nas.example.org";
    #     accounts = {
    #       # itemUser, rbw's user of the item, is the username unless you
    #       # say otherwise; null asks by the item's name alone.
    #       alice = { username = "alice"; item = "NAS - alice"; };
    #     };
    #     shares = [
    #       { share = "media"; account = "alice"; mountPoint = "/mnt/nas/media"; }
    #       # Mounted read-only, whatever the account may do on the NAS.
    #       { share = "backups"; account = "alice"; mountPoint = "/mnt/nas/backups"; readOnly = true; }
    #     ];
    #     # Links in your home, by their path below it, to folders of the mounts.
    #     links.NAS = "/mnt/nas";
    #   };
    nas = null;

    # The graphical applications of the laptop.
    apps = {
      # Cisco Packet Tracer. Its download needs a Networking Academy login, so
      # a host that asks for it does not build until you add the file to the
      # Nix store by hand (modules/desktop/apps.nix has the one command).
      packetTracer = false;

      # Helium's Widevine library, for sites with DRM, such as streaming
      # services that encrypt their media. Unfree, so it is off unless you say so.
      widevine = false;

      # The language of Helium's interface, which is also where Chromium takes
      # its date format from (it ignores LC_TIME): "en_GB" for 13/12/2026 and a
      # 24-hour clock. Null leaves the session's.
      heliumLanguage = null;

      # Web pages in Helium write 2026-12-13 where they leave the format to the
      # browser; a page that names a language keeps that one's. Needs an English
      # interface; date fields keep dd/mm/yyyy.
      heliumIsoDates = false;

      # The folder below your home with your own ONLYOFFICE templates, such as
      # "Nextcloud/Templates": the start page shows them below "Create new".
      # Null shows none.
      onlyofficeTemplates = null;

      # Packages with the fonts of your documents, such as
      # [ pkgs.libre-baskerville ]: ONLYOFFICE sees none of the system's.
      onlyofficeFonts = [ ];

      # The web address of your own Catppuccin userstyles repository, the
      # styles for sites the official collection does not cover. Helium gets a
      # bookmark to it; Stylus takes the styles by a step modules/desktop/apps.nix
      # describes. Null when you have none.
      userstylesUrl = "https://git.example.org/alice/catppuccin-userstyles";

      # The official Catppuccin userstyles as one Stylus import file, preset to
      # Mocha and your accent: a store path, such as a fetchurl of the
      # release's import.json with your own hash (the option's example shows
      # one). Null keeps the manual step of the bookmark.
      userstylesImport = null;

      # bitwarden-menu (`bwm`), a keyboard menu to your vault in fuzzel, and the
      # way to make new items (the Bitwarden desktop app is not installed, and
      # rbw's add gets HTTP 422 from Vaultwarden). Off unless you turn it on; then it needs the three
      # values (a build without one stops and names it). server: your
      # Bitwarden or Vaultwarden address; email: your vault account's;
      # twoFactor: 0 for an authenticator app, 1 for a code by mail, 3 for a
      # YubiKey.
      bitwardenMenu = {
        enable = false;
        server = "https://vault.example.org";
        email = "alice@example.org";
        twoFactor = 0;
      };
    };

    # The desktop.
    desktop = {
      # Which output each workspace (1 to 10) prefers: the first connected
      # one in `outputs` wins. Use a description as `swaymsg -t get_outputs`
      # prints it (make, model, serial), which survives a change of port or
      # a USB-C dock; a connector name such as eDP-1 can change. Put the
      # built-in panel last, so that undocked it takes every workspace.
      # Empty means Sway decides. kanshiProfiles above use the same names.
      workspaceOutputs = [
        {
          number = 1;
          outputs = [ "eDP-1" ];
        }
        {
          number = 2;
          outputs = [
            "Example Corp Monitor 0x00000000"
            "eDP-1"
          ];
        }
      ];

      # Unlock the login keyring after a login that gives PAM no password,
      # such as a YubiKey tap at the greeter, with the keyring's password
      # kept as a systemd credential of your user. It needs a one-time setup
      # on the laptop, `ravnix-keyring-unlock setup`, which gives the keyring
      # the password of the Bitwarden item rbwItem names (make it with
      # Bitwarden's generator first) and stores it; the option's description
      # has the steps. Until then it does nothing.
      keyring.autoUnlock = {
        enable = false;
        rbwItem = "GNOME Keyring - login (huginn)";
      };
    };

    # Where rbw finds your secrets at runtime. Only the server and the
    # account; no secret goes into this flake.
    secrets = {
      # Your Bitwarden or Vaultwarden server.
      rbwBaseUrl = "https://vault.example.org";
      # The account rbw logs in as. Both hosts log in to it and see the
      # whole vault: on the server, every agent can read every item once
      # you have run ai-unlock there (modules/common/rbw.nix).
      rbwEmail = "alice@example.org";
      # HTTPS tokens for git, each for exactly one remote: git gets the
      # forge's user and the item's password for that URL and no other.
      # Per host, so set it in the host's own module, not here, if only one
      # host should push. For example:
      #   gitTokens = [ {
      #     url = "https://git.example.org/alice/private.git";
      #     username = "alice";
      #     item = "Forge - API token (private, write)";
      #   } ];
      gitTokens = [ ];
    };

    # The server's terminal programs. Each is unset (null, or no account), and
    # its program is then installed without an account, until you set it. Where a password is
    # needed, the option names the Bitwarden item that holds it: rbw reads
    # it when it is needed, and the password is in no flake. A sync whose
    # password comes from the vault fails while the vault is locked.
    #
    # Your Nextcloud: muninn keeps a copy of the folders you name, synced
    # every few minutes without a window.
    nextcloud = {
      # The base address, without /remote.php or /dav.
      url = "https://cloud.example.org";
      # The account's login name, and the item with an app password for it
      # (Settings, Security, Create new app password).
      user = "alice";
      passwordItem = "Nextcloud - app password (server)";
      # A file on the server with an app password of its own, which the sync
      # reads instead of the item, so that it runs while the vault is locked
      # ("/home/alice/.config/ravnix/nextcloud-password"). You write it; the
      # option's description has the commands. And one with the push URL of an
      # Uptime Kuma monitor, which gets a beat after each full sync.
      passwordFile = null;
      heartbeatFile = null;
      # Paths in the account; "/" is all of it. Each lands at the same path
      # under localRoot (null: Nextcloud in your home directory).
      folders = [
        "/Documents"
        "/Notes"
      ];
      localRoot = null;
      # What the Nextcloud clients leave out, as the desktop client reads
      # patterns, relative to the root of the account: a name without a "/"
      # matches at any depth (".git", "*.tmp"), a path with a "/" starts at
      # the account root and has no leading "/" (for a local-only file of a
      # notes vault: "Notes/.obsidian/workspace.json"). The list is written to
      # the laptop's client as well as given to the server's. A copy that is
      # already there is not deleted by excluding it. The default is [ ".git" ].
      exclude = [ ".git" ];
      # Home folders that live in the copy: each becomes a link to the folder
      # given, below localRoot (here ~/Pictures to Photos, and screenshots to
      # Photos/Screenshots). A folder that holds files is left alone, with a
      # warning, until you move them. On the server, name the folders in
      # `folders` too. The rest: desktop, music, projects, publicShare,
      # templates, videos. Leave it { } to keep plain folders.
      homeDirs = {
        documents = "Documents";
        pictures = "Photos";
      };
    };

    # Your mail accounts in Thunderbird on the laptop, each by a name of your
    # choice: IMAP with TLS from the start, SMTP with TLS from the start (465)
    # or STARTTLS (port = 587 and starttls = true). With several accounts,
    # exactly one has primary = true. Thunderbird asks for each password once
    # to receive and once to send; tick the box in its question to keep it.
    # Leave it empty and Thunderbird is not installed.
    mail.main = {
      address = "alice@example.org";
      primary = true;
      # The login of the servers, if it is not the address.
      login = null;
      # Plain text below your mails, in several lines if you like. It has to
      # be here: one typed in Thunderbird is gone at its next start.
      signature = "";
      # Or a designed one, from an .html, .htm or .txt file of this flake
      # (git add it), with `signature` left empty: ./signature.html
      signatureFile = null;
      imap = {
        host = "imap.example.org";
        port = 993;
      };
      smtp = {
        host = "smtp.example.org";
        port = 465;
        starttls = false;
      };
      # Further addresses you write from, whose mail arrives in this account:
      # entries of the From menu, each with its own SMTP server, signature and
      # login (the address, unless `login` says otherwise). smtp.oauth2 = true
      # logs in on the provider's page, in a window or in the browser, which
      # Gmail wants.
      senders = {
        office = {
          address = "office@example.org";
          smtp.host = "smtp.example.org";
        };
      };
    };

    # Your calendar and contacts, copied by vdirsyncer and read in khal on the
    # server, and the calendar of this account in Thunderbird on the laptop
    # (it asks for the password once; a click on Waybar's clock opens it). For
    # Nextcloud both URLs are <url>/remote.php/dav/. carddavUrl is null to
    # keep no contacts.
    calendar = {
      caldavUrl = "https://cloud.example.org/remote.php/dav/";
      carddavUrl = "https://cloud.example.org/remote.php/dav/";
      user = "alice";
      passwordItem = "Nextcloud - app password (server)";
      # As in nextcloud above, each a file of its own or null.
      passwordFile = null;
      heartbeatFile = null;
      # The calendar khal puts a new event in, by its name on the server.
      defaultCalendar = "personal";
      # More calendars of the account that Thunderbird shows and never writes
      # to, by their names on the server.
      shownCalendars = [ ];
      # Calendars published as a file, which you only read: a name of your
      # choice and the address of the feed.
      feeds.class = {
        url = "https://calendar.example.org/class.ics";
        color = "light magenta";
      };
    };

    # Notifications that must reach you with the lid closed: one Matrix room
    # and one bot per topic (sessions, updates, backups, builds, services; no
    # other). The bots' tokens come from rbw, from the Bitwarden item called
    # "Matrix - access token (ravnix-TOPIC)" unless a topic sets tokenItem.
    matrix = {
      # Your homeserver's client API.
      homeserver = "https://matrix.example.org";
      # roomId is null until the room exists, then its id ("!..."). A topic
      # without one is warned about at build time, and ravnix-notify exits
      # with status 78 for it. botUser is only for the record.
      rooms = {
        sessions = {
          roomId = null;
          botUser = "@ravnix-sessions:example.org";
        };
        updates = {
          roomId = null;
          botUser = "@ravnix-updates:example.org";
        };
        backups = {
          roomId = null;
          botUser = "@ravnix-backups:example.org";
        };
        builds = {
          roomId = null;
          botUser = "@ravnix-builds:example.org";
        };
        services = {
          roomId = null;
          botUser = "@ravnix-services:example.org";
        };
      };
    };

    # How many backups each target keeps; see the comments in the file.
    backup.retentionFile = ./backups.toml;

    # This host's backup to the rest-server, services.restic-server above,
    # or null for none. Per host, so set it in each host's own module (as
    # `ravnix.backup.nas = { ... };`, beside this null), never here: two
    # hosts with one host name would prune each other's snapshots. The null
    # below is a default (a lib.mkDefault, written out because this file is
    # plain data), so a host module's plain value replaces it; `host` must
    # be that machine's networking.hostName. For the laptop, for example:
    #   backup.nas = {
    #     # The host's one name at the NAS: the name its snapshots carry,
    #     # its repository's path and its login's user. The retention
    #     # file's [targets.<target>.hosts.<host>] knows it, and no other
    #     # machine backing up to the estate's Internxt repository may use
    #     # it, nor may a name of `hosts` that is not a ravnix host.
    #     host = "huginn";
    #     # Bitwarden items: the repository password, and the password of
    #     # the login at the rest-server.
    #     passwordItem = "Restic - huginn repository";
    #     loginItem = "Restic - huginn rest-server login";
    #     # The home, minus ~/.cache and CACHEDIR.TAG directories (always,
    #     # and keep cannot take them back), minus what another copy
    #     # holds, plus a folder taken back.
    #     paths = [ "~" ];
    #     exclude = [ "~/Nextcloud" "~/Git" ];
    #     keep = [ "~/Nextcloud/notes" ];
    #     onCalendar = "daily";
    #     # Where the two secrets come from: "rbw" (the vault, only while
    #     # it is unlocked), or "file", a root-only file written once from
    #     # the vault, for a server that backs up unattended; secretsFile
    #     # says how to write it.
    #     secrets = "rbw";
    #   };
    backup.nas = {
      _type = "override";
      priority = 1000;
      content = null;
    };

    # The laptop's backup of its whole home to the second disk, with neither
    # the vault nor the network, or null for none. Like backup.nas, set it in
    # the host's own module, beside this null, which is a default:
    #   backup.local = {
    #     # The partition ravnix-second-disk makes for it.
    #     partitionLabel = "disk-second-backup";
    #     # Build output and other things that can be made again.
    #     exclude = [ "~/Git/**/node_modules" ];
    #   };
    # The repository's password is a root-only file that you write once;
    # the option passwordFile has the command. The rest has defaults: every
    # four hours on AC power, and a message after two days of use without a
    # new snapshot.
    backup.local = {
      _type = "override";
      priority = 1000;
      content = null;
    };

    # The host in your monitoring: its metrics to a Beszel hub, a heartbeat
    # to an Uptime Kuma push monitor, and the age of its newest backup on the
    # NAS to another one, each a user unit; null for none. Per host, like
    # backup.nas: set them in each host's own module, beside these nulls,
    # which are defaults (lib.mkDefault, written out). The secrets are names
    # of Bitwarden items, which rbw reads at each start; the hub's address
    # and its key are no secrets. For the laptop, for example:
    #   monitoring.beszel = {
    #     # The hub's address and its public key (the line it shows under
    #     # Add system).
    #     hubUrl = "https://metrics.example.org";
    #     hubKey = "ssh-ed25519 AAAA...";
    #     # The item whose password is the hub's token, and the name the
    #     # hub shows the host by.
    #     tokenItem = "Beszel - universal token";
    #     systemName = "huginn";
    #   };
    #   # Every 15 minutes, while a session is open; `down` while one of
    #   # the user units is not active. A missing beat is the alarm, so
    #   # the Kuma monitor's interval must exceed 15 minutes (30, say).
    #   monitoring.kuma = {
    #     pushUrlItem = "Uptime Kuma - push URL (huginn)";
    #     units = [ ];
    #   };
    #   # Needs backup.nas with secrets = "rbw". `down` once the newest
    #   # snapshot is maxAgeDays old. It runs daily and pushes nothing when
    #   # it cannot tell, so the Kuma monitor's interval must exceed a day
    #   # (25 or 26 hours, say).
    #   monitoring.backupAge = {
    #     pushUrlItem = "Uptime Kuma - push URL (huginn backup)";
    #     maxAgeDays = 3;
    #   };
    monitoring.beszel = {
      _type = "override";
      priority = 1000;
      content = null;
    };
    monitoring.kuma = {
      _type = "override";
      priority = 1000;
      content = null;
    };
    monitoring.backupAge = {
      _type = "override";
      priority = 1000;
      content = null;
    };
    # The agent's GPU collector, a fact of the machine: its hardware module
    # sets it (amd_sysfs on the IdeaPad, so the dGPU is never woken). The
    # null below is weaker even than that module's lib.mkDefault, so leave
    # it unless the machine has no hardware module.
    monitoring.gpuCollector = {
      _type = "override";
      priority = 1250;
      content = null;
    };

    # Your dictionary, as an absolute path to it in your checkout of this
    # flake: the tools add words to it at runtime, and every tool with a word
    # list gets them without a rebuild. Leave it out on a host that should
    # have no dictionary: it gets no sync of one.
    dictionary.file = "/home/alice/src/ravnix-private/dictionary.txt";

    # A user service syncs the dictionary with the tools' word lists (Handy,
    # LanguageTool, the prose skill) whenever one of them changes. false
    # leaves it to `ravnix-dict sync`, run by hand.
    dictionary.watch = true;

    # Your LanguageTool Premium account, whose word list the laptop keeps in
    # step with the dictionary: the name of your Bitwarden item whose
    # password is the API key, and the account you log in with. Both are
    # placeholders, and warn until you replace them.
    dictionary.languagetool = {
      rbwItem = "languagetool.example.org";
      username = "alice@example.org";
    };

    # The languages the editor installs language servers, formatters and
    # linters for. All of them; drop the ones you do not edit to keep the
    # editor small (the Odin toolchain behind "odin" is 2.3 GiB). Edit this
    # list: a second definition elsewhere is an error, unless it is a
    # lib.mkForce.
    editor.languages = [
      "bash"
      "json"
      "languagetool"
      "lua"
      "markdown"
      "nix"
      "odin"
      "python"
      "web"
    ];

    # The shell. secretEnv names the environment variables that `claude` gets
    # from your Bitwarden when it starts: the variable's name (capital
    # letters, digits and underscores) and the name or id of the item whose
    # password is its value (an id is the safer one: renaming the item never
    # breaks it). Only item names or ids go into this flake; rbw reads the
    # values at the moment `claude` starts, and no other program sees them.
    # For example:
    #   secretEnv = { SERVICE_API_TOKEN = "Service - API token"; };
    # (ravnix.shell.autoAttach is a seam for ravnix's own modules, not a value
    # to set.)
    shell.secretEnv = { };

    # Values the public Claude Code skills read (destinations, ids, house
    # rules), rendered to JSON and into the skills' text. A skill that needs
    # a missing value says which key to set. claude/skills/README.md lists
    # every key of the skills, claude/README.md those of the hooks. For
    # example:
    #   skillValues = {
    #     user.name = "Alice";
    #     vault.root = "/home/alice/Notes";
    #     plane.mcpUrl = "https://plane.example.org/mcp";
    #   };
    claude.skillValues = { };

    # ravnix's skills are linked into ~/.claude/skills; this adds your own by
    # name (a directory with a SKILL.md, or one pinned from upstream as a
    # flake input), replaces one of ravnix's, or leaves one out with null:
    #   skills = { my-skill = ./claude/skills/my-skill; laptop = null; };
    claude.skills = { };

    # How Claude Code lists a skill to the model, by name: "off" hides it,
    # "user-invocable-only" keeps only /NAME, "name-only" drops its
    # description. The skill stays installed. For example:
    #   skillOverrides = { json-canvas = "off"; };
    claude.skillOverrides = { };

    # The MCP servers Claude Code starts with in every project, by name, each
    # the JSON of one server as Claude Code's mcpServers holds it. A header or
    # an environment value must be a reference to a variable of Claude Code's
    # environment (`Bearer ${NAME}` or `${NAME}`), never a value, so that no
    # token enters the Nix store; shell.secretEnv above puts the variable
    # there. For example:
    #   mcpServers.docs = {
    #     type = "http";
    #     url = "https://mcp.example.org/mcp";
    #     headers.Authorization = "Bearer \${DOCS_API_TOKEN}";
    #   };
    # In a Nix string the reference is written \${NAME} (or ''${NAME} inside
    # ''...''): a bare ${NAME} is Nix's own interpolation and fails.
    # Ravnix declares one server itself on both hosts, chrome-devtools (a
    # headless Helium for Claude Code's browser tools); a server of that name
    # here replaces it.
    claude.mcpServers = { };

    # userInstructions and the three galdr values below are defaults (a
    # lib.mkDefault, written out because this file is plain data), so a host
    # module's plain value replaces each, and its own plugin list replaces
    # the ten instead of adding to them.
    # Your own instructions for Claude Code, a file linked from the store at
    # ~/.claude/CLAUDE.md. null declares none, and a file kept by hand stays
    # as it is. For example:
    #   userInstructions = ./claude/CLAUDE.md;
    claude.userInstructions = {
      _type = "override";
      priority = 1000;
      content = null;
    };

    # The MCP servers Claude Code knows in one project only, by the project's
    # absolute directory and then by server name, each as in mcpServers above
    # (references to variables, never token values). A server you add with
    # `claude mcp add` in that project stays. For example:
    #   projectMcpServers."/home/alice/src/shop".deploy = {
    #     type = "http";
    #     url = "https://deploy.example.org/mcp";
    #     headers.Authorization = "Bearer \${SHOP_DEPLOY_TOKEN}";
    #   };
    claude.projectMcpServers = { };

    # galdr as Claude Code's marketplace: galdr and the leaves it pins, from
    # the store. enable is off here; true turns it on.
    claude.galdr.enable = {
      _type = "override";
      priority = 1000;
      content = false;
    };
    # Which plugins of the galdr marketplace Claude Code enables, by name.
    # These are all eleven, as the default has them; list fewer to enable fewer.
    claude.galdr.plugins = {
      _type = "override";
      priority = 1000;
      content = [
        "galdr"
        "lead"
        "prose"
        "conventional-commits"
        "handoff"
        "journal"
        "ai-memory"
        "mimir"
        "simplify-changes"
        "conscience"
        "obsidian"
      ];
    };
    # A checkout of galdr (an absolute path, for example
    # "/home/alice/Git/galdr") to use instead of the store copy while you work
    # on galdr; on a host without it the switch warns and uses the store
    # copy. null uses the store copy.
    claude.galdr.checkout = {
      _type = "override";
      priority = 1000;
      content = null;
    };

    # Google's Antigravity beside Claude Code: the CLI (agy) on both hosts,
    # the App on the laptop. Off by default. With enable = true ravnix puts
    # the CLI on PATH with its self-updater off, merges the settings below
    # into ~/.gemini/antigravity-cli/settings.json, tightens ~/.gemini to
    # 0700, and gives it Claude's MCP servers, rules, skills and permissions
    # (modules/common/antigravity).
    antigravity = {
      # Install and configure the CLI. Off leaves nothing under ~/.gemini
      # written by ravnix.
      enable = {
        _type = "override";
        priority = 1000;
        content = false;
      };

      # The pin file of the CLI and the App, a path in your flake with
      # { "cli": { version; url; sha512; }, "app": { … } }, which the update
      # timer keeps current. Null uses ravnix's own pins in
      # packages/antigravity-cli and packages/antigravity-app.
      pins = {
        _type = "override";
        priority = 1000;
        content = null;
      };

      # Keys merged into ~/.gemini/antigravity-cli/settings.json at every
      # switch; a declared key replaces the file's value and the rest stays.
      # ravnix's defaults are colorScheme = "terminal" and
      # toolPermission = "always-proceed"; set a key here to override one.
      settings = { };

      # Your own instructions for Antigravity, written to ~/.gemini/GEMINI.md.
      # The default is ravnix's preamble followed by
      # claude.userInstructions above. For example:
      #   userInstructions = ./antigravity/GEMINI.md;
      userInstructions = {
        _type = "override";
        priority = 1000;
        content = null;
      };

      # The MCP servers Antigravity knows in every project, by name in its
      # mcp_config.json shape. The default is a translation of
      # claude.mcpServers above; set one here to change or add one. Keep the
      # override form: a plain { } would replace that translation. A server
      # that needs a token from the vault runs the bridge, for example
      #   command = "ravnix-mcp-bridge";
      #   args = [ "--token-var" "EXAMPLE_TOKEN" "--url" "https://mcp.example.org/mcp" ];
      #   env = { };
      # with EXAMPLE_TOKEN mapped in shell.secretEnv.
      mcpServers = {
        _type = "override";
        priority = 1000;
        content = { };
      };

      # The MCP servers Antigravity knows in one project only, by the
      # project's absolute directory and then by server name.
      projectMcpServers = {
        _type = "override";
        priority = 1000;
        content = { };
      };

      # Plugin directories to install into Antigravity from the store, each a
      # store path with a plugin manifest. This is the full list: empty, the
      # default, installs every galdr marketplace plugin that Claude Code's
      # enabledPlugins turns on; a list here replaces those. A plugin ravnix
      # installed that is dropped from the list is uninstalled; one ravnix
      # never installed stays. Use extraPlugins below to add directories
      # beside the default list.
      plugins = {
        _type = "override";
        priority = 1000;
        content = [ ];
      };

      # Plugin directories to install into Antigravity beside the plugins
      # above, each a store path with a plugin manifest; empty installs none.
      extraPlugins = {
        _type = "override";
        priority = 1000;
        content = [ ];
      };

      # Antigravity's permission rules by decision (allow, ask, deny), in its
      # own rule syntax; the default lists live in modules/common/antigravity.
      permissions = {
        allow = [ ];
        ask = [ ];
        deny = [ ];
      };

      # The desktop App on the laptop shape; off by default.
      app.enable = {
        _type = "override";
        priority = 1000;
        content = false;
      };
    };

    # The desktop's wallpaper and lock image. image is your own picture: a
    # path in your flake (./wallpaper.jpg) or an absolute path as a string;
    # null keeps ravnix's own wallpaper, Base with the ravnix mark in the
    # middle. tools is a list of SVG logos of your tools, for example
    # [ ./backdrop-logos/odin.svg ./backdrop-logos/rust.svg ], drawn on the
    # wallpaper in two Surface grays; empty draws none. Mind each logo's
    # license: ravnix ships no logo of a tool.
    desktop.backdrop = {
      image = null;
      tools = [ ];
    };

    # The radial menu behind the four-finger pinch on the trackpad. menu is
    # your own menu as a TOML file: a path in your flake, for example
    # ./radial/menu.toml (a rebuild picks up a change; `git add` a new file
    # first, since a flake sees only what git tracks), or a store path that
    # comes from a derivation. A string naming a file elsewhere, a store path
    # typed out (as text or as an unquoted path), a path outside the store and
    # a path to a missing or untracked file are refused. ravnix's own menu
    # (packages/sway-radial/menu.toml) is the model to copy. Null keeps
    # ravnix's own menu, which holds nothing that belongs to one machine: a
    # sink name, a display profile or an app of yours is what a menu of your
    # own is for.
    desktop.radial.menu = null;

    # ask, on the laptop: it answers questions about the vault, link.vault,
    # with a model on the machine itself, without a network. enable needs both
    # files, each an absolute path in a string to a GGUF file that lies on the
    # laptop, for example "/home/alice/.local/share/ask/model.gguf", and args
    # are further arguments of its llama-server. A model leaves memory after
    # idle without a request. key is a Sway key that opens ask, for example
    # "$mod+i". Set enable in the laptop's own module: the server refuses it.
    ask = {
      enable = false;
      embed = {
        file = null;
        args = [ ];
        readAhead = false;
      };
      model = {
        file = null;
        args = [ ];
        # Read the whole file into memory while the server starts. Worth it
        # for a large model whose layers stay in RAM.
        readAhead = false;
        # Another server in place of llama-server, as a function from the port
        # to its whole command: port: [ "/path/to/server" "--port" port ]. It has
        # to listen on 127.0.0.1 alone and refuse web pages. Null keeps
        # llama-server.
        command = null;
      };
      idle = "10min";
      # Let the model think before it answers: better answers, some seconds
      # later. `ask --think` and `ask --quick` switch it for one question.
      think = false;
      key = null;
    };

    # What the small scripts (packages/NAME) need of you, besides what they
    # read from claude.skillValues above (web.searxngUrl for searx, vault.root
    # for vault-check and the Anki deck builders, nextcloud.root
    # for claude-telemetry). None of them has a default that could pass for a
    # real value; a script whose value is not set says which one it wants.
    scripts = {
      # What vault-check accepts on purpose and the reference it compares
      # against, one entry per line: `unresolved NOTE NAME` accepts a link
      # that no note answers, `notes N` is the reference count of notes.
      # Empty writes no file, and vault-check warns that it is missing.
      # It lands in the Nix store: note names only, never a secret.
      vaultCheck.baseline = "";
      # The note that machine-facts --write, --check and --diff work on: an
      # absolute path, to a note with the two marker lines
      # `<!-- machine-facts:begin -->` and `<!-- machine-facts:end -->`.
      # For example "/home/alice/Notes/Laptop.md".
      machineFacts.note = null;
      claudeTelemetry = {
        # Whether this host writes the weekly report (Monday 07:00). The
        # daily rows run on every host that has a telemetry folder
        # (nextcloud.root in claude.skillValues); the report merges all
        # hosts' rows and has one writer, so turn it on for one host only.
        # The value is a default (a lib.mkDefault, written out because this
        # file is plain data), so in the module of that one host a plain
        # `ravnix.scripts.claudeTelemetry.report = true;` is enough.
        report = {
          _type = "override";
          priority = 1000;
          content = false;
        };
        # The folders the report scans for Nextcloud conflict files, absolute
        # paths without a colon. Empty scans the vault (vault.root).
        conflictRoots = [ ];
        # Names (no slash) of the folders your Claude Code memory store is in
        # or was in, so that writes to notes there are counted.
        memoryDirs = [ ];
      };
      # cm, Claude Code on the MiniMax plan or, with --deepseek, DeepSeek's
      # API: the Bitwarden items whose passwords are the API keys, by name or
      # id. Null leaves the option unset, and cm then says which one to set.
      cm = {
        minimaxItem = null;
        deepseekItem = null;
      };
      # The CCNA deck builder: where your card notes and their diagrams are,
      # as paths below the vault, and the name of the deck in Anki. Null
      # leaves ccna-deck unable to build and it says what to set.
      # For example "Notes/Cards", "attachments/cards" and "My CCNA". The
      # note prefix names the card notes, "<prefix> NN – Subject.md"; a second
      # deck uses its own prefix and deck name.
      ccnaDeck = {
        notesDir = null;
        mediaDir = null;
        deckName = null;
        notePrefix = "CCNA";
      };
      # The SAP deck builder: the folder of the transaction notes, the note
      # with the shortcut tables (null leaves out those cards), the base that
      # lists the transactions (only named in a warning) and the deck file it
      # writes, as paths below the vault.
      # For example "Notes/Transactions", "Notes/Transactions/Shortcuts.md",
      # "Notes/Transactions/Transactions.base" and "Decks/transactions.apkg".
      sapDeck = {
        notesDir = null;
        shortcutsNote = null;
        transactionsBase = null;
        out = null;
      };
    };

    # The one accent of the desktop: focus and place, never a state. One of
    # "mauve", "lavender", "pink", "flamingo", "rosewater", "teal", "sky" or
    # "sapphire". NixOS and home-manager both take it from here.
    theme.accent = "mauve";
  };
}
