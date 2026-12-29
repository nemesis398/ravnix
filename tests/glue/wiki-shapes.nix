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
# The search is off with the rest on; on, it has qmd on the PATH, a service
# that a timer starts every minute, and its configuration in the command, and
# it needs the address of the embedding server.
# The step that commits what nobody committed is off with the rest on; on, its
# configuration is in the command, the night's run gets more time, and it needs
# the rest.
# The conversations (modules/glue/raw.nix) are off with the rest on; on, they
# have a service and a timer, on the laptop one that hands them to the server
# (tests/glue/raw.nix runs it), the search knows their directory, and a
# directory in the vault is refused.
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
  # A program of the user's takes the digest, so it needs no room.
  poster = pkgs.writeShellScript "made-up-poster" "cat";
  dPoster = build (
    server
    ++ [
      on
      digest
      { ravnix.wiki.digest.poster = lib.mkForce poster; }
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
  search = {
    ravnix.wiki.search = {
      enable = lib.mkForce true;
      embed = lib.mkForce "http://embed.example.org:8081/v1#made-up";
      model.url = lib.mkForce "http://llm.example.org:8082";
      model.name = lib.mkForce "made-up-chat";
      also = lib.mkForce [ "Plans" ];
      records = lib.mkForce [ "Old" ];
      rerankModel = lib.mkForce "/models/rerank.gguf";
    };
  };
  s = build (
    server
    ++ [
      on
      search
    ]
  );
  sLaptop = build (
    laptop
    ++ [
      on
      search
    ]
  );
  sNoServer = build (
    server
    ++ [
      on
      search
      { ravnix.wiki.search.embed = lib.mkOverride 40 null; }
    ]
  );
  sNoName = build (
    server
    ++ [
      on
      search
      { ravnix.wiki.search.model.name = lib.mkOverride 40 null; }
    ]
  );
  sNoWiki = build (server ++ [ search ]);
  leftovers = {
    ravnix.wiki.leftovers = {
      enable = lib.mkForce true;
      hours = lib.mkForce 8;
      unlisted = lib.mkForce [ "Reports" ];
    };
  };
  l = build (
    server
    ++ [
      on
      leftovers
    ]
  );
  lLaptop = build (
    laptop
    ++ [
      on
      leftovers
    ]
  );
  lNoWiki = build (server ++ [ leftovers ]);
  rawAt = dir: {
    ravnix.raw = {
      enable = lib.mkForce true;
      dir = lib.mkForce dir;
      time = lib.mkForce "01:10";
    };
  };
  r = build (
    server
    ++ [
      on
      search
      (rawAt "/srv/raw")
    ]
  );
  rLaptop = build (laptop ++ [ (rawAt "/srv/raw") ]);
  rNoKey = build (
    laptop
    ++ [
      (rawAt "/srv/raw")
      { ravnix.serverAccess.identityFile = lib.mkForce null; }
    ]
  );
  rInSync = build (server ++ [ (rawAt "${r.users.users.${user}.home}/Nextcloud/raw") ]);
  rInRoot = build (
    server
    ++ [
      (rawAt "/srv/sync/raw")
      { ravnix.nextcloud.localRoot = lib.mkForce "/srv/sync"; }
    ]
  );
  rNowhere = build (server ++ [ (rawAt null) ]);
  rInVault = build (server ++ [ (rawAt "${toString vault}/raw") ]);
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
  refresh = unit s "services" "refresh";
  hasQmd = c: lib.any (p: lib.getName p == "qmd") (home c).home.packages;
  noSearch = c: !hasQmd c && unit c "services" "refresh" == null && unit c "timers" "refresh" == null;
  searchConfig = {
    qmd = "qmd";
    check = "vault-check";
    embed = "http://embed.example.org:8081/v1#made-up";
    modelUrl = "http://llm.example.org:8082";
    model = "made-up-chat";
    rerank = "/models/rerank.gguf";
    expand = null;
    also = [ "Plans" ];
    records = [ "Old" ];
    raw = "/srv/raw";
  };
  rawUnit = c: kind: (home c).systemd.user.${kind}.ravnix-raw or null;
  noRaw = c: rawUnit c "services" == null && rawUnit c "timers" == null;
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
    ++ check (
      failed dPoster == failed m
    ) "a digest that a program of the user's takes is refused without a room"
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
    ) "nothing looks every hour for a waiting digest"
    ++ check (
      noSearch m && !(infix "--search" text)
    ) "the server has the search although ravnix.wiki.search.enable is off"
    ++ check (noSearch sLaptop && none sLaptop) "the laptop has the search, which is the server's"
    ++ check (hasQmd s) "the search has no qmd on the PATH"
    ++ check (failed s == failed m) "the search is refused with a server and ravnix.wiki.enable"
    ++ check (refuses sNoServer "ravnix.wiki.search.embed") "a search without an embedding server is not refused"
    ++ check (refuses sNoName "ravnix.wiki.search.model needs") "a model without a name is not refused"
    ++ check (refuses sNoWiki "ravnix.wiki.search.enable needs ravnix.wiki.enable") "a search without ravnix.wiki.enable is not refused"
    ++ check (
      refresh != null
      && lib.hasSuffix "/bin/ravnix-wiki refresh" (execOf refresh)
      && lib.all (lib.hasPrefix "PATH=") (lib.toList refresh.Service.Environment)
      && refresh.Unit.X-SwitchMethod == "keep-old"
      && !(refresh ? Install)
    ) "the refresh's service does not run `ravnix-wiki refresh` like the others"
    ++ check (
      refresh != null
      && refresh.Service.SyslogLevel == "notice"
      && refresh.Service.LogLevelMax == "notice"
    ) "the journal gets lines every minute from a refresh without a change"
    ++ check (
      (unit s "timers" "refresh").Timer == {
        OnCalendar = "minutely";
        AccuracySec = "5s";
      }
    ) "the index is not refreshed every minute"
    ++ check (
      !(infix "--leftovers" text) && (service m).Service.TimeoutStartSec == "20min"
    ) "the server has the step leftovers although ravnix.wiki.leftovers.enable is off"
    ++ check (none lLaptop) "the laptop has the step leftovers, which is the server's"
    ++ check (failed l == failed m) "the step leftovers is refused with ravnix.wiki.enable"
    ++ check (refuses lNoWiki "ravnix.wiki.leftovers.enable needs ravnix.wiki.enable") "the step leftovers without ravnix.wiki.enable is not refused"
    ++ check (
      (service l).Service.TimeoutStartSec == "45min"
    ) "the night's run has no time for the commits of the step leftovers"
    ++ check (noRaw s) "the server keeps conversations although ravnix.raw.enable is off"
    ++ check (
      lib.hasSuffix "/bin/ravnix-raw-send %S/ravnix-raw \"/srv/raw\"" (
        execOf (rawUnit rLaptop "services")
      )
      && (rawUnit rLaptop "timers").Timer.OnCalendar == "*:50"
    ) "the laptop does not hand its conversations to the server: ${execOf (rawUnit rLaptop "services")}"
    ++ check (failed r == failed m) "the conversations are refused with a directory"
    ++ check (refuses rNowhere "ravnix.raw.dir") "conversations without a directory are not refused"
    ++ check (refuses rInVault "ravnix.raw.dir is in") "conversations in the vault are not refused"
    ++ check (refuses rInSync "ravnix.raw.dir is in") "conversations in the synced folder are not refused"
    ++ check (refuses rInRoot "ravnix.raw.dir is in") "conversations in a named synced folder are not refused"
    ++ check (refuses rNoKey "ravnix.serverAccess.identityFile") "a laptop without a key for the server is not refused"
    ++ check (
      !noRaw r
      && lib.hasSuffix "/bin/ravnix-raw capture" (execOf (rawUnit r "services"))
      && (rawUnit r "services").Service.UMask == "0077"
      &&
        (rawUnit r "timers").Timer == {
          OnCalendar = "01:10";
          Persistent = true;
        }
    ) "the conversations are not kept every night at ravnix.raw.time";
in
pkgs.runCommand "glue-wiki-shapes" { nativeBuildInputs = [ pkgs.jq ]; } (
  if failures == [ ] then
    ''
      file=$(grep -oP -- '--digest \K\S+' ${pkgs.writeText "digest-command" (textOf d)})
      jq -S '.notify |= sub(".*/"; "") | .rbw |= sub(".*/"; "")' "$file" >got
      jq -S . ${pkgs.writeText "digest-config" (builtins.toJSON digestConfig)} >want
      diff want got
      file=$(grep -oP -- '--digest \K\S+' ${pkgs.writeText "poster-command" (textOf dPoster)})
      test "$(jq -r .notify "$file")" = ${poster}
      file=$(grep -oP -- '--search \K\S+' ${pkgs.writeText "search-command" (textOf r)})
      jq -S '.qmd |= sub(".*/"; "")' "$file" >got
      jq -S . ${pkgs.writeText "search-config" (builtins.toJSON searchConfig)} >want
      diff want got
      file=$(grep -oP -- '--leftovers \K\S+' ${pkgs.writeText "leftovers-command" (textOf l)})
      echo '{"hours":8,"unlisted":["Reports"]}' | jq -S . >want
      jq -S . "$file" >got
      diff want got
      touch $out
    ''
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
