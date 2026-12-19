# The timer of ravnix-wiki (modules/glue/wiki.nix) on the two shapes,
# evaluated as the private flake builds them, with the template's values:
# with ravnix.wiki.enable off neither host has the command, the service or
# the timer; on, the server has all three and the laptop none; the command
# names the vault; the unit sets PATH alone, so a signed commit finds its
# agent in the user manager's environment; ravnix.wiki.times is the timer's;
# and enabling it without a vault is an assertion that names the option.
# The digest is off with the rest on; on, it has its two services and timers
# and its configuration in the command, it needs a room and the rest, and it
# takes a key only for a server over https.
# tests/glue/wiki.nix runs it in a VM.
{
  self,
  inputs,
  lib,
  pkgs,
  system,
  ...
}:
let
  me = ../../templates/default/me.nix;
  user = (import me).ravnix.user.username;
  vault = (import me).ravnix.link.vault;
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
  server = [ self.nixosModules.server ];
  laptop = [
    self.nixosModules.laptop
    self.nixosModules.hardware-ideapad-pro-5-16ahp9
  ];
  on = {
    ravnix.wiki = {
      enable = lib.mkForce true;
      times = lib.mkForce [
        "02:15"
        "14:15"
      ];
    };
  };
  off = build server;
  m = build (server ++ [ on ]);
  h = build (laptop ++ [ on ]);
  room = {
    ravnix.matrix.rooms.updates.roomId = lib.mkForce "!digest:example.org";
  };
  digest = {
    ravnix.wiki.digest = {
      enable = lib.mkForce true;
      time = lib.mkForce "20:45";
      topic = lib.mkForce "updates";
      model.name = lib.mkForce "made-up-model";
      model.keyItem = lib.mkForce null;
    };
  };
  d = build (
    server
    ++ [
      on
      room
      digest
    ]
  );
  dLaptop = build (
    laptop
    ++ [
      on
      room
      digest
    ]
  );
  dNoRoom = build (
    server
    ++ [
      on
      digest
    ]
  );
  dNoWiki = build (
    server
    ++ [
      room
      digest
    ]
  );
  # The model at url, with the Bitwarden item of a key, or null for none.
  dModel =
    url: keyItem:
    build (
      server
      ++ [
        on
        room
        {
          ravnix.wiki.digest = {
            enable = lib.mkForce true;
            topic = lib.mkForce "updates";
            model.url = lib.mkForce url;
            model.keyItem = lib.mkForce keyItem;
          };
        }
      ]
    );
  dClear = dModel "http://llm.example.org:8080/v1/messages" "made-up item";
  noVault = build (
    server
    ++ [
      on
      { ravnix.link.vault = lib.mkForce null; }
    ]
  );

  check = cond: msg: lib.optional (!cond) msg;
  plain = builtins.unsafeDiscardStringContext;
  infix = a: b: lib.hasInfix (plain a) (plain b);
  home = c: c.home-manager.users.${user};
  commands = c: lib.filter (p: lib.getName p == "ravnix-wiki") (home c).home.packages;
  service = c: (home c).systemd.user.services.ravnix-wiki or null;
  timer = c: (home c).systemd.user.timers.ravnix-wiki or null;
  none = c: commands c == [ ] && service c == null && timer c == null;
  execOf = u: lib.concatStringsSep " " (lib.toList u.Service.ExecStart);
  textOf = c: (lib.head (commands c ++ [ { } ])).text or "";
  text = textOf m;
  unit =
    c: kind: name:
    (home c).systemd.user.${kind}."ravnix-wiki-${name}" or null;
  noDigest =
    c:
    lib.all (kind: unit c kind "digest" == null && unit c kind "digest-waiting" == null) [
      "services"
      "timers"
    ];
  daily = unit d "services" "digest";
  hourly = unit d "services" "digest-waiting";
  # What the tool must find in the file the command names with --digest; the
  # two programs are compared by name below.
  digestConfig = {
    url = "https://api.anthropic.com/v1/messages";
    model = "made-up-model";
    keyItem = null;
    thinking = "between_tools";
    effort = "low";
    topic = "updates";
    notify = "ravnix-notify";
    rbw = "rbw";
  };
  refuses = c: option: lib.any (lib.hasInfix option) (failed c);
  failed = c: map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);

  failures =
    check (none off) "the server has ravnix-wiki although ravnix.wiki.enable is off"
    ++ check (none h) "the laptop has ravnix-wiki, which is the server's"
    ++ check (lib.length (commands m) == 1) "the server has no ravnix-wiki command"
    ++ check (infix "--vault ${vault} " text) "the server's ravnix-wiki does not name the vault"
    ++ check (
      service m != null && lib.hasSuffix "/bin/ravnix-wiki run" (execOf (service m))
    ) "the service does not run `ravnix-wiki run`"
    ++ check (
      service m != null
      && lib.all (e: lib.hasPrefix "PATH=" e) (lib.toList (service m).Service.Environment)
    ) "the service sets more than PATH, and hides the user manager's environment"
    ++ check (
      service m != null && !((service m) ? Install)
    ) "the service starts at boot, not from its timer alone"
    ++ check (
      timer m != null
      &&
        (timer m).Timer.OnCalendar == [
          "02:15"
          "14:15"
        ]
    ) "the timer does not run at ravnix.wiki.times"
    ++ check (
      timer m != null && (timer m).Timer.Persistent
    ) "a run missed while the server was off is lost"
    ++ check (
      timer m != null && (timer m).Install.WantedBy == [ "timers.target" ]
    ) "the timer is never started"
    ++ check (lib.any (lib.hasInfix "ravnix.wiki.enable") (failed noVault)) "ravnix.wiki.enable without a vault is not refused"
    ++ check (
      noDigest m && !(infix "--digest" text)
    ) "the server has a digest although ravnix.wiki.digest.enable is off"
    ++ check (noDigest dLaptop && none dLaptop) "the laptop has the digest, which is the server's"
    ++ check (failed d == failed m) "the digest is refused with a room and ravnix.wiki.enable"
    ++ check (refuses dNoRoom "ravnix.matrix.rooms.updates.roomId") "a digest without a room is not refused"
    ++ check (refuses dNoWiki "ravnix.wiki.digest.enable needs ravnix.wiki.enable") "a digest without ravnix.wiki.enable is not refused"
    ++ check (
      refuses dClear "ravnix.wiki.digest.model.keyItem" && refuses dClear "ravnix.wiki.digest.model.url"
    ) "a key that would go out over http is not refused with the names of both options"
    ++ check (
      failed (dModel "http://llm.example.org:8080/v1/messages" null) == failed m
    ) "a server without a key is refused over http"
    ++ check (
      failed (dModel "https://llm.example.org/v1/messages" "made-up item") == failed m
    ) "a key over https is refused"
    ++ check (
      daily != null && lib.hasSuffix "/bin/ravnix-wiki run digest" (execOf daily)
    ) "the digest's service does not run `ravnix-wiki run digest`"
    ++ check (
      hourly != null && lib.hasSuffix "/bin/ravnix-wiki run digest-waiting" (execOf hourly)
    ) "the waiting digest's service does not run `ravnix-wiki run digest-waiting`"
    ++ check (
      hourly != null
      && hourly.Unit.ConditionPathExists == "%S/ravnix-wiki/digest-waiting"
      && !(daily.Unit ? ConditionPathExists)
    ) "the hourly service, and it alone, must be skipped while nothing waits"
    ++
      lib.concatMap
        (
          u:
          check (
            u != null && lib.all (lib.hasPrefix "PATH=") (lib.toList u.Service.Environment)
          ) "a digest service sets more than PATH"
          ++ check (
            u != null && u.Unit.X-SwitchMethod == "keep-old" && !(u ? Install)
          ) "a digest service starts with a switch or at boot"
        )
        [
          daily
          hourly
        ]
    ++ check (
      (unit d "timers" "digest").Timer == {
        OnCalendar = "20:45";
        Persistent = true;
      }
    ) "the digest's timer is not Persistent at ravnix.wiki.digest.time"
    ++ check (
      (unit d "timers" "digest-waiting").Timer.OnCalendar == "*:15"
    ) "nothing looks every hour for a waiting digest";
in
pkgs.runCommand "glue-wiki-shapes" { nativeBuildInputs = [ pkgs.jq ]; } (
  if failures == [ ] then
    ''
      file=$(grep -oP -- '--digest \K\S+' ${pkgs.writeText "digest-command" (textOf d)})
      jq -S '.notify |= sub(".*/"; "") | .rbw |= sub(".*/"; "")' "$file" >got
      jq -S . ${pkgs.writeText "digest-config" (builtins.toJSON digestConfig)} >want
      diff want got
      touch $out
    ''
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
