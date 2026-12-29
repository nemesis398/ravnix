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
| `topics` | `Topics/NAME.md` for each subject the vault names: the notes near it in meaning ([The topic pages](#the-topic-pages)) |
| `check` | writes nothing: warns of what stays wrong, a red vault and failing embeddings ([The step check](#the-step-check)) |
| `leftovers` | writes no note: commits the files that nobody committed, and lists in the log which notes changed without a line there ([The step leftovers](#the-step-leftovers)) |

Two more steps run only when they are named, so the nightly run leaves them out:

| Step | Does |
| --- | --- |
| `digest` | writes the digest of the day through a model and posts it to Matrix |
| `digest-waiting` | posts a digest that could not go out, and does nothing when none waits |

Two commands are no steps: `refresh` keeps a search index of the vault up to date
and `search` asks it ([The search](#the-search)).

```
ravnix-wiki --vault DIR [--state DIR] [--commit PROGRAM] [--digest FILE] [--search FILE] [--leftovers FILE] run [--dry-run] [STEP...]
ravnix-wiki --vault DIR --search FILE refresh [--index-only]
ravnix-wiki --vault DIR --search FILE search [-n NUMBER] [-c COLLECTION]... [--json] [--] QUESTION...
ravnix-wiki --vault DIR steps
ravnix-wiki --help
```

| Argument | Is |
| --- | --- |
| `--vault DIR` | the vault; it must hold a directory `.obsidian`, so an empty or unmounted copy is never written to |
| `--state DIR` | the lock and the list of uncommitted files; default `$XDG_STATE_HOME/ravnix-wiki`, else `~/.local/state/ravnix-wiki` |
| `--commit PROGRAM` | what commits, called as `PROGRAM MESSAGE PATH...`; default `vault-commit` from `PATH` |
| `--digest FILE` | the configuration of the two digest steps (below); without it they fail |
| `--search FILE` | the configuration of `refresh` and `search` (below); without it they fail, and so does `topics` once the vault names a subject. The step `check` does nothing without it |
| `--leftovers FILE` | the configuration of the step `leftovers` (below); without it the run leaves that step out, and its log line does not name it |
| `--index-only` | `refresh` updates the index and does nothing after it ([below](#refresh---index-only)) |
| `--dry-run` | the steps run and nothing they would write is written; only the log line is |
| `STEP...` | only these steps, in the tool's own order; without a name, all but the two digest steps |

`steps` prints the names, one per line.

## What it may write

| Path in the vault | Who |
| --- | --- |
| `Index.md` | a step |
| `Topics/NAME.md`, directly in that folder | a step |
| one block in a hub, `AREA/…/NAME/NAME.md`, between its two markers | a step |
| `Log/Log YYYY-MM-DD – night.md` of today | the run itself, and the step `leftovers` for its list; no other step |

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
with a value of the wrong kind, the three steps fail and write nothing. What is
wrong in `topics` alone stops only the step `topics`.

```json
{
  "areas": ["Garden", "Kitchen", "Private"],
  "closed": ["Private/Diary"],
  "counted": [
    { "type": "recipe", "one": "recipe", "many": "recipes" }
  ],
  "listed": ["Ideas"],
  "topics": [
    {
      "name": "Tools",
      "sentence": "What one works with in the garden and the kitchen, and its care.",
      "also": ["Bread"],
      "not": ["Rake"]
    }
  ]
}
```

| Key | Is |
| --- | --- |
| `areas` | the folders at the root that hold the notes, in the order of `Index.md`; at least one, each one folder name, not `Topics`, `Log`, `archive` or `reports` |
| `closed` | folders below an area where nobody but their owner writes: the folder is no hub, and the hub above it lists its notes; may be empty. One that does not exist, or is a link or a file, makes the steps fail, because a renamed folder would be open |
| `counted` | the types of note that are counted instead of listed, with the words for one and for many; may be empty |
| `listed` | root folders that are no areas but have a line in `Index.md`, below; each one folder name, not an area, `Topics` or `Log`, no name twice; may be empty or missing |
| `topics` | the subjects with a page of their own, below; may be missing |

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

An area, a folder or a note that cannot be read makes the three steps fail: every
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

A folder in `listed` gets one line under a heading of its own, `## Other folders`,
after the last area: `- [[Ideas]] (3 notes): Loose thoughts.` It is counted as
an area's folder is: the notes at any depth, without those in an `archive` folder
and without those that have no description, and the folder's own note is not one
of them. It is no area: no block is written into its folder note, and its notes
are on no topic page. A listed folder that does not exist, or is a link or a file,
makes the steps that read the notes fail, as for an area. One without a usable
folder note (`NAME/NAME.md` with a description) has no line and gives a warning,
which the night's run also writes into the log note.
Without `listed`, or with an empty list, there is no such heading and `Index.md`
is as it was. A version of the tool from before this key refuses a configuration that has
it, so add the key after the update, and take it out before you go back.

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

## The topic pages

A page for a subject whose notes lie in several areas, found by what they say and
not by a word they share. A person names the subjects; the tool adds none.

```markdown
---
description: "The notes about Tools, from every area."
generated: ravnix-wiki
---

# Tools

<!-- wiki-notes:begin -->

> [!abstract] Notes (2)
>
> **Garden**
>
> - [[Spade]]: For holes.
>
> **Kitchen**
>
> - [[Bread]]: Why the dough rests twice.
>
> *Written by `ravnix-wiki`: the notes near this subject in meaning, and the ones `.ravnix-wiki.json` names.*

<!-- wiki-notes:end -->
```

The block follows the rules of a hub's: what a person writes around it stays, the
heading and the description included. A page without `generated: ravnix-wiki` in
its frontmatter is someone else's, and the step fails and leaves it. A subject that
is taken out of the configuration leaves its page behind, and nobody maintains it
then. The step warns about each such page, on standard error and in the night's log
note, each night, also when the vault names no subject at all and without `--search`:

```
Warning: the topic page `Topics/Rope.md` has no subject in `.ravnix-wiki.json` any more.
```

A page counts when it has `generated: ravnix-wiki` in its frontmatter and its name is
no subject's; other notes, conflicted copies and what is no file are left alone. The
step deletes nothing: delete the page by hand, in Obsidian or with `ravnix-link obsidian
delete`. A `Topics` that is no folder, or a page that cannot be read, fails the step.

| Key | Is |
| --- | --- |
| `name` | the name of the page, and of the subject |
| `sentence` | what the subject is, one plain line for the embedding server; it stands nowhere on the page. It decides much: one that names things ("such as Uptime Kuma and Beszel") finds better than a general one |
| `also` | the names of notes that are listed whatever they say; may be missing |
| `not` | the names of notes that are never listed; may be missing |

Look at a new page once, and correct it with the two lists. A name in them that no
note has any more is a warning, on standard error and in the night's log note, each
night until someone corrects it: Obsidian renames a note in the notes and not in
this file. A note that is superseded or lost its description counts as gone.

**What is near.** The embedding server, the one of [the search](#the-search), gives
a vector for each subject and for each note outside the closed folders, the listed ones and the `reports` folders. A note is
sent as its name, its description and the first 500 characters of its text, without
`%%` remarks, where both marks are there, and without this tool's block; a subject as a line that names the task,
then `NAME: SENTENCE`. The similarity of the two, less the average of all notes to
that subject, must be 0.19, or 0.13 when a word in the note's name or description
begins with the subject's name (less the `s` of a plural). An area's own note is
about everything there and is never listed, unless `also` names it. A note in a folder named
`reports`, at any depth, is on no page, not even when `also` names it: a report tells
what a piece of work did, and no subject is about it. It stays in the numbers of the hubs
and in `counted`, like any other note.

The two limits were measured with Qwen3 Embedding 0.6B on one vault of about 630
notes, with ten subjects. Another model needs its own. No model writes on the page.

The notes are sent anew each night, 32 in a request; 630 take 15 seconds. When the
server cannot be reached within a second, answers with an error, does not give a
vector for each text, or needs more than five minutes in all, the step fails at
once and the pages stay as they are until the next night.

## The step `check`

`refresh` tells a red vault and failing embeddings when they start. The night's run
tells what still stands, in the log note, where the digest reads it. It needs `--search`
and does nothing without it. It writes no note, and runs last, so what the other steps
wrote is checked too. It runs the vault's check once (`check` in [the configuration of
the search](#the-configuration-of-the-search)) and reads `embed-failing` in the state
directory ([`refresh`](#refresh)). Each is one warning, on standard error and in the log
note, and no failure:

```
Warning: the vault's check found 2 errors, the first: `ERROR  Plan Gamma has a stale progress`.
Warning: the embeddings have failed in 12 runs since 2026-12-19 10:00: `qmd embed: no`.
```

A red check with one error says `found 1 error`; one that is red without a line
`ERROR` says `the vault's check is red: ` and its `SUMMARY` line. The quoted line is a
code span of at most 300 bytes without square brackets, so the log note gets no link,
tag or comment from it. It can hold the names and words of notes, and from the log note
they reach the search index and the digest's model. A check that did not work (it did not
start, took longer than two minutes, or failed without a `SUMMARY` line) fails the step
with the reason, as for `refresh`.

## The step `leftovers`

Programs that may write into the vault but have no access to git leave notes that
nobody commits. This step, the last of the night, commits them and says which notes
changed without a line in the log. It is off without `--leftovers`
(`ravnix.wiki.leftovers.enable`), and needs git, with the repository at the vault's
top. Without git, or in a vault that is no repository, the step fails with
the reason in the log line, and the other steps and their commit go on.

**It commits** each file that `git status` shows as changed or new when all of this
holds. The message is `chore(wiki): notes without a commit`, and the commit goes
through the same program, with the same limits, as [the run's own](#the-commit).

- It is a note, a canvas, a base, a picture (`png`, `jpg`, `jpeg`, `webp`, `svg`,
  `gif`, `avif`, `bmp`) or a `pdf`. Sound and film are left out: git would keep every
  version for good.
- Nobody touched it for `hours`, by its modification time. Right before the commit
  the step looks again and leaves out a file that is different by then. One with a time
  in the future waits until that time has passed.
- No part of its path starts with a dot, it is no symlink, and git does not ignore it.
- It is no conflicted copy of the file sync, and git has no open merge conflict in it.
- The run itself did not write it: that goes into the run's own commit.
- It has at most 20 MiB, so that one big PDF cannot block a push.
- Nobody took it out of git (`git rm --cached`) without a commit since: one here would
  undo that.
- Nobody staged a version of it and changed it since (`MM` or `AM` in `git status -s`): a
  commit would replace the staged version, which may be nowhere else.

A deletion, a conflicted copy, a bigger file and one staged in another version are never
committed, only listed. One file that git refuses fails the whole call, so such a file is
left out with a warning: one whose name holds a control character or is no UTF-8, one that
cannot be opened for reading, and one behind a symlink in the place of a folder. A tracked
file behind such a symlink counts as deleted, as in `git status`.

**When the commit program refuses a call** all the same, for a filter that fails or a
hook that rejects one note, the step tries both halves of its files on their own, and so
on down to the files that are refused alone. Each of those is left out with a warning
that names it, and the rest is committed:

```
Warning: `Kitchen/Rye.md` is left out of the commit: vault-commit exited with status 1, and what git staged of it stays staged.
```

One such file among 200 takes 17 calls. After 32 calls for one batch of at most 200
files, the rest waits for the next night, and the step fails with their number. It also
fails when files were refused and none at all went through, since then the cause is
hardly the files. After a call that does not finish or cannot start it makes no other.

`vault-commit` stages the files first and leaves them staged when git refuses the commit.
The step does not undo that, since it cannot do so without a race against others who
stage something, and writes nothing in git itself. The next night finds such a file
again, and commits it once nothing refuses it. No other commit of `vault-commit` takes it
along, because each names its files, but a `git commit` by hand without paths does. When
someone changes the file first, it counts as staged by hand from then on.

**It lists** the notes that changed since the last night, in a commit since then or in its
own, and that no log note links. All writers' log notes count, from the day of the last
night on and `hours` earlier, by a link to the note's name or path; lines of this tool do
not. Then come, each when it is new, the conflicted copies, the files staged by hand, the
refused files, the files that are too big, the deletions that no commit has, and the
deletions that a commit made since the last night, whether the log names them or not:

```markdown
- 03:30 [[Bread]]: changed, and no log line names it. Source: ravnix-wiki (leftovers).
- 03:30 and 4 more. Source: ravnix-wiki (leftovers).
- 03:30 `Kitchen/Spelt.md`: staged by hand and changed since, so left out of the commit. Source: ravnix-wiki (leftovers).
- 03:30 `Kitchen/Fig.md`: its commit was refused, and what git staged of it stays staged. Source: ravnix-wiki (leftovers).
- 03:30 `Files/Scan.pdf`: left out of the commit, its 31.4 MiB are more than 20. Source: ravnix-wiki (leftovers).
- 03:30 `Kitchen/Rye.md`: deleted, and no commit says so. Source: ravnix-wiki (leftovers).
- 03:30 `Kitchen/Oats.md`: deleted in a commit since the last night. Source: ravnix-wiki (leftovers).
- 03:30 and 6 more, deleted in a commit. Source: ravnix-wiki (leftovers).
```

Each of the seven kinds has a limit of its own: 30 lines, and then one that counts the
rest, with the kind behind the number for all but the changed notes. So a folder of notes
that a commit deleted hides no conflicted copy.

The changed notes leave out `Index.md`, `Topics/`, `Log/`, the folders in `unlisted`,
notes with `generated:` in their frontmatter, and notes in which only a generated block
changed: the lines from `<!-- NAME:begin -->` to `<!-- NAME:end -->`, whatever the name,
and empty lines. The deletions leave out what programs clean up themselves: `Topics/`, the
folders in `unlisted`, and notes that had `generated:` in their last version. A deletion
in `Log/` is listed.

**A move in a commit is no loss.** Its new path is a change like any other, and the old
one gives no line. It is a move when git finds the two at least 80% alike, or when one
lost file and one new file, and no other lost or new one, have the same name. Git's own
limit is 50%, and there two short notes from one template pass for each other, so the
loss of one would not be told. What moves into a folder whose name starts with a dot
counts as deleted.

`leftovers-from` in the state directory holds the time of the last run, the commit it saw,
and a mark for each thing it told or only counted, so a second run in the same night, and
a commit that waits in the queue, tell nothing twice. Without that file, or with one that
cannot be used, the last night ended 24 hours ago. The file is written after the list, so
a list that cannot be written comes again. When the step failed to commit, it keeps the
old time, so the next night still knows the log lines of the files that waited, but for at
most 7 days: with a failure in every night, an old log line would otherwise answer for
each later change. A file that waits keeps its mark, also while it is too young for the
commit. A dry run prints what it would commit and log, and keeps the file as it is.

| Key | Is |
| --- | --- |
| `hours` (6) | how long a file must have been left alone, 1 to 720 |
| `unlisted` | folders, as paths in the vault, whose notes are committed and listed neither as changed nor as deleted; may be missing |
| `git` | optional; the program, for the tests |

## The digest

One message a day, a running text of at most 600 words about what changed in the
vault. It is a script's message and not an agent's: the model gets the log as
data, has no tools, and its answer is checked before anyone sees it.

### What it covers

Every line of the log notes `Log/Log YYYY-MM-DD – WRITER.md`, whoever the writer,
that is from the seven days before the digest's end and that no digest has told
yet. Work after the evening's digest is therefore in the next one, and so is a line
that reaches the log late with an earlier time: a laptop syncs the next day, or an
agent writes its lines after the work. Older lines are dropped.

The first digest ever starts a day before its end. The lines of the seven days
that are there before that start count as told, and one that comes later does not.

A line is known by its writer, its moment and its text, so a line that someone
edits after it was told is told again. A line that is gone from the log is
forgotten, and told again if it comes back.

A line is `- HH:MM TEXT`, with the lines below it that start with a blank. Its
moment is the day in the file's name and the time in the line, compared as text:
from seven days before the end on, and before the end. What this tool wrote itself
does not count (`Source: ravnix-wiki` in the line), but for its trouble: a line that
also holds a warning (`Warning: `), a failed step (`step NAME failed: `) or a skipped
file (`skipped: a conflicted copy is beside it.`) is news, and counts. The
prompt asks the model to tell each such line in one plain sentence, in words about the
vault and not about the script. Frontmatter, other text, a
conflicted copy and a symlink are passed over. A log note of the seven days that
cannot be read fails the step.

**No line, no message:** the model is not asked, nothing is posted, and the next
digest starts where this one ended.

The model gets at most 200,000 bytes of lines. When there are more, the oldest are
left out, the request says how many, and they count as told. A newest line that is
too long alone is cut.

### The request

A `POST` of the Messages API to `url`, in curl's configuration file on standard
input, as `ravnix-notify` does it, so the key is on no command line and in no
file. curl follows no redirect, and `anthropic-version` is `2026-10-21`.
Anthropic's API and a llama.cpp server (`/v1/messages`) both take it.

`system` is `digest-prompt.md`, built into the program. The one message holds the
lines, sorted by writer and time, between `<log>` and `</log>`. Before them it
names START and the end of this digest. START is the end of the last one, at most
seven days back, and for the first digest it is a day back. With older lines among
them, it adds one sentence: `The lines from before START came in late.` A `</log>`
inside a line is broken up, so no line can end the data. `max_tokens` is 4000.
`thinking` (`{"type": …}`) and `output_config` (`{"effort": …}`) are sent only when
the configuration names them.

### The check of the answer

The answer is used when all of this holds:

- HTTP 200, and JSON with `stop_reason` `end_turn` and at least one `text` block;
  blocks of another type are passed over
- 1 to 600 words, counted between blanks, and at most 16 KiB. The prompt lets the
  length follow the day and aims at 400 at most, because the model overshoots
- no link: no `[[`, `]]`, `](`, `://`, `www.`, and no host with a
  path. That is letters or digits, a dot, a part that starts with a letter, a port
  or none, and then a `/`, as in `evil.example/x`. A path like
  `modules/glue/wiki.nix` is fine, since its slash comes first. A domain without a
  path is fine too, because the digest may name a service
- no backslash, because `ravnix-notify` resolves escapes and one could hide a link
- no `@room`, which would call everyone in the room
- no rule: no line that is only `-`, `*` or `_`, three times or more, with or
  without blanks between
- no heading, list, quote or table: no line starts with `#`, `>`, `|`, `- `, `* `,
  `+ `, or with digits and `. ` or `) `
- no note name: none of the names that the lines link (`[[NAME]]`, without a
  `#…` or `|…`) and that cannot be ordinary words, which are the names with ` – `
  and the ones that start with a date and go on after it; and no `.md` at the end of
  a word. A date alone counts as no name: the prompt asks for dates in that form.
  Neither does a long title, which may be just what the text is about

An em dash is not refused but becomes a comma. A refused answer, and an API that
cannot be reached or answers with an error, is tried once more after `retryMs`; a
refusal's reason goes into the second request. After the second failure the
message is one sentence, and the step fails with the reason, so the night's log
note has it:

> The notes vault had 57 changes since 2026-12-18 21:00, but the text about them could not be written.

The same goes for an item that Bitwarden does not have, or whose password is no
usable key.

When the sentence cannot go out either (`notify` exits 75), it depends on why there
is only a sentence:

- The model answered both times, and both answers were refused. Then the sentence
  is final. It waits as the text, and the model is not asked again for these lines,
  since every hour would cost two more answers. The step fails this once, so the
  log note has the reason; the later run that posts the sentence is a success.
- At least one try brought no answer (curl failed, an HTTP error), or there was no
  key. Then the digest waits without the sentence, and the next try asks again.

### Where it goes

`notify --topic TOPIC -`, with a first line `**Notes, YYYY-MM-DD**`, an empty line
and the text on standard input. The program has the room and the bot's token. The
run then says `digest of YYYY-MM-DD posted, N words` on standard output.

### When it has to wait

The key and the bot's token are in Bitwarden, which may be locked. The tool never
asks for the password: when `rbw unlocked` fails, the digest waits. It also waits
when `notify` exits 75. Waiting is no failure: the step says so on standard output
and the run exits 0. `digest-waiting` tries again; the module starts it every hour.

When `notify` fails in another way, or rbw cannot be started or hangs, the step
fails, and the next evening's digest covers these lines too. The same goes for
every failure of `digest-waiting`, a broken configuration and an unreadable log
note too: it removes the digest that waits, or each hour would fail the same way.
Only a final sentence, as above, stays after a failure.

When the homeserver takes the message but its answer is lost, `notify` exits 75 as
well, because it cannot know. The same digest is then posted again an hour later,
and every hour until an answer comes through.

Two files in the state directory, mode 0600, hold where it stands:

| File | Holds |
| --- | --- |
| `digest-from` | the end of the last digest, `YYYY-MM-DD HH:MM`, and then one mark on a line for each told line of the seven days before it |
| `digest-waiting` | the end of the digest that waits, and nothing else when it has no text yet. With one: the end, the marks of the lines the text covers, an empty line, and the text, so that a Matrix server that is down costs no second request |

A mark is the FNV-64a hash, 16 hex digits, of the writer, the moment and the text
of a line with a zero byte between them. What this tool wrote itself gets none. A
digest that waits without a text reads the log anew. One with a text does not, so a
line that arrives in between is not marked, and the next digest tells it.

A `digest` run replaces a digest that still waits by one that covers both. A file
that does not read like this, or holds a time in the future, counts as missing,
with a warning. The first digest writes where it starts, and the marks of the lines
before that, into `digest-from` before it asks for anything, so one that waits or
fails after that loses no line. One that fails earlier, because the configuration or
the log cannot be read, leaves nothing, and the next one is the first again.

`digest-from` changes right after `notify` exits 0. When the run is killed between
the two, or while `notify` sends, the next digest covers these lines once more.
Killed at any other moment, it repeats and loses nothing.

With `--dry-run` the model is asked, the checks run, and the message goes to
standard output with its number of words. Nothing is posted, neither file changes,
and a run of digest steps alone adds no line to the log note.

### The configuration

A JSON file, written by `modules/glue/wiki.nix`. An unknown key, a missing one or a
value of the wrong kind makes the step fail, and the message names the key.

```json
{
  "url": "https://api.anthropic.com/v1/messages",
  "model": "claude-sonnet-5-5",
  "keyItem": "Anthropic - API key (ravnix-wiki)",
  "thinking": "between_tools",
  "effort": "low",
  "topic": "services",
  "notify": "/nix/store/...-ravnix-notify/bin/ravnix-notify",
  "rbw": "/nix/store/...-rbw/bin/rbw"
}
```

| Key | Is |
| --- | --- |
| `url` | the whole address of the Messages API, `http` or `https` |
| `model` | the model's name there |
| `keyItem` | the Bitwarden item whose password is the key, sent as `x-api-key`; `null` for a server without one, and then rbw is not asked for it. The tool does not refuse a key for an `http` address, which would carry it in clear text; the module does |
| `thinking` | the `type` of `thinking`, or `null` to leave it out. Claude Sonnet 5.5 refuses `disabled` and takes `between_tools` for "do not think first"; other models refuse that one |
| `effort` | the `effort` of `output_config`, or `null` to leave it out |
| `topic` | the topic of `ravnix-notify` |
| `notify`, `rbw` | the programs; `ravnix.wiki.digest.poster` puts another one in the place of `ravnix-notify` |
| `curl`, `timeoutSecs` (120), `retryMs` (30000), `rbwTimeoutMs` (30000) | optional; the tests set them |

So a move to another model or room is a change here and not in the code.

## The search

The index is qmd's (`packages/qmd`), in its own places: `~/.config/qmd/index.yml`
and `~/.cache/qmd/index.sqlite`. It can be deleted at any time; the next `refresh`
makes it again, at about ten passages a second.

### `refresh`

A timer starts it every minute. One after the other:

1. It writes qmd's `index.yml` when what it would write has changed. A file that
   indexes another directory is not from this tool: it is left alone, and the run
   fails. What somebody added with `qmd context add` is taken over into the new file:
   the text for everything (`global_context`) and those of each collection
   (`context`). A line on standard error names them. The texts of a collection that is
   gone are dropped, and the line names that collection. When texts were taken over,
   `qmd context list` loads the new file once. If qmd fails, and loads the file without
   the texts, somebody wrote one in a form that qmd cannot read: then they are dropped, the
   file with them is kept as `qmd-config-refused` in the state directory, and the line says
   so and why. If qmd fails for another reason (it does not start, its database is locked),
   the texts stay, the run fails, and the next one tries again. A run killed while it
   tries the file without them can leave them in `qmd-config-refused` alone.
2. `qmd update` reads the notes, and `qmd embed` gets an embedding for each new
   passage from the server at `embed`. That server gets the notes' text.
3. When something changed, the step `index` runs as a run of its own, with its lock,
   log line and commit. `hubs` never does, since it writes into notes.
4. Then the vault's own check runs. When it is red, its lines that start with
   `ERROR` or `SUMMARY` go to standard error, once, unless the step `index` keeps
   failing: then the check runs again in every run, and is told again.

Without a change it prints nothing. It exits 1 when `qmd update` fails, when the
step `index` fails, or when the check did not work.

Embeddings that fail are no failure of the run: the keyword search has the notes
already, and `qmd embed` tries again a minute later. The first run without them prints
the reason and writes the file `embed-failing` in the state directory. The runs after
it only raise its number, and the first good one prints that number and the moment and
removes the file. There are two kinds of failure: `qmd embed` fails, or it leaves
passages out. When one follows the other, its reason is printed and kept, and moment
and number go on. A `qmd embed` that finds another one at work, somebody's own perhaps,
exits 0 without asking the server: such a run is neither a failure nor the end of one,
and says nothing. The file has three lines:

```
2026-12-19 10:00
12
qmd embed exited with status 1: error: Remote model request failed
```

A red check is no failure of the refresh: it says that somebody's note is wrong. The
check did not work when it did not start, took longer than two minutes, or failed
without a `SUMMARY` line.

qmd tells of a change once. So the mark `refresh-owed` in the state directory stays
until steps 3 and 4 went well, and every run does them again while it is there: after
a busy lock, after a kill, and as long as the check does not work. The log note gets a line
only when `Index.md` was written. It is indexed too, and a line about a failure would
be the change that starts the next run, every minute.

### `refresh --index-only`

For a host that searches a vault and must not write into it: a second machine with a
synced copy, or one that only reads. Steps 1 and 2 above run as described, with the
same exit status and the same note about failing embeddings. Steps 3 and 4 do not: no
step `index`, no commit and no check, so nothing in the vault changes.

The mark `refresh-owed` is still set while a run works and stays after one that ends
early. The next good run removes it, although nothing came after the change. So do not
use one state directory for runs with and without the flag: a run with it would drop
what a run without it still owes.

### The collections

| Collection | Holds |
| --- | --- |
| `wiki` | the areas of `.ravnix-wiki.json` and the folders in `also` |
| `archive` | every folder named `archive` in those and in `records` |
| `reports` | every folder named `reports` in those and in `records` |
| `log` | `Log/` |
| `records` | the folders in `records`; without any, there is no such collection |
| `raw` | the conversations that `ravnix-raw` keeps, outside the vault; only with `raw` set. Its paths start below that directory |

`search` asks `wiki` alone unless `-c` names others. A note in an `archive` folder is
in `archive` alone, and one in a `reports` folder in `reports` alone; where one of these
folders lies in the other, `archive` has the note. A report tells what a piece of work
did and repeats the notes it changed, so dozens of them would crowd those notes out of
the answers. Drawings (`*.excalidraw.md`) and conflicted copies are in none.
Folders decide, and not the frontmatter, because qmd filters only by a `qmd.metadata`
block of its own. So a note with `status: superseded` outside an `archive` folder is
found like any other.

### `search`

It prints the paths of the notes found, the best first, one per line, at most
`-n` (default 10, at most 20). `--json` prints what qmd does, with scores and the passages. It
finds notes by the meaning of the question and by keywords:

- A question of at most six words is searched as keywords too, all of them, because it
  may be a name. Names are found badly by meaning. A note whose name is the question
  comes first, without regard to case (not with `--json`).
- In a longer question only the words with a digit are keywords: `host7`, `VLAN40`.

It does not use qmd's reranker, which took 96 seconds for a question on eight CPU
cores, nor its query expansion, whose model says the question again in other words
instead of guessing at the answer. The model below does that, and qmd does not expand
a question that comes in lines of its own, so there is never a second step.

### The model

With `modelUrl` and `model` set, a chat model first writes two sentences that a note
might hold if it answered the question. qmd gets them as a line `hyde:` before the
question's own lines. This finds notes that share no word with the question. qmd
gives twice the weight to one list of notes: the one from the keywords when they find
any, and else the one from its first line, the model's text. `guess.odin` has the
prompt.

The server is llama.cpp's in router mode. It holds several models, and a request for
one that is not loaded can push out the one that is, which some job may be using. So
the search looks at the router's list first:

| The router says | The search |
| --- | --- |
| the model is loaded | asks it, with `autoload=false`, so that the router refuses if another has taken the card since |
| another model is loaded or loading | goes without it |
| the model is loading | goes without it |
| the model sleeps | asks it, which wakes it, and goes without it when that takes too long |
| no model is loaded, or the others sleep | has the model loaded for the next search, and goes without it |

The whole step takes five seconds at most, and one when the server is off. A search
goes on without the model whatever happens to it. A model that is loaded counts as in
use even when nobody asks it, because the list does not tell. Give the others
`sleep-idle-seconds` in the router's presets: a sleeping model holds no memory, and
the search may then have its own loaded.

One gap is left. A job that unloads one model before it asks for the next leaves the
card free for a moment, and a search in that moment has its own model loaded. The job's
next request then waits for the router to make room again. A job that names its next
model without unloading the last leaves no such gap.

The router's list also cannot show a program that uses the same card outside the
router, a transcription server for example. The search does not know that it is at work
and asks the model all the same. That costs time, not memory: the two share the card's
cores, both are slower, and a search that takes too long goes without the model. It
holds only as long as that program keeps its memory all the time, so that a model loads
into what is left. One that takes memory only while it works can find it gone.

Every search with a model adds one line to `search-log` in the state directory: the
moment, `model` with its seconds or `plain` with the reason, a tab, and the question
on one line, cut at 500 bytes. A model that cannot start has a reason of its own there.
To count them:

```
cut -f1 ~/.local/state/ravnix-wiki/search-log | cut -d' ' -f3- | sed 's/^model .*/model/' | sort | uniq -c
```

**The file holds questions in clear text**, whoever asked them, an agent as well. They
are there because a question whose search failed is the best test case there is. Only
its owner may read the file (mode 0600), and the first search of a day drops the lines
of the days that are more than 30 days ago. The last ones stay until the next search.
Such a search writes the file anew as `.search-log.part` beside it. When it is killed
meanwhile, that file stays with the questions in it until the next time lines are
dropped. So delete both to be rid of them, `search-log` and `.search-log.part`;
`search-log.lock` is always empty.

### The configuration of the search

A JSON file, written by `modules/glue/wiki.nix`. All keys but the last are needed.

| Key | Is |
| --- | --- |
| `qmd` | the program |
| `check` | the vault's check, a program without arguments that exits 0 when all is well. When something is wrong, it exits with another status and prints one line `ERROR …` for each error and one line `SUMMARY …` at its end |
| `embed` | the base of an OpenAI-compatible API, `#`, and the model's name |
| `rerank`, `expand` | the files of qmd's two other models, or `null`. Only a `qmd query` by hand uses them, and with `null` it downloads its own |
| `also` | folders at the vault's root that are searched beside the areas; not `archive` or `reports`, whose notes would be in no collection |
| `records` | folders at the vault's root that are searched only with `-c records` |
| `raw` | the directory of `ravnix-raw`'s conversations, an absolute path, or `null` |
| `modelUrl`, `model` | the router that has the model, without `/v1`, and the model's name; both `null` search without one |
| `modelTimeoutMs` (5000) | optional; the tests set it |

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
| listed notes for the step `leftovers` | lines of their own, before this one ([above](#the-step-leftovers)) |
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
60 seconds and then exits 75. A `refresh` that waited in vain exits 0 and says so,
since the next one writes the index. The lock ends with the process, so a killed run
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
the next one from running. One with `named` set runs only when the command line
names it. Tests pass their own list of steps to `run`.

## Findings

- **A commit that waits in the queue takes the file as it is then.** `vault-commit` reads
  the files when its turn comes, so a note that someone edits between the step
  `leftovers` and the unlocking of the key goes into the commit as it is at that moment,
  half written or not. The next commit has the rest. **Open in `ravnix-link`:** a tracked
  note that is deleted or renamed in that time goes into the commit as a removal, since
  `vault-commit` takes the removal of a path that is gone and does not know that the file
  was there when the commit was asked for. `leftovers` lists that removal on the next
  night, and does not prevent it.
- **A file that stayed staged waits for a person once it is changed.** After a refused
  commit of the step `leftovers`, the staged version and the changed file look like the
  work of someone who staged a part, so the step names the file once and leaves it. To
  commit it, or `git restore --staged` on it, ends that. The files of a batch that was
  given up after 32 calls stay staged too, without a line of their own.
- **Each refused call stays in `ravnix-link status`** as a failed commit until
  `ravnix-link dismiss`. A file that is refused every night adds up to 9 of them a night,
  so the cause should be mended soon after the warning.
- **A failing filter can stop `git status` itself.** That happens for a tracked file with a
  required filter when it was changed and kept its size: git runs the filter to compare
  the two, and gives up. The step then fails with git's words and commits nothing that night.
- **The modification time is the one of the file's origin.** The file sync sets it, so a
  note written long ago on a computer that was offline counts as old as soon as it
  arrives.
- **qmd embed exits 0 with passages left out.** One passage longer than the
  server's window fails the whole batch of 32, again in every run, and new notes in
  that batch stay without an embedding. Drawings hold such passages and are left out;
  `refresh` reads the output for the rest and names the notes. qmd cuts passages at
  3600 characters, so a server with a window of 4096 tokens refuses hardly any.
- **The same on the first passage of a run** ends qmd embed with "Remote model request
  failed", as a server that is down does, and no note is named.
- **qmd refuses a word after a dash** (`mount -a`) in a question by meaning, with a
  stack trace. `search` takes the dashes away.
- **A line of qmd's `--files` cannot be taken apart.** A context follows the path after
  a comma, and both may hold commas, quotes and line breaks. So `search` always asks qmd
  for `--json`, which took the same time in ten runs of each.
- **qmd rewrites `index.yml` in its own form**, so `refresh` compares what it would
  write with what it wrote last, in `qmd-config` in the state directory. An edit by
  hand stays until the next real change and is then lost, but for the contexts.
- **A folder `reports` at the root is in no collection** when `records` names it: that
  collection leaves it out, and `reports` wants it below another folder. In the areas and
  in `also` the name is refused.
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
