# The login keyring after a login that gave PAM no password
# (modules/desktop/keyring.nix, ravnix.desktop.keyring.autoUnlock).
#
# Four stages, all part of this check:
#
#   eval     the evaluated hosts: the secrets unit in every graphical
#            session; the unlock off by default, and with it on the user
#            service, its credential by name, its target and the ordering
#            against the graphical session, the tray autostart and the login
#            layout; no password in the store; the setup command on the
#            user's PATH, knowing the item of rbwItem; the option and the
#            install doc give `ravnix-keyring-unlock setup` first and the
#            manual pipe after it, which names the credential the tool reads.
#   gate     the wrapper Sway puts before the login layout: it starts the
#            target, waits, and runs the layout with its arguments as given,
#            also when the start fails.
#   daemons  ravnix-keyring-unlock against a private dbus-daemon and the real
#            gnome-keyring-daemon 50, started as pam_gnome_keyring starts it
#            after a tap and after a password, and its setup there with
#            stand-ins for rbw, the prompt and systemd-creds
#            (helpers/keyring-daemon-test.sh).
#   vm       a login through greetd that gives PAM no password, with an
#            encrypted keyring and the credential made by the setup command:
#            the keyring is unlocked before Helium starts, without a prompt;
#            no credential and a wrong one leave it locked with one line;
#            then `ravnix-keyring-unlock setup` with a stand-in rbw refuses
#            an item that holds the login password (the real unix_chkpwd),
#            changes the keyring's password to the item's otherwise, and the
#            next tap login unlocks it with the credential the setup made.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  me = import ../../templates/default/me.nix;
  user = me.ravnix.user.username;
  hostModules = import ../flake/helpers/host-modules.nix { inherit lib; };

  huginnOf =
    modules:
    inputs.nixpkgs.lib.nixosSystem {
      modules = [
        me
        { system.stateVersion = "26.05"; }
        self.nixosModules.laptop
        self.nixosModules.hardware-ideapad-pro-5-16ahp9
      ]
      ++ modules;
    };
  # The template sets it off, as a user who has not set it up yet does.
  on = {
    ravnix.desktop.keyring.autoUnlock.enable = lib.mkForce true;
  };
  huginnOff = huginnOf [ ];
  huginn = huginnOf [ on ];
  # The desktop module alone, and without an item: the setup then needs
  # --item.
  desktop = inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = hostModules ++ [
      self.nixosModules.desktop
      on
      { ravnix.desktop.keyring.autoUnlock.rbwItem = lib.mkForce null; }
    ];
  };
  # With the Secret Service switched off, the option is an error that says why.
  noKeyring = inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = hostModules ++ [
      self.nixosModules.desktop
      on
      { services.gnome.gnome-keyring.enable = lib.mkForce false; }
    ];
  };

  tool = self.packages.${system}.ravnix-keyring-unlock;
  credential = "ravnix-keyring-login";
  # The name the tool reads, from its source, so the module and the tool
  # cannot drift apart.
  toolCredential =
    let
      m = builtins.match ''.*CREDENTIAL_NAME :: "([^"]+)".*'' (
        builtins.readFile ../../tools/ravnix-keyring-unlock/main.odin
      );
    in
    if m == null then "" else lib.head m;
  # A constant of the tool in whole seconds, from its source, or null.
  toolSeconds =
    constant:
    let
      m = builtins.match ".*\n${constant} :: ([0-9]+) [*] time[.]Second\n.*" (
        builtins.readFile ../../tools/ravnix-keyring-unlock/main.odin
      );
    in
    if m == null then null else lib.toInt (lib.head m);
  # The budget of each phase, and the wait for the Secret Service's name.
  toolTimeout = toolSeconds "TIMEOUT";
  toolNameWait = toolSeconds "NAME_WAIT";
  # The variable the wrapper sets and the tool reads, from the source too.
  itemVariable = "RAVNIX_KEYRING_RBW_ITEM";
  toolReadsItem = lib.hasInfix ''os.get_env("${itemVariable}"'' (
    builtins.readFile ../../tools/ravnix-keyring-unlock/main.odin
  );
  setupCommand = "ravnix-keyring-unlock setup";
  setupLine = "systemd-creds --user encrypt --name=${credential} - \\";
  storePath = "~/.config/credstore.encrypted/${credential}";
  installDoc = builtins.readFile ../../docs/install-from-another-distro.md;

  units = host: host.config.systemd.user;
  serviceOf = host: (units host).services.ravnix-keyring-unlock or null;
  targetOf = host: (units host).targets.ravnix-keyring or null;
  # The unit that initializes the daemon PAM started, before anything asks
  # for the Secret Service, with or without the unlock.
  secretsOf = host: (units host).services.ravnix-keyring-secrets or null;
  secretsChecks =
    name: host:
    let
      u = secretsOf host;
      sc = u.serviceConfig;
    in
    if u == null then
      [ "${name}: ravnix-keyring-secrets.service is missing" ]
    else
      lib.optional (sc.Type or "" != "oneshot") "${name}: the secrets unit is not a oneshot"
      ++ lib.optional (
        sc.ExecStart or ""
        != "${pkgs.gnome-keyring}/bin/gnome-keyring-daemon --start --components=secrets"
      ) "${name}: the secrets unit runs ${sc.ExecStart or "nothing"}"
      ++ lib.optional (
        !(sc.RemainAfterExit or false)
      ) "${name}: the secrets unit does not stay active, so a daemon it starts dies with its exit"
      ++ lib.optional (
        !lib.elem "graphical-session-pre.target" u.wantedBy
      ) "${name}: graphical-session-pre.target does not pull in the secrets unit"
      ++ lib.optional (
        !lib.elem "graphical-session-pre.target" u.before
      ) "${name}: the secrets unit does not come before graphical-session-pre.target"
      ++ lib.optional (
        !lib.elem "graphical-session-pre.target" u.partOf
      ) "${name}: the secrets unit outlives the logout, so the next login does not run it"
      # It comes before graphical-session-pre.target, so a --start that
      # hangs holds the login; systemd's default would be 90 s.
      ++ lib.optional (
        !(sc ? TimeoutStartSec) || seconds sc.TimeoutStartSec > 10
      ) "${name}: a hung --start of the secrets unit holds the login for ${toString (sc.TimeoutStartSec or 90)} s, more than 10 s";
  # A time span of systemd's in seconds: a number, or a string "Ns".
  seconds = v: if builtins.isInt v then v else lib.toInt (lib.removeSuffix "s" v);
  unitText = host: name: (units host).units.${name}.text or "";
  # What the login layout's wrapper starts (sway.nix): ravnix-keyring.target
  # as its dependency, never as the anchor of the start.
  layoutTarget = "ravnix-session-layout-after.target";
  layoutOf = host: (units host).targets.ravnix-session-layout-after or null;
  # The packages of the system that give a program ravnix-keyring-unlock.
  setupPackages =
    host:
    lib.filter (p: (p.meta.mainProgram or "") == "ravnix-keyring-unlock") host.config.environment.systemPackages;

  hostChecks =
    name: host:
    let
      s = serviceOf host;
      t = targetOf host;
      sc = s.serviceConfig;
      text = unitText host "ravnix-keyring-unlock.service";
      has = l: x: lib.elem x l;
    in
    if s == null || t == null then
      [ "${name}: the service or the target is missing" ]
    else
      lib.optional (sc.Type or "" != "oneshot") "${name}: the service is not a oneshot"
      ++ lib.optional (
        sc.LoadCredentialEncrypted or "" != credential
      ) "${name}: the service does not load the credential ${credential} by name"
      # The wait for the name and one call that hangs after it fit; the
      # worst case of every phase at its limit does not (keyring.nix).
      ++ lib.optional (
        toolTimeout == null || toolNameWait == null
      ) "${name}: TIMEOUT or NAME_WAIT in the tool's main.odin is no longer whole seconds"
      ++ lib.optional (
        toolTimeout != null
        && toolNameWait != null
        && seconds (sc.TimeoutStartSec or 90) < toolNameWait + toolTimeout
      ) "${name}: the service's start timeout ${toString (sc.TimeoutStartSec or 90)} is shorter than the tool's wait of ${toString toolNameWait} s and one call of ${toString toolTimeout} s"
      # Active after its run, the service would keep the decrypted password
      # in its credentials directory for the whole session.
      ++ lib.optional (
        sc.RemainAfterExit or false != false
      ) "${name}: the service stays active, and with it the decrypted password"
      # A crash while the password is in memory writes no core dump with it.
      ++ lib.optional (
        sc.LimitCORE or null != 0 || !lib.hasInfix "LimitCORE=0\n" text
      ) "${name}: the service may dump core with the password in it"
      ++ lib.optional (
        sc.ExecStart or "" != "${tool}/bin/ravnix-keyring-unlock"
      ) "${name}: the service does not run the tool (${sc.ExecStart or "nothing"})"
      ++ lib.optional (
        s.wantedBy != [ ]
      ) "${name}: the service is wanted by something else than its target"
      ++ lib.optional (
        !(has t.wants "ravnix-keyring-unlock.service" && has t.after "ravnix-keyring-unlock.service")
      ) "${name}: the target does not wait for the service"
      ++
        lib.concatMap
          (
            u:
            lib.optional (
              !(has t.wantedBy u && has t.before u)
            ) "${name}: the target is not wanted by and before ${u}"
          )
          [
            "graphical-session-pre.target"
            "xdg-desktop-autostart.target"
          ]
      ++ lib.optional (
        !has t.partOf "graphical-session.target"
      ) "${name}: the target outlives the graphical session, so the next login would not unlock"
      # graphical-session.target does not stop at a logout of the Sway
      # session, but graphical-session-pre.target does (sway-powermenu stops
      # sway-session.target, which stops it). On huginn the target stayed
      # active across a logout, so a password login the second time ran no
      # unlock, the keyring stayed locked, and typing its password into the
      # prompt made gnome-keyring re-key it to the login password.
      ++ lib.optional (
        !has t.partOf "graphical-session-pre.target"
      ) "${name}: the target outlives a logout, so the next login in the same boot would not unlock and a typed password would re-key the keyring to the login password"
      # PartOf a target implies After it unless the unit says otherwise, and
      # after graphical-session.target is a cycle with before its pre target.
      ++
        lib.optional (!has t.before "graphical-session.target")
          "${name}: the target does not say it comes before graphical-session.target, so PartOf orders it after and makes a cycle"
      ++ lib.optional (
        host.config.ravnix.desktop.sessionLayout.after != [ "ravnix-keyring.target" ]
      ) "${name}: the login layout does not wait for the target"
      ++ lib.optional (
        layoutOf host == null
        || !(has (layoutOf host).wants "ravnix-keyring.target" && has (layoutOf host).after "ravnix-keyring.target")
      ) "${name}: ${layoutTarget} does not want and come after ravnix-keyring.target"
      ++ lib.optional (
        layoutOf host != null && !has (layoutOf host).partOf "graphical-session.target"
      ) "${name}: ${layoutTarget} outlives the graphical session"
      ++ lib.optional (
        layoutOf host != null && !has (layoutOf host).partOf "graphical-session-pre.target"
      ) "${name}: ${layoutTarget} outlives a logout, so the next login's layout would not wait for the unlock"
      ++ lib.optional (!host.config.services.gnome.gnome-keyring.enable) "${name}: gnome-keyring is off"
      # No secret in the store: the unit loads the credential by name, from
      # the user's credstore, and sets none itself.
      ++ lib.optional (
        !lib.hasInfix "LoadCredentialEncrypted=${credential}\n" text
      ) "${name}: the unit file does not load the credential by name"
      ++ lib.optional (lib.any (k: lib.hasInfix k text) [
        "SetCredential"
        "ImportCredential"
        "LoadCredential="
        "EnvironmentFile"
        "/nix/store/${credential}"
      ]) "${name}: the unit file sets a credential of its own"
      # The environment is NixOS's default for every unit and nothing more.
      ++ map (l: "${name}: the unit sets ${l}") (
        lib.filter (
          l:
          lib.hasPrefix "Environment=" l
          && builtins.match ''Environment="(LOCALE_ARCHIVE|PATH|TZDIR)=/nix/store/[^"]*"'' l == null
        ) (lib.splitString "\n" text)
      );

  failures =
    lib.optional (
      serviceOf huginnOff != null || targetOf huginnOff != null
    ) "off: the service or the target exists"
    ++ lib.optional (
      huginnOff.config.ravnix.desktop.sessionLayout.after != [ ]
    ) "off: the login layout waits for something"
    ++ lib.optional (layoutOf huginnOff != null) "off: ${layoutTarget} exists"
    ++ secretsChecks "off" huginnOff
    ++ secretsChecks "laptop" huginn
    ++ lib.optional (
      !(
        lib.elem "ravnix-keyring-secrets.service" (serviceOf huginn).wants
        && lib.elem "ravnix-keyring-secrets.service" (serviceOf huginn).after
      )
    ) "laptop: the unlock does not wait for the secrets unit"
    ++ hostChecks "laptop" huginn
    ++ hostChecks "desktop" desktop
    ++ lib.optional (setupPackages huginnOff != [ ]) "off: the setup command is on the PATH"
    ++ lib.optional (
      lib.length (setupPackages huginn) != 1
    ) "laptop: the setup command is not on the PATH once"
    # With rbwItem set, the command is a wrapper of its own; without, the tool.
    ++ lib.optional (
      huginn.config.ravnix.desktop.keyring.autoUnlock.rbwItem == null
    ) "laptop: the template sets no rbwItem"
    ++ lib.optional (
      lib.any (p: p == tool) (setupPackages huginn)
    ) "laptop: rbwItem is set, but the PATH has the tool without it"
    ++ lib.optional (setupPackages desktop != [ tool ]) "desktop: without rbwItem the PATH does not have the tool itself"
    ++ lib.optional (!toolReadsItem) "the tool does not read ${itemVariable}, which the wrapper sets"
    ++ lib.optional (
      !lib.any (a: !a.assertion && lib.hasInfix "autoUnlock" a.message) noKeyring.config.assertions
    ) "without gnome-keyring the option is no error"
    ++ lib.optional (
      toolCredential != credential
    ) "the tool reads the credential ${toolCredential}, the module loads ${credential}"
    ++
      lib.concatMap
        (
          { what, text }:
          let
            # What stands before the setup command: the advice must come
            # first, where someone who copies the command reads it.
            before = lib.head (lib.splitString setupLine text);
          in
          lib.optional (
            !(
              lib.hasInfix setupLine text
              && lib.hasInfix storePath text
              && lib.hasInfix "systemd-ask-password -n" text
            )
          ) "${what} lacks the manual setup for ${storePath}"
          # The one command comes first, the manual pipe after it.
          ++ lib.optional (
            !lib.hasInfix setupCommand before
          ) "${what} does not give `${setupCommand}` before the manual setup"
          ++ lib.optional (
            !lib.hasInfix "rbwItem" before
          ) "${what} does not say that rbwItem names the item the setup reads"
          ++ lib.optional (
            !lib.hasInfix "rbw unlock" before
          ) "${what} does not say that the setup needs the vault unlocked"
          # Seahorse is not installed, and the setup does its part.
          ++ lib.optional (
            lib.hasInfix "eahorse" text
          ) "${what} still sends you to Seahorse"
          ++ lib.optional (
            !lib.hasInfix "a password of its own" before
          ) "${what} does not advise a keyring password of its own before the setup command"
          # That password is never typed again, so it has to be kept.
          ++ lib.optional (
            !lib.hasInfix "password manager" before
          ) "${what} does not say to keep the keyring's own password in the password manager"
          # The events after which the credential no longer decrypts.
          ++ map (e: "${what} does not name ${e} as a reason to redo the setup") (
            lib.filter (e: !lib.hasInfix e text) [
              "TPM"
              "firmware update"
              "reinstall"
              "new machine"
            ]
          )
          # Encrypted at rest, but it now opens for anyone who can log in.
          ++ lib.optional (
            !lib.hasInfix "whoever can log in as you" text
          ) "${what} does not say that the keyring now opens for whoever can log in as you"
          # systemd-ask-password masks the input; it does not hide it.
          ++ lib.optional (
            lib.hasInfix "without echo" text || !lib.hasInfix "masked" text
          ) "${what} says the prompt hides the input; systemd-ask-password masks it"
        )
        [
          {
            what = "the option's description";
            text = huginn.options.ravnix.desktop.keyring.autoUnlock.enable.description;
          }
          {
            what = "docs/install-from-another-distro.md";
            # The doc's section about the keyring.
            text = lib.last (lib.splitString "the keyring for a YubiKey tap" installDoc);
          }
        ];

  evalChecks = pkgs.runCommand "desktop-keyring-autounlock-eval" { } (
    if failures == [ ] then
      "echo 'eval: off by default; the secrets unit with and without it; the service, its credential, the target and the order hold on the laptop and the desktop' > $out"
    else
      ''
        cat >&2 <<'EOT'
        ${lib.concatStringsSep "\n" failures}
        EOT
        exit 1
      ''
  );

  homeOf = host: host.config.home-manager.users.${user};
  swayConfig = host: "${(homeOf host).xdg.configFile."sway/config".source}";

  gate = pkgs.runCommand "desktop-keyring-autounlock-gate" { } ''
    set -euo pipefail
    fail() { echo "FAIL $*" >&2; exit 1; }
    off=${swayConfig huginnOff}
    on=${swayConfig huginn}
    grep -q '^exec sway-session-layout --focus 2 ' "$off" || fail "off: the layout line changed"
    ! grep -q 'session-layout-after' "$off" || fail "off: the layout waits"
    line=$(grep '^exec .*sway-session-layout --focus 2 ' "$on") || fail "on: no layout line"
    wrapper=$(echo "$line" | sed -n 's|^exec \(/nix/store/[^ ]*-session-layout-after\) sway-session-layout .*|\1|p')
    [[ -n $wrapper ]] || fail "on: the layout line does not start with the wrapper: $line"

    # The wrapper with a stand-in for systemctl, which records its arguments
    # and fails when told to.
    mkdir bin
    cat >bin/systemctl <<'EOF'
    #!${pkgs.runtimeShell}
    printf '%s\n' "$@" >"$PWD/systemctl.args"
    exit "''${STUB_RC:-0}"
    EOF
    cat >bin/layout <<'EOF'
    #!${pkgs.runtimeShell}
    printf '[%s]\n' "$@" >"$PWD/layout.args"
    exit 7
    EOF
    chmod +x bin/*
    systemctl=$(grep -o '/nix/store/[^ ]*/bin/systemctl' "$wrapper" | head -1)
    [[ -n $systemctl ]] || fail "the wrapper runs no systemctl of the store"
    sed "s|$systemctl|$PWD/bin/systemctl|" "$wrapper" >wrapper
    chmod +x wrapper

    rc=0
    ./wrapper bin/layout --focus 2 'a b' "c'd" "" >out 2>err || rc=$?
    [[ $rc == 7 ]] || fail "the layout's exit status is not passed on ($rc)"
    # The target that wants the units, not the units: started itself,
    # ravnix-keyring.target would be its transaction's anchor and run the
    # unlock again in a session where it has run.
    [[ $(cat systemctl.args) == $'--user\nstart\n--\n${layoutTarget}' ]] || fail "systemctl got: $(cat systemctl.args)"
    [[ $(cat layout.args) == $'[--focus]\n[2]\n[a b]\n[c\'d]\n[]' ]] || fail "the layout got: $(cat layout.args)"
    [[ ! -s err ]] || fail "a start that worked printed: $(cat err)"

    rm layout.args
    rc=0
    STUB_RC=1 ./wrapper bin/layout x >out 2>err || rc=$?
    [[ $rc == 7 && -e layout.args ]] || fail "a failed start keeps the layout from running"
    grep -q 'did not start' err || fail "a failed start is not said"

    # The setup's command on the PATH: the tool, with the item of rbwItem as
    # the default of ${itemVariable}, which the environment still overrides.
    setup=${lib.getExe (lib.head (setupPackages huginn ++ [ pkgs.hello ]))}
    grep -qF '${tool}/bin/ravnix-keyring-unlock' "$setup" || fail "the setup command does not run the tool: $setup"
    printf '#!%s\nprintf "%%s\\n" "$RAVNIX_KEYRING_RBW_ITEM" "$@"\n' ${pkgs.runtimeShell} >bin/show
    chmod +x bin/show
    sed "s|${tool}/bin/ravnix-keyring-unlock|$PWD/bin/show|" "$setup" >setup
    chmod +x setup
    got=$(env -u ${itemVariable} ./setup setup --bus x)
    [[ $got == ${
      lib.escapeShellArg "${huginn.config.ravnix.desktop.keyring.autoUnlock.rbwItem}\nsetup\n--bus\nx"
    } ]] || fail "the setup command got: $got"
    got=$(${itemVariable}=other ./setup setup)
    [[ $got == $'other\nsetup' ]] || fail "the environment does not win over rbwItem: $got"
    echo "gate: the layout starts ${layoutTarget} and waits for it, gets its arguments as given, and runs when the start fails; the setup command knows rbwItem" > $out
  '';

  daemons =
    pkgs.runCommand "desktop-keyring-autounlock-daemons"
      {
        nativeBuildInputs = [
          pkgs.dbus
          pkgs.gnome-keyring
          pkgs.libsecret
          pkgs.systemd
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.gnused
        ];
        TOOL = "${tool}/bin/ravnix-keyring-unlock";
      }
      ''
        bash ${./helpers/keyring-daemon-test.sh} | tee $out
      '';

  gpuAddress = "0000:00:10.0";
  # The item the VM's setup reads, from a stand-in for rbw, and the user's
  # login password, which the real unix_chkpwd checks the item against.
  vmItem = "GNOME Keyring - login (vm)";
  vmLoginPassword = "Login Pferd 31";
  vm = pkgs.testers.runNixOSTest {
    name = "desktop-keyring-autounlock";
    # As in tests/desktop/sway.nix: the overlay and the unfree names of the
    # desktop's apps on the node's package set.
    node.pkgs = lib.mkForce (
      import inputs.nixpkgs {
        inherit system;
        config.allowUnfreePredicate = (import ../../lib/unfree.nix { inherit lib; }).predicate { };
        overlays = [ self.overlays.default ];
      }
    );
    nodes.machine =
      { pkgs, ... }:
      {
        imports = [
          self.nixosModules.desktop
          ../../templates/default/me.nix
          on
        ];
        warnings = lib.mkForce [ ];
        system.stateVersion = "26.05";
        ravnix.desktop.keyring.autoUnlock.rbwItem = lib.mkForce vmItem;
        users.users.${user}.password = vmLoginPassword;

        # A login that gives PAM no password: greetd's initial session logs
        # the user in without authenticating, as a YubiKey tap leaves PAM
        # without a password. greetd starts when the test has set up the
        # keyring and the credential, and once per login after that.
        services.greetd.settings.initial_session = {
          command = "sway";
          inherit user;
        };
        # greetd is the display manager, which graphical.target wants; the
        # boot stops at multi-user.target so that no login comes before the
        # setup. greetd runs initial_session once per boot, which its runfile
        # records, so the test removes the file before each login.
        systemd.defaultUnit = lib.mkForce "multi-user.target";
        services.greetd.settings.general.runfile = "/run/greetd.run";

        # A TPM2 that the firmware reports, as huginn's fTPM under UEFI, so
        # that systemd-creds binds the credential to it (without UEFI,
        # systemd-analyze has-tpm2 says "partial": no firmware support).
        virtualisation.tpm.enable = true;
        virtualisation.useEFIBoot = true;

        # Software rendering, as in tests/desktop/sway.nix.
        environment.sessionVariables = {
          WLR_RENDERER = "pixman";
          WLR_NO_HARDWARE_CURSORS = "1";
        };
        ravnix.desktop.gpu.primary = gpuAddress;
        virtualisation = {
          qemu.options = [ "-vga none -device virtio-gpu-pci,bus=pcie.0,addr=0x10" ];
          memorySize = 3072;
          cores = 4;
        };
        environment.systemPackages = [ pkgs.libsecret ];
      };
    testScript = ''
      USER = "${user}"
      KEYRING_PASSWORD = "Pferd Batterie ü 42"
      SECRET = "cookie-key-0123456789"
      ITEM = "${vmItem}"
      NEW_PASSWORD = "Neues Pferd ü 7 Batterie"
      LOGIN_PASSWORD = "${vmLoginPassword}"
      LAYOUT_TARGET = "${layoutTarget}"
    ''
    + builtins.readFile ./helpers/keyring-vm-test.py;
  };
in
pkgs.runCommand "desktop-keyring-autounlock"
  {
    # The stages are attributes too, so that one can be built alone:
    # nix build .#checks.SYSTEM.desktop-keyring-autounlock.daemons
    passthru = {
      inherit
        evalChecks
        gate
        daemons
        vm
        ;
    };
  }
  ''
    cat ${evalChecks} ${gate} ${daemons} > $out
    : ${vm}
  ''
