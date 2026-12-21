# ravnix-raw

Keeps the conversations with the agents on this machine, before Claude Code deletes
its transcripts after 30 days: one Markdown file per session, and beside it a JSON
sidecar. What it keeps is small enough to read and to search
(`ravnix-wiki search -c raw`).

```sh
ravnix-raw capture --out DIR [--claude-code DIR] [--antigravity DIR] [--gitleaks PROGRAM]
```

| Source | Read from | Kept in |
| --- | --- | --- |
| Claude Code | `~/.claude/projects/PROJECT/SESSION.jsonl` | `DIR/claude-code/YYYY/MM/YYYY-MM-DD SESSION.md` |
| Antigravity's `agy` | `~/.gemini/antigravity-cli/brain/SESSION/.system_generated/logs/transcript_full.jsonl` | `DIR/antigravity/YYYY/MM/YYYY-MM-DD SESSION.md` |

The day is the one the session started on, in the machine's time zone. A source
directory that is not there is no error.

## What a file holds

- what the user typed, commands included, and what the agent answered;
- one line per tool call, its description or else its most telling argument, cut at
  160 characters;
- the questions of a dialog with the user's answers and notes. In the transcript they
  are tool output, and they are where the user decides.

Left out: thinking, what a tool printed, and what Claude Code files under the user by
itself (skills, hooks, notices, the summary of a compaction). Left out as a whole:
subagents, sessions that a program started (`entrypoint` is `sdk-cli`), and sessions
in which nobody typed anything.

## Secrets

The text goes to gitleaks, whole, in a file that exists only in memory, and the
report comes back through a pipe. What gitleaks names is replaced by `[MASKED]`, and
it reads the result again until it finds nothing. When that does not happen, or
gitleaks fails, the session is not written and the run exits 1. The path in the sidecar
goes through the same scan, and so does one in a message.

- **Only then are long lines cut.** Half a token is no token to gitleaks, so a line
  that was cut before the scan would keep the half.
- **A plain word is masked only where it was found,** since it may be no secret: "the
  password is high" costs one word and not every "high". Anything else goes wherever
  it is in the text, short ones as whole words only.

`rules.toml` adds to gitleaks' own rules what people write in a conversation: a
password in an address (`https://name:password@host`) or before a host, one on a
command line (`sshpass -p`, `mysql -p`), and one that a sentence names, in English and
German (`the password is …`, `Passwort für das WLAN ist …`, `PW: …`). They take too
much rather than too little.

**What it cannot see:** a password without any sign that it is one, such as a bare
word in a line of its own, or a word without a digit late in a sentence ("the password
for the shed is tulip"). So the files are for their owner alone (mode 0600, the
directories 0700), and their directory belongs in no synced folder.

## A rerun

The sidecar holds the size and the time of the source, so a run reads only what
changed. A session that grew is written again under its first name. A source that
holds fewer messages than its note is left, with a message once per state of the
source (see `shortSeenBytes`), and one that is gone keeps its note. The sidecar is written last, so a run that is killed between the two
files writes both again.

| Key of the sidecar | Is |
| --- | --- |
| `source`, `session`, `host` | where the conversation is from |
| `started`, `ended` | the first and the last message |
| `messages`, `masked`, `unreadableLines` | what was found in it; `masked` counts different secrets |
| `sourcePath`, `sourceBytes`, `sourceModified`, `sourceSha256` | the transcript it was made from |
| `noteSha256` | the Markdown file |
| `shortSeenBytes`, `shortSeenModified` | optional: the size and time of a source that held less than the note, when it was reported; a sidecar without them is read as before |

## Exit codes

| Exit | Means |
| --- | --- |
| 0 | every session is kept, or there was nothing new |
| 1 | at least one could not be kept; the others are, and each failure is one line on standard error |
| 64 | bad usage |

## Findings

- **The transcripts have no documented form.** Both were read from real files
  (Claude Code 2.1.353, agy 1.6.0, December 2026). A line that is no JSON object is
  counted in `unreadableLines`, and so is one with a byte that is no UTF-8; a new kind
  of record is left out without a word.
- **A run that is killed may leave a `.part` file,** masked like the rest. Two runs at
  once write the same one; the timer never starts two.
- **`transcript.jsonl` of `agy` cuts long fields;** `transcript_full.jsonl` beside it
  does not.
- **gitleaks skips a line with the comment `gitleaks:allow`,** which anyone can write
  into a conversation, so it runs with `--ignore-gitleaks-allow`.
- **A secret that gitleaks finds by decoding** (base64) is not in the text as the
  report names it. Its whole line is masked.
