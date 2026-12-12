# ravnix-tap-ask

Asks on the laptop's own screen before sudo waits for a tap on the security
key. With `ravnix.security.u2f.enable`, a tap stands in for the password
(`modules/desktop/u2f.nix`). sudo also runs without a terminal, from a
program of the user's. There pam_u2f's "Please touch the FIDO
authenticator." goes to the caller and nobody at the laptop sees it, and
the key's blink looks like that of a git push. This tool refuses the tap
outright for a sudo over ssh, and puts a popup in front of it for a local
one, so that a touch answers a question the laptop's screen has asked.

What it is: consent against a mistaken touch. What it is not: a defense
against a hostile program of the user's, which can get around every check
here (see "Findings not fixed"); it cannot touch the key. The defense
against a hostile link is the allowlist forced command on the link's key,
`tools/ravnix-laptop-gate`: the link runs only its read-only calls, and
never sudo.

```sh
ravnix-tap-ask [--dry-run] [--root DIR] [--parent PID] [--user NAME] [--tty TTY]
ravnix-tap-ask askpass [PROMPT]
```

The second form is ssh-agent's `SSH_ASKPASS` for the keys loaded with
`ssh-add -c`: the same popup before each signature (see "askpass" below).
Two agents on the laptop run it: `sk-agent`, whose socket the server uses,
and `sk-agent-local`, for the laptop's own git hosts
(`modules/glue/sk-agent.nix`).

pam_exec runs it as root, right before pam_u2f in sudo's auth stack and in no
other:

```
auth [success=ignore default=1] pam_exec.so quiet quiet_log seteuid .../bin/ravnix-tap-ask
auth sufficient                 pam_u2f.so appid=pam://ravnix cue origin=pam://ravnix
auth sufficient                 pam_unix.so likeauth try_first_pass
```

