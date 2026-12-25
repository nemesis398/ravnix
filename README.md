# ![ravnix](docs/brand/header.svg)

[![License: AGPL-3.0-or-later](https://img.shields.io/badge/license-AGPL--3.0--or--later-cba6f7?style=flat-square&labelColor=313244)](LICENSE)
[![NixOS unstable](https://img.shields.io/badge/NixOS-unstable-89b4fa?style=flat-square&labelColor=313244&logo=nixos&logoColor=cdd6f4)](https://nixos.org)
[![Tools in Odin](https://img.shields.io/badge/tools-Odin-b4befe?style=flat-square&labelColor=313244)](https://odin-lang.org)
[![Catppuccin Mocha](https://img.shields.io/badge/style-Catppuccin%20Mocha-cba6f7?style=flat-square&labelColor=313244)](docs/style.md)

**Two machines, one system.** Ravnix is a NixOS flake that splits your
computer in two. The laptop, `huginn`, runs the desktop and the graphical
applications. The server, `muninn`, runs your terminal sessions, so they keep
working when the lid closes, the train enters a tunnel, or the battery dies.
One key on the laptop opens them again, right where you left them.

![Terminal sessions in herdr: an Odin source file in Neovim on the left, the git log and the list of tools on the right, and four projects in the sidebar](docs/screenshots/sessions.webp)

## 💡 Why I built it

My laptop did two jobs at once. The terminal half, with its containers
and its Claude Code sessions, stopped whenever I closed the lid, and it drained
the battery while it ran.

I had already tried to move that half to a server, and it didn't stick. The
server was a stranger: none of my configuration, other clones of my
repositories, other credentials. So I never just carried on there.

In ravnix both machines are built from the same modules. The shell, the tools
and the look are the same on each, and links, notifications and the security
key cross from one to the other.

## 🖼️ How it looks

| | |
| --- | --- |
| ![The empty desktop: Waybar at the top, the ravens in the middle of the wallpaper, and the facts about the machine on the right](docs/screenshots/desktop.webp) | ![The lock screen: the same wallpaper without the bar, and a ring around the ravens](docs/screenshots/lock.webp) |
| The desktop. The wallpaper draws its own facts about the machine. | The lock screen. The ring lights up as you type. |
| ![The launcher fuzzel with a short list of applications](docs/screenshots/launcher.webp) | ![A notification at the top right that says that a backup has finished](docs/screenshots/notification.webp) |
| The launcher, fuzzel. | A notification from dunst. |

Everything is Catppuccin Mocha with one accent, and you pick the accent. The
rules behind it are in [the style guide](docs/style.md).

## 📈 Status

I work on both machines every day, and they took over from my Fedora setup.
Measured after the install, the laptop drew 10.4 W at idle, where Fedora drew
15.3 W.

**It isn't ready for you to install yet.** The template for your own flake is
there, but the guide that takes you from an empty disk to a running system is
still missing. Until then, ravnix is a good place to read and to borrow from.

Next come the rescue system and the local backup on a second disk, quick
settings written in Odin, and that guide.

## 🐦‍⬛ The name

In Norse myth, Odin keeps two ravens, Huginn and Muninn, thought and memory.
They fly out over the world every morning and tell him what they saw every
evening. Here the laptop is where you think and look, and the server
remembers. The tools ravnix writes for itself are written in Odin, the
programming language.

## 🔗 How it fits together

```mermaid
%%{init: {"theme": "base", "themeVariables": {"background": "#1e1e2e", "primaryColor": "#313244", "primaryTextColor": "#cdd6f4", "primaryBorderColor": "#cba6f7", "lineColor": "#7f849c", "secondaryColor": "#181825", "tertiaryColor": "#181825", "fontFamily": "JetBrainsMono Nerd Font, ui-monospace, monospace"}}}%%
flowchart TB
  subgraph huginn["huginn · the laptop"]
    desktop["Sway, Waybar, browser, apps"]
    term["terminal key"]
    linkd["ravnix-link daemon"]
    key["security key"]
  end
  subgraph muninn["muninn · the server"]
    herdr["herdr sessions"]
    work["Claude Code, chat, calendar"]
    queue["ravnix-link queue"]
    git["git and ssh"]
  end
  phone["your phone"]
  term -- "ssh over NetBird, reattaches when the link drops" --> herdr
  herdr --- work
  work -- "open a link, notify, move a note" --> queue
  queue -- "delivered in order when the laptop is back" --> linkd
  linkd --> desktop
  key -- "forwarded agent, a touch per signature" --> git
  work -- "ravnix-notify over Matrix" --> phone
```

The terminal key opens a ghostty on the laptop that attaches to herdr on the
server. What a session on the server wants from the desktop, such as opening
a link, showing a notification or moving a note in Obsidian, goes through
`ravnix-link`, and waits in a queue while the laptop is away. Git and ssh on
the server reach the git hosts with the security key in the laptop, so each
of those connections needs a touch from someone sitting there.

## 🧰 What you get

The flake holds no personal values. You keep yours in a private flake of your
own that imports this one, starting from the template in `templates/default/`.

- A Sway desktop on the laptop: Waybar, fuzzel, dunst, swaylock, kanshi and
  greetd, all in one Catppuccin Mocha theme with the accent you pick.
- Mail in Thunderbird on the laptop, with every account and sender declared.
- Terminal sessions on the server in herdr, with Claude Code, a
  calendar in khal, the toolchains and Podman.
- Claude Code kept current on both hosts: each new release is checked against
  Anthropic's manifest, and the running sessions move onto it without losing
  their work.
- One dictionary of your own words, synced with every tool that keeps a word
  list.
- Secrets read from Bitwarden through `rbw` when they are needed, and stored
  in neither repository.
- The server as a NixOS host, or a Proxmox image.
- A disk layout and install steps that touch only the disk your configuration
  names, by model and serial, checked by a guard before anything is written.

## 🧭 Principles

- **Nothing personal in this repository.** Every personal value is a typed
  option that your private flake sets, and a check against a deny list runs on
  every commit and every commit message.
- **New tools are written in Odin**, and each comes with tests that hunt for
  edge cases and a callgrind gate that fails when its instruction count rises
  more than 2 %.
- **No CI, a strict gate instead.** The git hooks run the fast checks on every
  commit and push, and all of them before a push to `main`. A branch push
  starts the full gate in the background on exactly the pushed commit, and
  the merge into `main` waits for its GitHub status `ravnix/gate`. A gate
  that dies leaves that status pending, which blocks the merge; rerun it with
  `scripts/gate-run.sh "$(git rev-parse BRANCH)"`
  ([scripts/README.md](scripts/README.md#the-detached-gate)).
- **One look.** Square corners, one accent, color only for state, no
  animation. [The style guide](docs/style.md) has the rules and the reasons.

## 🛠️ Tools

| Tool | What it does |
| --- | --- |
| [`ravnix-disk-guard`](tools/ravnix-disk-guard) | Picks the one disk an installer may write, by model and serial, and refuses when there is not exactly one |
| [`ravnix-second-disk`](tools/ravnix-second-disk) | Erases the laptop's second disk and partitions it for the rescue system and the local backup, after asking, installs the rescue system there, and refuses every other disk |
| [`ravnix-rescue`](tools/ravnix-rescue) | The command of the rescue system on the second disk: opens huginn's disk, restores from the local backup or the NAS, and reinstalls huginn |
| [`ravnix-link`](tools/ravnix-link) | Carries what the server wants from the desktop to the laptop, queued while it is away |
| [`ravnix-wiki`](tools/ravnix-wiki) | Writes the generated parts of the notes vault at night, one run at a time, and commits them; posts a short digest of the day to Matrix; finds notes by meaning |
| [`ask`](tools/ask) | Answers a question from the notes vault with a local model on the laptop's graphics card, offline, and names the notes it used |
| [`ravnix-raw`](tools/ravnix-raw) | Keeps the conversations with the agents as Markdown, one file per session, with secrets masked |
| [`ravnix-notify`](tools/ravnix-notify) | Posts a message to the Matrix room of a topic, so it reaches your phone with the lid closed |
| [`ravnix-keyring-unlock`](tools/ravnix-keyring-unlock) | Opens the login keyring after a YubiKey tap at the greeter, with its password kept as a machine-bound systemd credential |
| [`ravnix-tap-ask`](tools/ravnix-tap-ask) | Asks on the laptop's screen, naming the command and where it came from, before sudo waits for a tap on the security key |
| [`ravnix-dict`](tools/ravnix-dict) | Keeps one dictionary of custom words and feeds it to every tool that has a word list |
| [`claude-code-verify`](tools/claude-code-verify) | Proves that a Claude Code binary is the one Anthropic released |
| [`claude-roll`](tools/claude-roll) | Moves the Claude Code sessions in herdr onto the newly installed version without ending their work |
| [`ravnix-update`](tools/ravnix-update) | Brings the flake inputs of the hosts up to date through a bump branch, the gate and the private flake, then asks whether to switch |

## 📚 Read on

- [Install Nix on another distribution](docs/install-from-another-distro.md):
  evaluate and build the flake on a machine that does not run NixOS yet.
- [Style](docs/style.md): how ravnix looks, and the checklist for styling
  anything new.
- [Brand](docs/brand/README.md): the raven mark and which file to use where.
- [AGENTS.md](AGENTS.md): the rules for AI agents working in this repository.

## ⚖️ License

[AGPL-3.0-or-later](LICENSE). The authors are listed in [AUTHORS](AUTHORS).
