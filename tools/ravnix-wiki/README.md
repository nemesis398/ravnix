# ravnix-wiki

Writes the generated parts of a notes vault, the parts no person and no model
writes by hand. Each part is a *step* of this tool. One run takes a lock, runs
the steps, adds one line to the day's log note and commits what it wrote. A user
timer on the server starts it (`modules/glue/wiki.nix`, `ravnix.wiki.*`).

There is no step yet. The index of all notes, the topic pages and the day's
digest come next, one step each.

```
ravnix-wiki --vault DIR [--state DIR] [--commit PROGRAM] run [--dry-run] [STEP...]
ravnix-wiki --vault DIR steps
ravnix-wiki --help
```

| Argument | Is |
| --- | --- |
| `--vault DIR` | the vault; it must hold a directory `.obsidian`, so an empty or unmounted copy is never written to |
| `--state DIR` | the lock and the list of uncommitted files; default `$XDG_STATE_HOME/ravnix-wiki`, else `~/.local/state/ravnix-wiki` |
| `--commit PROGRAM` | what commits, called as `PROGRAM MESSAGE PATH...`; default `vault-commit` from `PATH` |
| `--dry-run` | the steps run and nothing they would write is written; only the log line is |
| `STEP...` | only these steps, in the tool's own order; without a name, all of them |

`steps` prints the names, one per line.

## What it may write

| Path in the vault | Who |
| --- | --- |
| `Index.md` | a step |
| `Topics/NAME.md`, directly in that folder | a step |
| `Log/Log YYYY-MM-DD – night.md` of today | the run itself, never a step |

The list is in the code and no option widens it. Any other path is refused
before anything is opened, and the step that asked for it fails: an absolute
path, an empty, `.` or `..` part, a deeper folder, a name that does not end in
`.md`, a name that starts with a dot, a control character, one of `[]|#^\:`,
which break a link to the note. A symlink is never written through, neither
the file nor its folder.

- **No change, no write.** A file that already holds the text is left alone,
  its modification time included.
- **A conflicted copy stops the write.** When the file's folder holds a
  `STEM (conflicted copy …).md` beside `STEM.md`, two versions of the note
  exist and a person has to merge them. The file is skipped, the log line names
  it, and the run exits 1.
- **A write is a rename.** The text goes to `.NAME.md.part` in the same folder,
  which the file sync never copies, and is then renamed over the note. The note
  is replaced only when it still holds what was read. `Topics/` and `Log/` are
  made when they are missing.

## The log line

One line per run, added at the end of `Log/Log YYYY-MM-DD – night.md`, with
the local date and time. The run makes the note when it is missing:

```markdown
---
type: log
created: 2026-12-19
description: "What the wiki's scripts wrote on their own that day."
---

- 03:30 [[Index]], [[Backups]]: written. Source: ravnix-wiki (index, topics).
```

| The run | The line after the time |
| --- | --- |
| wrote files | `[[Index]], [[Backups]]: written. Source: ravnix-wiki (index, topics).` |
| a dry run that would write | ``dry run, would write `Index.md`. Source: ravnix-wiki (index).`` |
| a dry run with nothing to write | `dry run, nothing to write. Source: ravnix-wiki.` |
| skipped a file | `` `Index.md` skipped: a conflicted copy is beside it. `` goes before `Source:` |
| a step failed | `step index failed: REASON.` goes before `Source:` |
| nothing written, skipped or failed | no line, and no commit but for files an earlier run left |

The names in the brackets after `Source: ravnix-wiki` are the steps that ran;
with none, the brackets are left out. An existing note keeps every byte; a
missing newline at its end is added first. When the log note itself has a
conflicted copy, the run writes the line to standard error instead, and exits 1.
A line break in a step's reason becomes a space.

## The commit

The run ends with a call of `PROGRAM MESSAGE PATH...`, naming each file it
wrote, the log note included, so another session's open changes are never
taken along. The message is `chore(wiki): write N files` (`1 file`), or
`chore(wiki): log a dry run` when a dry run's line is all there is.

Before a file is written, its path goes into `uncommitted` in the state
directory, and the list is cleared only after the commit program exits 0. A run
that was killed, or whose commit failed, therefore leaves its files to the next
run, which commits them even when it has nothing to write itself. A listed file
that is gone by then is left out: the tool deletes no note, so the removal is
someone else's change, and git refuses a whole commit for one path it never
knew. A line in that list that is not an allowed path is dropped with a warning.

The paths are whole ones, `DIR/Index.md`, in the list too. `vault-commit` knows
its vault by itself and refuses a path outside it, and a run commits only its
own vault's lines and keeps those of another vault, so a run in a copy of the
vault cannot commit the same names in the real one. `DIR` is compared as it is
written, without its `.` and `..`: name the vault by the same path as
`ravnix.link.vault`, not through a symlink. It takes at most 256 paths; the run hands
over at most 200 at a time, and makes more than one commit when it has more.

A vault whose commits are signed may have a locked key at night. `vault-commit`
then queues the commit and exits 0, and that counts as done here.

## One run at a time

The run holds `lock` in the state directory (`flock`). A second run waits up to
60 seconds and then exits 75. The lock ends with the process, so a killed run
leaves none behind. It keeps two runs of this tool apart, not other programs
that write into the vault: for those, see "what it may write".

## Exit status

| Status | Means |
| --- | --- |
| 0 | done, or nothing to do |
| 1 | a step failed, a file was skipped, or the commit failed; what could be written is written |
| 64 | bad usage, an unknown step included |
| 75 | another run holds the lock |
| 78 | `--vault` is no vault |

Every failure is one line on standard error, starting with `ravnix-wiki: `. What
the commit program prints goes there too, as it is.
A run that does something prints the log line, without the leading `- `, on
standard output, which the unit's journal keeps. One that adds no line but
commits files prints `committed N files`, and one with nothing to do prints
`nothing to write`.

## Adding a step

A step is a name and a procedure in the list `STEPS` (`steps.odin`). It reads
the vault itself and writes only through `put(run, path, text, was)`. `was` is
what `look(run, path)` gave the step before it built the text, or `nil` for a
note that did not exist. When the note is different by then, someone edited it
in between, and `put` fails instead of writing over the edit. A step returns an
empty string, or the reason why it failed; a failed step does not keep the
next one from running. Tests pass their own list of steps to `run`.

## Findings

None yet.
