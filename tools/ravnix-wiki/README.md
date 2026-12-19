# ravnix-wiki

Writes the generated parts of a notes vault, the parts no person and no model
writes by hand. Each part is a *step* of this tool. One run takes a lock, runs
the steps, adds one line to the day's log note and commits what it wrote. A user
timer on the server starts it (`modules/glue/wiki.nix`, `ravnix.wiki.*`).

The steps, in their order:

| Step | Writes |
| --- | --- |
| `index` | `Index.md`: the areas and hubs, one line each with its number of notes |
| `hubs` | a block at the end of each hub: its notes, one line each |

The topic pages and the day's digest come next.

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
| one block in a hub, `AREA/…/NAME/NAME.md`, between its two markers | a step |
| `Log/Log YYYY-MM-DD – night.md` of today | the run itself, never a step |

The list is in the code and no option widens it; which folders are areas, and
which of them are closed, the vault says (below). Any other path is refused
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
- **A hub keeps every byte outside the block.** `put_block` takes the note as
  the step read it, replaces what is between the markers, and writes nothing
  when the text before or after them would differ. It never makes a hub. Without
  markers the block goes to the end, after one empty line. A note with one
  marker alone, with more than one pair, or with the end before the begin is
  refused. So is one with a line between the markers that is neither empty nor
  starts with `>`, since this tool did not write it, and an Excalidraw drawing
  (`excalidraw-plugin:` in its frontmatter). A marker is a whole line from its
  first character on, in a code block too: show an example indented.
- **A write is a rename.** The text goes to `.NAME.md.part` in the same folder,
  which the file sync never copies, and is then renamed over the note. The note
  is replaced only when it still holds what was read. `Topics/` and `Log/` are
  made when they are missing. Between the last look at the note and the rename
  are microseconds in which an edit would be lost; nothing on Linux closes that.

## What the vault says

`.ravnix-wiki.json` at the vault's root. Without it, with an unknown key, or
with a value of the wrong kind, both steps fail and write nothing.

```json
{
  "areas": ["Garden", "Kitchen", "Private"],
  "closed": ["Private/Diary"],
  "counted": [
    { "type": "recipe", "one": "recipe", "many": "recipes" }
  ]
}
```

| Key | Is |
| --- | --- |
| `areas` | the folders at the root that hold the notes, in the order of `Index.md`; at least one, each one folder name, not `Topics` or `Log` |
| `closed` | folders below an area where nobody but their owner writes: the folder is no hub, and the hub above it lists its notes; may be empty. One that does not exist, or is a link or a file, makes both steps fail, because a renamed folder would be open |
| `counted` | the types of note that are counted instead of listed, with the words for one and for many; may be empty |

## Which notes, which hubs

**A note** is a `.md` file below an area. These are left out everywhere, in the
lines and in every number:

- what is in a folder named `archive` or one whose name starts with a dot
- a file whose name starts with a dot, or that is a conflicted copy
- a symlink, to a file or to a folder
- a note with `status: superseded`
- a note without a `description`, or with an empty one

`description`, `status` and `type` are read from the frontmatter: the lines
between a first line `---` and the next line `---`, at the start of a line, the
value on the same line. Double quotes (with `\"` and `\\`), single quotes (with
`''`) and no quotes are read as YAML reads them. A `description` in another form
(`|`, `>`, a quote that does not close), or one that holds `<!--`, `-->`, `%%` or
a control character, counts as missing, with a warning that names the note.

An area, a folder or a note that cannot be read makes both steps fail: every
number above it would be wrong.

**A folder note** is the note with its folder's own name, `NAME/NAME.md`.

**A part** is a note whose name starts with `NAME – ` (a spaced en dash), where
`NAME/NAME.md` is a folder note in one of the folders above it, the area itself
not counted. A part of a part counts once, for the topmost such folder note. A
folder note that is itself a part is a part, never a hub.

