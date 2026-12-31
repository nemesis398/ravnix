# rbw

rbw, the Bitwarden client behind `modules/common/rbw.nix`, is nixpkgs' `rbw`,
which since 1.20.0 builds the rbw-ng fork (github.com/TimotheFCN/rbw-ng). It
is a drop-in: the commands are still `rbw` and `rbw-agent`, and the config and
the local database are the same files. Until nixpkgs carried the fork, ravnix
built it itself in `packages/rbw-ng`, from the very tree nixpkgs now builds
(the same store path, no patches on either side).

## Why

rbw 1.15.0, the last upstream release (2025-12-31), cannot create or change an
entry on Vaultwarden 1.37: every `rbw add`, `rbw generate` and
`rbw edit` fails with `api request returned error: 422`. Vaultwarden requires
`encrypted_for` on cipher create and update (`src/api/core/ciphers.rs`), and
rbw 1.15.0 never sends it (doy/rbw#385, fix PR #386, unmerged). Upstream has
no maintainer since then (doy/rbw#338). rbw-ng carries that fix and the other
open upstream pull requests, each under its author's name.

Vaultwarden 1.38.0 made the field optional, so rbw 1.15.0 can write there
again (run in the VM of `common-rbw-vaultwarden`, 2026-12-31). The fork stays:
upstream has no maintainer, and Vaultwarden 1.38.0 gives new accounts
Bitwarden's V2 encryption, which rbw-ng reads since 1.21.0 only.

`common-rbw-shapes` fails the gate when nixpkgs' `rbw` is built from
anything but the fork, or moves to a version that this file has not reviewed.

## Review of 1.15.0 to 1.20.0 (2026-12-03)

Verdict: go, with the two conditions under "What ravnix does about it".
Read from the source of both tags; nothing was run for the review.

1. **Other hosts.** No telemetry and no update check. The only new outbound
   path is `rbw icon HOST` (`src/api.rs:2099`), which the CLI alone calls; it
   follows at most 5 redirects, only to public https hosts, and sends no extra
   header or client certificate off the server. New endpoints on the
   configured server: `GET /ciphers/{id}`, `PUT /ciphers/{id}/delete`,
   `PUT /ciphers/{id}/partial`, and `new_device_otp` on `/connect/token`.
   Every request names the client `cli` 2024.12.0 and the user agent
   `rbw-ng/1.20.0`. The fix itself sends `encrypted_for` (`src/api.rs:1023`,
   `:1959`).
2. **Secrets in new places.** One, on request only: a client that asks for a
   session gets `~/.local/share/rbw/session.json`, the vault key wrapped by a
   random 64-byte session key (mode 0600, written by rename), and the session
   key on stdout; `rbw lock` deletes it. The database gains `user_id`,
   `folders`, `last_sync` and `reprompt_mac`, no key material, and is written
   0600. The pid file is 0600 (was 0666). Logs are stricter: a request line
   that fails to parse is no longer logged verbatim.
3. **Sockets.** Directories stay 0700; no peer check added or removed. 13 new
   agent actions; decrypting and encrypting still need the unlocked key, and
   `lock_if_expired` now runs before every action. New unlocks without
   pinentry: `UnlockWith`/`LoginWith` (password in the request) and
   `UnlockSession` (session key plus file). The SSH agent socket still serves
   only `RequestIdentities` and `SignRequest`.
4. **Dependencies.** All 360 crates from crates.io; no git or path sources,
   no `[patch]`, no `build.rs`. Added: gzip for reqwest, a few RustCrypto
   crates (`chacha20`, `zeroize_derive`, ...), ICU data; `totp-rs` 5.7 to 6.0.
   `deny.toml` ignores RUSTSEC-2026-0387 and RUSTSEC-2026-0620 (Ed25519 and
   RSA only, stable toolchain), not checked offline.
5. **Other guarantees.** Stronger: the lock timer counts suspend, reprompt
   flags need the agent's own sync or an HMAC, pinentry text is escaped, a
   failed accept no longer kills the agent. Different: after one master
   password reprompt an entry stays open for 120 s for every client of the
   socket; pinentry gets `--timeout pinentry_timeout` (default 120 s, 0 waits
   forever); `rbw-agent --no-daemonize` exits 23 when an agent already
   answers; a 1.15.0 database has no reprompt MAC, so the agent syncs before
   its first decrypt.

## Review of 1.20.0 to 1.24.0 (2026-12-31)

Verdict: go, with the conditions at the end. Read from the source of both
tags in two parts (agent and secrets; network and dependencies), each by a
reviewing agent, not line by line: the diff has 48,000 added lines. The VM
tests named below ran on 1.24.0.

1. **Other hosts.** No telemetry and no update check found. New are
   attachments: the server names where a file is stored, and that host gets
   ciphertext without the access token (`src/api.rs:4450` refuses `http` after
   `https`, and private addresses unless the server is near them). ravnix
   calls no attachment command. Proxy variables now cover the notifications
   too, and an unusable one is an error instead of a direct connection. The
   client calls itself 2026.11.1 and `rbw-ng/1.24.0`.
2. **Secrets in new places.** No key material in the clear. The database gains
   MACs (`known_mac`, `item_keys_mac`), wrapped keys of V2 accounts, and the
   names of organizations. Every file is still 0600.
3. **Sockets.** Directories 0700 and no peer check, as before. One new unlock
   without pinentry: device approval (`rbw unlock --device`,
   `RBW_UNLOCK=device`, `ssh_unlock_with_device`), which a person has to
   approve on another device. The SSH agent now also signs with ECDSA keys;
   without `ssh_confirm` it signs unasked, as before.
4. **Dependencies.** 362 to 396 crates, all from crates.io; none removed, no
   major move, no git source, no `[patch]`, no `build.rs`. `fido2` is off by
   default and nixpkgs does not turn it on. `deny.toml` still ignores
   RUSTSEC-2026-0387 because the agent signs with Ed25519 and RSA only, which
   is no longer true: an ECDSA key in the vault is exposed to that timing
   leak.
5. **Other guarantees.** Stronger: the agent decrypts only values of the vault
   it last synced, which `known_mac` vouches for, and fails with `stale_value`
   for others. Still true: `pinentry_timeout` 0 waits forever, exit 23 beside
   a running agent, the lock timer counts suspend, an error to `CONFIRM`
   refuses, `rbw lock` deletes `session.json`. Different: a lookup by name
   fails as ambiguous when an organization's entry matches beside another
   one, archived entries are found by id only, and `rbw get` of an entry with
   master password reprompt asks or fails instead of printing nothing.

Conditions:

- The first unlock after the upgrade needs the server, once per host: a
  database of 1.20.0 has no `known_mac`, so the agent syncs before it decrypts
  anything. Offline, `ai-unlock` says that it uses the cached copy, and every
  `rbw get` after it fails.
- Device approval stays unused, because it skips the guard and so the relock
  cap.

## What ravnix does about it

- The pinentry guard answers `CONFIRM` with an error, never `OK`, so turning
  on `ssh_confirm` cannot approve signatures nobody saw.
- ravnix uses no unlock without pinentry (`rbw unlock --password-stdin`,
  `RBW_SESSION`, device approval): the guard is what arms the relock cap, and those paths skip
  it. `rbw-relock` running `rbw lock` still works and removes `session.json`.
- `pinentry_timeout = 0`, so an unlock prompt waits as it did with 1.15.0.
- The agent unit counts exit 23 as success, so a second start beside a
  running agent does not restart in a loop.

The timeout and exit 23 are asserted in `tests/common/rbw-shapes.nix`, the
`CONFIRM` answer in `tests/workbench/rbw.nix`; using no unlock without
pinentry is a convention that no check enforces. The upgrade of an older
database is not tested either: its first decrypt needs the server, which
the stand-in vault of `tests/workbench/rbw/make-vault.py` avoids by carrying
a `known_mac`. `tests/common/rbw-vaultwarden.nix` runs this
rbw against Vaultwarden 1.38.0 in a VM: `rbw add`, `rbw edit`,
`rbw generate` and `ssh-add -l` on the agent's socket.

## Known, not fixed

- The pinentry guard in `modules/common/rbw.nix` arms the relock cap on every
  pinentry call with an rbw waiting on a terminal. A master-password reprompt
  for a protected entry is such a call while the vault is already unlocked,
  so it moves the 12 h cap forward. rbw 1.15.0 did the same
  (`actions.rs:625`), and `rbw register` opens pinentry too; rbw-ng did
  not introduce it (whole-branch review, 2026-12-03).

## When nixpkgs moves to another version

`common-rbw-shapes` fails with the version it found. Read the diff between
the reviewed and the new tag with the five questions above, record the
answers here, then change the version in `tests/common/rbw-shapes.nix` and
run `common-rbw-vaultwarden` and `common-rbw-shapes`. If the review says no,
build the reviewed tag again in `packages/` until the fork is fixed.
