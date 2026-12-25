# ask

Answers a question about a notes vault with a model that runs on the same
machine. It works offline: the notes are found by `ravnix-wiki`, the answer
comes from a `llama-server`, and both listen on `127.0.0.1` only. With `--web`,
and only then, it also searches the web.

```
ask [--web] [--sources] [--config FILE] [--] QUESTION...
ask --help
```

| Argument | Is |
| --- | --- |
| `--web` | also search the web; only the question is sent |
| `--sources` | print the notes and the web pages the search found, and ask no model |
| `--config FILE` | the configuration; default `/etc/xdg/ravnix/ask.json` |
| `QUESTION...` | up to 20,000 characters. Options stand before it; the first word that is none begins the question |

It exits with 0 when the question was answered, also with "the vault holds
nothing about this", with 1 when something failed, and with 64 for a wrong call.

The answer appears as it is written. Below it stand the notes it was given, with
their numbers, and the time to the first word, the speed and the time in all.
These lines are dim on a terminal, unless `NO_COLOR` is set. When the model
fails, the notes are listed all the same.

## How a question is answered

1. When a note or a folder of the vault has changed since the last time, the
   index is brought up to date with `ravnix-wiki refresh --index-only`. After 5
   seconds it is ended, one line says so, and the index is searched as it is.
2. `ravnix-wiki search -n 5` names the notes. Of a question over 2000 characters
   it gets the first and the last 1000.
3. The notes are cut at their headings into pieces of at most 3000 characters.
   BM25 ranks them against the question, and the best go to the model: three per
   note at most, 12,000 characters in all.
4. The model gets the rules in `prompt.md`, the pieces between `<material>` and
   `</material>`, and the question before and after them. The last line names the
   language to answer in, which the program tells from the words of the question.

## The web

With `--web`, the notes and the web get 6,000 characters each.

1. The question goes to `searx`, which has 5 seconds. When there is none, or it
   gives no result, the question goes to DuckDuckGo's HTML page, and one line
   says so. Of a question over 2000 characters both get what the search of the
   notes gets.
2. The pages it found are read in their order until three gave text, each within
   10 seconds and all of it within 30. A page has at least 300 characters of
   text, and is HTML or plain text. Of a page over 2 MB the first 2 MB are read.
3. Their text is cut into windows of 1500 characters. BM25 ranks them against the
   question, and the best go to the model: two per page at most, as far as the
   6,000 characters reach.

Without internet, one line says so, and the notes answer alone. The same holds
when the search or the pages fail.

The question goes to the search and to nobody else. A page gets a request without
a cookie, a referrer or the question; its server sees the address of the network,
as with a browser.

No page is read from an address inside the house. `getent` looks a name up, and
one address that is not public refuses the page: private, shared (100.64/10),
loopback, link-local, multicast and reserved ranges, IPv4 inside IPv6, and the
/56 around each IPv6 address of this machine. `curl` then connects to the
addresses that were checked and asks no name server. It follows no redirect:
`ask` checks each target the same way, five at most. The address of the SearXNG
is the user's own setting and is not checked.

The tests need a server on loopback, which this check refuses. Their way in,
`fake_hosts` in `web.odin`, is compiled under `odin test` alone.

## What it trusts

A note, a web page, an error message and the answer are text from outside. Every control
character but the newline and the tab is taken out of them, and so are the marks
that turn the direction of the text. The prompt says that the material is data,
but a small model may still follow an instruction it finds in a note or a page. It can
only write text: `ask` gives it no tool, and runs and opens nothing it answers.

The vault is only read. The one file `ask` writes is `indexed` in
`$XDG_STATE_HOME/ask`, else `~/.local/state/ask`: the time of the last refresh.
`modelUrl` must be on `127.0.0.1`, and `curl` is told to use no proxy.

## The configuration

A JSON object. An unknown key is an error.

| Key | Is |
| --- | --- |
| `wiki` | the program `ravnix-wiki` |
| `search` | the configuration of its search |
| `vault` | the vault |
| `modelUrl` | `http://127.0.0.1:PORT` of the model's server, without `/v1` |
| `searx` | the program that searches the web, or `null` |
| `open` | the program that opens a link |
| `refreshMs` | the limit of a refresh; default 5000, and 0 makes none |
| `silenceMs` | how long the model may say nothing; default 150000, since its server may take two minutes to start |
| `nvidiaSmi`, `journalctl` | these two programs; by default the ones in `PATH` |

`open` is read and not used yet.

## When the model does not answer

`ask` looks at the graphics card with `nvidia-smi`. When less than 5 GB are free,
it names the program that holds the most. Otherwise it prints the last error in
the journal of the user unit `ask-model-server.service` of the last ten minutes.

## The files

| File | Holds |
| --- | --- |
| `main.odin` | the arguments, and one question from start to end |
| `config.odin` | the configuration |
| `notes.odin` | the refresh, the search, and reading a note |
| `passages.odin` | cutting and ranking |
| `web.odin` | the web search, the check of the addresses, and the text of a page |
| `model.odin` | the request, the stream, and why there is no model |
| `output.odin` | the dim lines |
| `text.odin` | cleaning, the language, JSON |
| `child.odin` | the programs it starts |

Everything is allocated in the arena that `run` makes, and nothing is freed by
itself.

## Known limits

- The language is told from German and English words. A question in another one
  gets the line "Answer in the language of the question", which a small model
  does not always follow.
- DuckDuckGo often wants a proof that a human is searching, and `ask` gives none:
  it says so, and the notes answer alone. On 2026-12-25 it did so for both
  searches tried by hand, so the form of its results was not seen there; the
  tests hold it as it was known before.
- A name that leads to the public IPv4 address of the user's own router is not
  told from any other, so what the router shows on it can be read.
- A page that is made by its scripts, one in another character set than UTF-8,
  and a host name with letters outside ASCII cannot be read. With a proxy as the
  only way out, no page can.
- While a refresh needs more than 5 seconds, every question waits those 5
  seconds and searches the old index. A run of `ravnix-wiki refresh` without a
  limit catches up.
- Of a note over 8 MB only the first 8 MB are read.
- A change that a file system does not note in the change time of a file is not
  seen, as on some network mounts.