**A hub** is the folder note of an area, or a folder note that is not a part, not
closed and has at least one note in its reach that is neither a part nor itself.
The reach of a hub is every note below its folder that no deeper hub has in its
reach. A folder without a folder note, or whose folder note is left out, is
passed through: its notes belong to the hub above. A folder note that is no hub
is a plain note of the hub above it.

An area whose own folder note is missing or left out has no hub. `index` then
writes its heading and the hubs below it, and the steps warn about the notes that
belong to no hub.

**The number of a hub** is every note below its folder: listed ones, parts,
counted ones, and the deeper hubs with all of theirs. The hub itself is not in
its own number.

## `Index.md`

```markdown
---
description: "Every area and hub of the wiki, with its number of notes. A hub lists its own notes."
generated: ravnix-wiki
---

# Index

One line per area and hub. The notes of a hub are in the block at the end of its page. `ravnix-wiki` writes this page: change a note's `description`, not a line here.

## Garden

- [[Garden]] (14 notes): What grows, where and when.
  - [[Tools]] (1 note): The tools and their care.

## Kitchen

- [[Kitchen]] (17 notes): Recipes and supplies.
  - [[Baking]] (16 notes): Doughs, ovens and times.
```

An `Index.md` without `generated: ravnix-wiki` in its frontmatter is someone
else's: the step fails and leaves it. A hub below another hub is indented by two
more spaces. The order is the one of
the folders' paths, compared part by part.

## The block of a hub

The one of `Kitchen/Baking/Baking.md`:

```markdown
<!-- wiki-notes:begin -->

> [!abstract]- Notes (16)
>
> - [[Bread]]: Why the dough rests twice.
> - [[Ovens]] (1 note): What each oven does badly.
> - [[Sourdough]] (3 parts): How to start one and keep it alive.
> - 4 parts of this note, named `Baking – …`
> - 5 recipes, notes with `type: recipe`
>
> *Written by `ravnix-wiki` from each note's `description`.*

<!-- wiki-notes:end -->
```

The callout is closed at first in Obsidian, so a hub reads as before; an agent
reads the lines as text. The lines are the notes of the hub's reach and the hubs
directly below it, all in one order, then the parts of the hub's own folder note,
then each counted type in the order of `counted`. A line whose number would be 0
is left out, and so is a bracket `(0 parts)`. The number after `Notes` is the
number of the hub. With nothing in its reach, an area's block has the heading and
the last line only.

A folder note that has the markers and is no hub any more gets the two markers
with nothing but one empty line between them. A closed folder's note is never
written, not even then.

Names are ordered without regard to ASCII case, then by their bytes. A name that
two notes of the vault share would make a link ambiguous; that is for the vault's
own check, not for this tool.

A hub is committed as a file. An edit someone made in it and has not committed
yet goes in under this tool's message; it is kept, not lost.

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
wrote, the log note included, so another session's open changes in other files
are never taken along. The message is `chore(wiki): write N files` (`1 file`), or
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
in between, and `put` fails instead of writing over the edit. A block in a hub
goes through `put_block(run, path, block, was)`, under the same rule. A step
returns an empty string, or the reason why it failed; a failed step does not keep
the next one from running. Tests pass their own list of steps to `run`.

## Findings

- **Guessing what is code costs text.** The first version ignored markers in
  fenced code blocks. A fence that opens on a list item's line turned code and
  text around for the rest of the note: an example was overwritten, and a block
  was written twice. Markers now count wherever they stand, and only what this
  tool writes is replaced.
- **A folder note with only hubs below it is no hub.** Its folder has notes,
  but none in its own reach. It is a plain note of the hub above, and the hubs
  below it move up with it.
- **Some file names cannot be linked.** A name with `[`, `]`, `|`, `#`, `^`,
  `:`, a backslash or a control character breaks the link, and a line feed
  could even write a marker line; `<!--`, `-->` and `%%` would hide the rest of
  the block. Such a note is left out with a warning.
- **`os.process_wait` made the bench count vary.** It reads
  `/proc/PID/stat` for times nobody uses, so a process id with one more digit
  cost 16 instructions, and the bench stopped with "not deterministic".
  `wait_for_exit` in `commit.odin` waits without that file.
