# Claude Code skills

The skills that came over from an earlier setup live in their own
repositories now, and Claude Code installs them as plugins of galdr's
marketplace (`ravnix.claude.galdr`, `modules/common/claude-galdr.nix`),
pinned in ravnix's `flake.lock`. Their hooks, which ravnix used to wire
itself, come with the plugins. Changes go to the repositories.

| Skill | Repository | Its config file |
| --- | --- | --- |
| `ai-memory` | github.com/nemesis398/ai-memory | `~/.config/ai-memory/config.json` |
| `handoff` | github.com/nemesis398/handoff | `~/.config/handoff/config.json` |
| `journal` | github.com/nemesis398/journal | `~/.config/journal/config.json` |
| `prose` | github.com/nemesis398/prose | `~/.config/prose/config.json` |
| `conventional-commits` | github.com/nemesis398/conventional-commits | none |
| `simplify-changes` | github.com/nemesis398/simplify-changes | none |
| `conscience` | github.com/nemesis398/conscience | none |

ravnix writes those config files from `ravnix.claude.skillValues`
(`modules/common/claude-leaf-config.nix`); `claude/README.md` says which
keys each one takes.

This directory holds the skill that is ravnix's own:

| Skill | Does |
| --- | --- |
| `laptop` | how to change the laptop, huginn: which repository, how to build and switch, what never to touch; installed on the laptop shape only |

## How a skill gets its values

A skill holds no personal value. Each one it needs is a key of
`ravnix.claude.skillValues`, set in the private flake (`claude/README.md`
says how). A skill's text names a value as `{{KEY}}`, and
`lib/claude-skills.nix` puts the value in when the home is built. It has to
be in the text itself: Claude Code reads a skill's description to decide
whether to load it, before any script could look anything up. Three names
are ravnix's own: `{{ravnix.python}}` (the python3 a script would run with),
`{{ravnix.skillDir}}` and `{{ravnix.skillsDir}}`.

**A key that is not set stops the skill.** The rendered `SKILL.md` then
opens with an instruction to stop and one line per key, "set `KEY` in your
ravnix skill values".

| Key | Type | Used by | What it is |
| --- | --- | --- | --- |
| `user.name` | string | `laptop` | how the skill names the user |
| `laptop.model` | string | `laptop` | the laptop's model and GPUs, as the description should match them |
| `laptop.checkout` | string, an absolute path | `laptop` | the ravnix checkout the laptop is built from (`ravnix.dev.checkout`) |
| `laptop.privateFlake` | string, an absolute path | `laptop` | the private flake |
| `laptop.note` | string, an absolute path | `laptop` | the machine's note, which `machine-facts --write` keeps |
| `laptop.hostName` | string | `laptop` | the laptop's host name, which the switch step compares with `hostname`; ravnix sets it on the laptop shape from `networking.hostName` |

## How they are installed

`homeModules.claude-skills` (`modules/common/claude-skills.nix`) renders
ravnix's skills into one tree in the store and links each directory at
`~/.claude/skills/NAME`.

`laptop` is linked on the laptop shape only (`modules/glue/claude-skills.nix`
leaves it out on any other), and its switch step refuses on a host that is
not huginn, so no session on the server switches it to the laptop's system.

`ravnix.claude.skills` adds skills beside ravnix's own, by name: a skill of
the private flake's, or one pinned from upstream as a flake input. A name of
ravnix's set there replaces ravnix's skill; `null` leaves it out. The module
merges ravnix's skills under it, so a definition at any priority, the
`lib.mkDefault` the NixOS module forwards included, adds to them instead of
replacing all of them.

`ravnix.claude.skillOverrides` says how Claude Code lists a skill to the
model, by the name Claude Code shows (`PLUGIN:NAME` for a plugin's): `"off"`,
`"user-invocable-only"` (only `/NAME`), `"name-only"` (no description) or
`"on"`. It goes into the settings' `skillOverrides`, merged: a name set there
wins at every switch, any other keeps what `/skills` wrote, and a name taken
out keeps its last state in the file.

## Tests

The check `claude-skills` (`tests/claude/skills.nix`) checks that every key
a skill names is a row of the table above and every row is used, and that
none of galdr's skills is back here. The check `claude-skills-render`
(`tests/claude/skills-render.nix`) builds a home: the skills linked and
rendered, the stop lines for every missing key, a skill replaced and one
left out, and the laptop skill's switch guard. The check `claude-leaf-config`
(`tests/claude/leaf-config.nix`) loads the leaves' config files through the
leaves' own loaders.

## Known gaps

- The rendered text is as current as the last switch: a value changed in the
  private flake reaches a skill's Markdown at the next switch.