Exit 0 lets pam_u2f run. Any other exit jumps over that one line, and the
rest of the stack runs as before: a terminal sudo asks for the password, and
one without a terminal fails because it has no way to ask. A jump sets no
result of the stack (Linux-PAM's `pam_dispatch.c`), so a failure of the tool,
even a crash, can only skip the tap and never grant anything.

## What it decides

| Exit | When |
| --- | --- |
| 0 | the popup's Allow was chosen, a second or more after it opened |
| 1 | `PAM_TYPE` is not `auth`; the user is not in `/etc/passwd`; the sudo came over ssh (logged); there is no `~/.config/Yubico/u2f_keys` (or it is empty); no FIDO key is plugged in; the command line is longer than 400 bytes; a `swaylock` of the user runs; no Sway of the user's greetd session listens on a Wayland socket; Deny, Esc or a click elsewhere; no answer in 30 seconds; an Allow sooner than a second in three popups in a row; the popup did not start or printed what fuzzel never prints |
| 2 | bad usage |

In the order it checks:

1. **The user**, `PAM_USER`, from `/etc/passwd`: its uid, gid and home.
2. **Over ssh?** On huginn sshd takes one key, the server's laptop-access
   key, so a sudo over ssh is that link, and it is refused with no popup and
   no tap. One line goes to the journal (authpriv.warning, through
   `/dev/log`): `ravnix-tap-ask: refused a sudo over ssh by USER from
   ADDRESS (HOW; no popup, no tap): COMMAND`. The caller over the link
   controls sudo's environment, its terminal (`script`) and, by a double
   fork, its parent. It does not control the login session that the kernel
   and logind put it in. So the session decides first: sudo's audit session
   (`/proc/PID/sessionid`, which changes only with CAP_AUDIT_CONTROL, and is
   logind's session id when audit is on) and the `session-N.scope` of its
   cgroup, each looked up in logind's state file `/run/systemd/sessions/N` as
   `sd_session_is_remote` does (`REMOTE=1`, or `SERVICE=sshd`). Then an
   ancestor that runs `sshd` or `sshd-session`, by its `exe` link, which a
   process cannot rename. Then `SSH_CONNECTION` in sudo's environment, whose
   first field names the client. An environment that says a local Wayland
   session changes none of this; the tests check it.
3. **A mapping**, `~/.config/Yubico/u2f_keys`, a regular file that is not
   empty. pam_u2f reads only that file under sudo, since sudo is setuid and
   pam_u2f ignores `XDG_CONFIG_HOME` there. Without it pam_u2f fails anyway,
   and a popup would ask for nothing.
4. **A key**: a `/sys/class/hidraw/*/device/report_descriptor` that declares
   FIDO's usage page 0xF1D0, as libfido2 recognizes a key. Without one there
   is nothing to touch.
5. **The command**: sudo's own `/proc/PID/cmdline`, its arguments joined by
   spaces. A control character becomes `?`, so an argument cannot start a
   line of its own and fake one of the popup's, and so does every Unicode
   format character (Cf: the bidi controls, zero-width characters, the soft
   hyphen, tags) and the line and paragraph separators, which could reorder
   or hide a part. Invalid UTF-8 becomes U+FFFD. A command longer than 400
   bytes gets no popup: a cut would keep the head and hide the tail, which is
   where `sudo env X=<padding> sh -c ...` puts what it runs, and showing both
   ends would hide the middle instead. The password still works for it.
   Then the origin, for the popup: `PAM_TTY`, a terminal on the laptop, or
   else the `comm` of sudo's parent.
6. **The lock screen**: a process named `swaylock` (or `.swaylock-wrapp`,
   NixOS's wrapper, cut to 15 bytes) with the user's real uid. The lock
   screen covers the popup, so nobody could answer it.
7. **The session**: the socket that the session's own Sway listens on. That
   Sway is a process named `sway` (or `.sway-wrapped`) with the user's real
   uid, whose nearest ancestor that is greetd or a Sway is greetd: not a
   headless Sway that the user's systemd started, and not one inside the
   session's Sway. The inodes of the sockets it holds open
   (`/proc/PID/fd`) are looked up in `/proc/net/unix`. The one that is a
   `wayland-N` in `/run/user/UID`, and still a socket there, is the popup's
   `WAYLAND_DISPLAY`. Any process of the user may bind a `wayland-0` of its
   own, so the lowest name, which this once took, says nothing.

The popup is fuzzel in dmenu mode, run as the user, never as root on the
user's display:

```
setpriv --reuid=UID --regid=GID --clear-groups --no-new-privs -- \
  fuzzel --dmenu --index --only-match --no-sort --layer=overlay \
         --lines=2 --minimal-lines --namespace=ravnix-tap-ask \
         --placeholder='Allow or Deny' --mesg=MESSAGE
```

Its input is `Deny` and `Allow`, in that order. Deny is the entry that is
selected, so an Enter by habit denies, and `--only-match` takes nothing
typed. Its environment is the session and nothing else: `WAYLAND_DISPLAY`,
`XDG_RUNTIME_DIR`, `HOME`, `USER`, `LOGNAME`, a `PATH` and `LANG`. Nothing of
sudo's environment or of PAM's reaches it. The message:

```
sudo wants a tap on the security key

command  sudo systemctl restart nix-daemon
user     alice
from     a terminal on this laptop, /dev/pts/3

Allow, then touch the key. Deny, Esc or 30 s: no tap.
```

The `from` line is `a terminal on this laptop, TTY` or `a program without a
terminal, NAME`; a sudo over ssh never gets this far.
An Allow sooner than a second after the popup opened counts as typed through
by accident, for example while the user was typing in the window that the
popup took the keyboard from. It never counts: the popup opens again, with
Deny selected and "Allow came too quickly and did not count. Choose again."
above the message, and waits another 30 seconds. After the third popup in a
row that was answered too soon (by a program, say), it denies. fuzzel's index
output is all it reads: exactly `1` is Allow, `0` or an exit 1 with nothing is
Deny, and anything else fails. After 30 seconds the popup is killed.

`--dry-run` decides without the popup and without a log line, prints the
reason it would skip or the popup's command line, and exits 0, so you can
see why no popup came:
`sudo ravnix-tap-ask --dry-run --user $USER --tty $(tty)`. `--root` reads
`/proc`, `/sys`, `/run`, `/dev/log` and `/etc/passwd` under another directory, for the
tests and the bench. `--parent`, `--user` and `--tty` stand in for sudo's
pid, `PAM_USER` and `PAM_TTY`. None of the flags is in the PAM line, and a
user who runs the program has no privilege to gain from them.

## askpass: a popup before each signature

ssh-agent runs `SSH_ASKPASS` before each signature by a key that `ssh-add
-c` loaded, with its prompt as the one argument and
`SSH_ASKPASS_PROMPT=confirm` in the environment, and signs only when it
exits 0 with nothing (or `yes`) on standard output. The prompt is
ssh-agent's own text, the key's comment and its fingerprint:

```
Allow use of key git: GitHub and Forgejo?
Key fingerprint SHA256:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU.
```

`ravnix-tap-ask askpass PROMPT` shows it in the sudo mode's popup and
prints nothing on standard output, so its exit status alone decides:

| Exit | When |
| --- | --- |
| 0 | the popup's Allow was chosen, a second or more after it opened |
| 1 | `SSH_ASKPASS_PROMPT` is not exactly `confirm` (a passphrase, or ssh-agent's `none` notice); no prompt, more than one argument, a prompt that is empty, only whitespace or not UTF-8; a prompt over 400 bytes or 6 lines; the agent's uid is not in `/etc/passwd`; a `swaylock` of that uid runs; no Sway of that uid's greetd session listens on a Wayland socket; Deny, Esc or a click elsewhere; no answer in 30 seconds; an Allow sooner than a second in three popups in a row; the popup did not start or printed what fuzzel never prints |

Bad usage exits 1 as well, which ssh-agent takes as a refusal. The reason
for a refusal goes to standard error, which is the agent's journal.

The user is the agent's own, by its real uid. Its lock screen and its
session's Wayland socket are found the way the sudo mode finds them (steps 6
and 7 above), in `/proc` and `/run`, and never in the agent's environment:
the agent may have started before the session's variables were imported,
and a `WAYLAND_DISPLAY` there could name any socket. fuzzel runs directly,
as the agent runs, without setpriv (which cannot clear the groups without
root), with the same flags as in the sudo mode plus `--mesg-mode=wrap`, so a
long line wraps even where the user's config says `expand`, and with the
same environment: the session and nothing else.

A prompt that the popup cannot show whole is refused, not cut: over 400
bytes or 6 lines (ssh-agent's own is two lines and under 200 bytes with a
label of 60), or invalid UTF-8, whose bytes the popup could only replace.
Each line is made safe as the sudo mode's command is: a control or format
character becomes `?`. ssh-agent's lines are indented by two spaces under
the popup's own, which start at the margin. The indent holds for the first
row of each line only: fuzzel wraps a long line back to the margin, so a
comment long enough to wrap can put a row at the margin. What is left
against that is the limits above and that the popup's own lines come first:

```
ssh-agent asks for a signature

  Allow use of key git: GitHub and Forgejo?
  Key fingerprint SHA256:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU.

Allow, then touch the key. Deny, Esc or 30 s: no signature.
```

The FIDO key is not looked for: without it, the signature after Allow fails.

### The password key

For a key whose comment starts with `ravnix-password: ` (the loader gives
that comment to a key of `use = "sudo-password"`, the server's sudo key for
when the security key is not there), the popup asks for the user's own
password instead of Allow or Deny, and the agent signs only when the PAM
service `ravnix-sudo-muninn` takes it (`modules/desktop/sudo-muninn-pam.nix`:
`pam_unix` alone, through `unix_chkpwd`, as the user). Every other comment
gets Allow and Deny as above, whatever else it says. A client of the agent's
socket that adds a key of its own with that prefix only gets the password
asked for its own key, and never sees the password.

The same checks come first (a confirm, the prompt whole, the user, no lock
screen, the session's Sway), then two more, each a refusal with no popup:
`/etc/pam.d/ravnix-sudo-muninn` is a regular file (libpam alone would fall
back to `other`), and fewer than three wrong passwords in the last 60 s.

fuzzel runs with `--dmenu --password --prompt-only=password: `, so it shows
each character as `*`, reads nothing and prints what was typed. The answer
is a password only when it is one line of 1 to 512 bytes with no NUL (which
would cut what PAM gets) and came a second or more after the popup opened.
Esc, nothing typed, more, two lines, a NUL, too soon, a crash and no answer
in 30 s refuse with no check and are not counted. Too soon does not ask again
here: nobody types a password within a second.

The password goes from fuzzel's standard output into a buffer that no read
moves, from there into PAM's conversation, in memory of malloc's that PAM
zeroes and frees, and nowhere else: no argument, no environment, no file, no
log line. The buffer is zeroed right after the check, and so is the read
buffer on the stack. The check holds only when PAM asked for the password
once and both `pam_authenticate` and `pam_acct_mgmt` said yes, so a service
that lets anyone in without asking holds nothing.

Before the popup, the process makes itself undumpable (`prctl
PR_SET_DUMPABLE 0`) and sets its core size to 0 (`RLIMIT_CORE`): a crash
while it holds the password leaves no dump for `coredumpctl`, and no other
process of the user can ptrace it or read its `/proc/PID/mem`. When either
call fails, it refuses with no popup.

The count of wrong passwords is `/run/user/UID/ravnix-tap-ask/password-fails`
(the runtime directory found as above, not `XDG_RUNTIME_DIR`): a 0700
directory and a 0600 file, one Unix time per line. Both must be the user's,
reached by no link, with no bits for group or others; anything else, or a
line that is no time, refuses every password prompt until the file is
fixed or gone. A wrong answer is written before PAM checks it, and the file
stays locked (`flock`) during the check, so a kill during the check counts
and two popups at once cannot both get the third try. The right password
empties it. A time in the future counts, so a clock that went back keeps
the lock longer instead of opening it.

## Why fuzzel, and why Odin

fuzzel and not zenity. fuzzel is already the menu behind every popup of the
desktop, and the theme module styles it from the roles: Base, a 1 px accent
frame, square corners, opaque colors, fixed width (`modules/theme/default.nix`,
`docs/style.md`). Its config is the user's own, which it reads because it
runs as the user. It is a layer-shell surface on the overlay layer, so Sway
does not tile it, and it holds the keyboard until it is answered. zenity is
GTK: a toplevel window that Sway would tile or float by a rule, styled by the
GTK theme and not by ravnix's roles, and it pulls GTK into a PAM path.

Odin and not Bash (AGENTS.md, rule 4). This is no wrapper. It decides who
may reach a security key, reading `/proc`, `/sys` and `/etc/passwd`, and each
step has edge cases that the tests hunt for: the pid in a comm with
parentheses, a loop in the process tree, a stale socket, a command line with
escapes. It runs as root inside sudo's PAM stack, where a shell's word
splitting and `IFS` are a liability, and it must fail closed on every error.

## Tests

`ravnix-tap-ask-tests` builds a system under a temporary root for each test
(`/etc/passwd`, the mapping, `/sys/class/hidraw` with a FIDO and a keyboard
descriptor, processes in `/proc` with their `exe` links, a real Unix socket
for Wayland). The popup is `tests/testdata/fake-fuzzel` behind
`tests/testdata/fake-setpriv`. They record their arguments, environment and
input, and answer as the test says. The tests cover:

- **No popup, and so no tap**, in each case where none fits: not auth; an
  unknown user, an empty one, or one with a `:`; a missing, empty, or
  directory mapping; only a keyboard, or no hidraw; a command over 400 bytes;
  a locked screen (the user's swaylock by either name, while another user's
  does not count); no session (a stale file, the lock file alone, Sway on a
  `wayland-x` or in another directory, a socket Sway does not hold, no Sway,
  no runtime directory).
- **Over ssh, refused with one log line and no popup**, whatever the popup
  would answer: by an sshd ancestor with a terminal made inside it; by its
  program while it calls itself `sshd: alice@notty`; by `SSH_CONNECTION`;
  and by the session alone, while the caller has reparented sudo to pid 1,
  given it a terminal and an environment of a local Wayland session: by the
  audit session with the cgroup moved, by the cgroup with no audit session,
  by `SERVICE=sshd` with `REMOTE=0`. Without `/dev/log` it still refuses.
- **The session's own Sway**: its socket wins over a lower `wayland-0` of a
  headless Sway under the user's systemd, a `wayland-00` of a Sway inside the
  session's, and a `wayland-2` nobody holds; another user's Sway under greetd
  does not count.
- **A too-soon Allow asks again**, in both modes: the second popup says why
  above the same question, its Allow counts and its Deny, Esc or failure
  stands; three too soon in a row refuse.
- **Every answer but Allow skips the tap**: Deny, Esc, an Allow that is too
  soon, output fuzzel never prints, too much output, a crash, a popup that
  does not start, and no answer, which is killed after the timeout.
- **The origin of a local sudo**: a terminal; a program without a terminal;
  a loop in the process tree; a sudo whose parent is gone.
- **askpass**: the session found in the system while the test runner's
  environment has none; the prompt shown indented and whole; fuzzel run
  without setpriv, with `--mesg-mode=wrap` and the session's environment;
  Allow signs, and Deny, Esc, a too-soon Allow, `yes`, too much output, a
  crash, no answer and a popup that does not start refuse; a locked screen;
  no session, the session's Sway gone, root's agent, an unknown uid; every
  `SSH_ASKPASS_PROMPT` but `confirm`; no prompt, two, an empty, a blank and
  an invalid UTF-8 one; one byte over 400, ssh-agent's 1023, seven lines,
  while 400 bytes and six lines are shown; controls, bidi and zero-width
  characters as `?`, and a forged popup line kept indented; bad usage exits 1.
- **The password key**: the right password signs, checked once, by the
  service `ravnix-sudo-muninn` for the agent's user, and zeroed afterwards;
  it is in no argument or environment of fuzzel, which reads nothing; the
  count is 0700 and 0600 and empty after it. Three wrong ones refuse and
  count; the fourth try gets no popup, the right password neither; the wrong
  answers 60 s old ask again; two wrong and the right one clear the count;
  a count from the future still refuses. Esc, nothing typed, a too-soon
  answer, 600 and 10000 bytes, a NUL, two lines, a crash, a failed exit, no
  answer and no fuzzel neither check nor count. A locked screen; no PAM
  service file, or a directory in its place; the real libpam without a
  service, an empty password, a NUL or no user refuses. Only the exact
  prefix at the start of the prompt asks for a password (`:x`, another
  case, a second space, the prefix later in the comment or on a later line
  keep Allow and Deny). A count it cannot trust refuses with no popup:
  malformed lines, no newline at the end, too big, 0644, a link, a 0755
  directory, a file in the directory's place.
- **The popup itself**: the command shown safely (controls, bidi, zero-width
  and tag characters replaced, other scripts kept); the message; setpriv's
  drop to the user's uid and gid; fuzzel's flags; its input; its environment
  without PAM's or the test runner's.

The check `desktop-u2f` reads the evaluated PAM files: sudo alone has the
line, right before pam_u2f, with these flags. `desktop-u2f-vm` runs it on a
machine: the password still opens sudo, a wrong one does not, and without a
terminal it fails as before; the same line pointed at `true` still refuses
a wrong password; a sudo over ssh is refused with one journal line.

The bench, `ravnix-tap-ask-bench`, decides `--dry-run` on `bench/root`. That
system has a mapping, a key, a greetd session's worth of processes with
their sessions, and a `/proc/net/unix`, but no socket that Sway holds, so
the run reads every file a real one reads and stops before the popup.

## Findings not fixed

- **Consent, not a wall.** A program that runs as the user on the laptop
  can get around every check here. Such a program can leave the ssh
  session, having its own systemd or Sway start sudo (`systemd-run --user
  --pty`, `swaymsg exec`), and that sudo is a local one, with a terminal or
  without. It can answer the popup itself, since Sway lets any client type
  through its virtual-keyboard protocol, as wtype does. It can start a Sway
  of its own; that one is no longer taken for the session's, but a process
  that can do all this can also make the session's Sway start it. What it
  cannot do is touch the key. Against a mistaken touch the popup holds: it
  names what the touch is for, before the key blinks. Against a hostile
  program it does not. The laptop-access link is no way to start one: its
  key runs the gate (`tools/ravnix-laptop-gate`,
  `modules/glue/laptop-access.nix`), which runs only the calls it is for and
  no shell or program that the server can direct.
- **Any FIDO key brings the popup**, not only the one the mapping names:
  telling them apart takes an assertion against the key, which is pam_u2f's
  work. After Allow, a key that is not enrolled fails at once, and the
  password asks.
- **An open fuzzel blocks the popup.** fuzzel runs once per display (its lock
  file in `XDG_RUNTIME_DIR`), so a sudo while the launcher or another menu is
  open gets no popup and no tap, and sudo asks for the password.
- **Nothing logs the decision.** The PAM line is `quiet_log`, so that a sudo
  without a key leaves no "failed: exit code 1" in the journal, and the tool
  itself writes no log line.
- **One Sway per user.** With two greetd sessions of the user, each with a
  Sway, the lowest socket of the two wins. ravnix runs one.
- **askpass needs a wrapper to be `SSH_ASKPASS`.** ssh-agent runs
  `SSH_ASKPASS` as one program with the prompt as its only argument, so
  `SSH_ASKPASS=ravnix-tap-ask askpass` does not work as it reads: the agent's
  unit needs a script that runs `ravnix-tap-ask askpass "$@"`.
- **askpass holds the agent.** ssh-agent waits for its askpass before it
  serves anything else, so while the popup is open, up to 30 seconds (two
  more when it has to ask again), every other request to that agent waits too.
- **askpass cannot say who asked.** ssh-agent does not know which command on
  the other end of a forwarded socket wants the signature; the popup names
  the key by its comment, which is why each use gets a key of its own. Any
  client of the agent's socket can add a key of its own with `-c` and any
  comment, and get a popup for it; that signature needs no security key.
- **ssh-agent's notice before a touch is not shown.** For a key that needs a
  touch, ssh-agent may also run `SSH_ASKPASS` with `SSH_ASKPASS_PROMPT=none`
  and a "Confirm user presence" text, and kill it when the signature is
  done. askpass refuses that at once, with no popup; the popup's own last
  line says to touch the key.
- **The password key signs without a touch.** Anything that runs as the
  user on the laptop can read that key from sk-agent's memory or its file
  and sign without any popup; the popup and the count only keep the server's
  side from ever seeing the password. The real PAM check is covered only by
  its refusals in the sandbox, which has no `/etc/pam.d`; that the right
  password passes through `unix_chkpwd` is for a machine.
- **The count of wrong passwords is the user's.** It sits in the user's own
  runtime directory, so the user (or a program of theirs) can empty it; it
  slows down a wrong guess typed into the popup, not a program that runs
  `unix_chkpwd` itself. A file it cannot trust refuses until it is removed,
  which the next logout does.
- **An open fuzzel blocks the askpass popup too**: a signature while another
  menu is open is refused.
