# ask

Answers a question about a notes vault with a model that runs on the same
machine. It works offline: the notes are found by `ravnix-wiki`, the answer
comes from a `llama-server` or another server with the same interface, and both
listen on `127.0.0.1` only. With `--web`, and only then, it also searches the
web.

```
ask [--web] [--think|--quick] [--sources] [--config FILE] [--] QUESTION...
ask [--web] [--think|--quick] [--config FILE]
ask --help
```

| Argument | Is |
| --- | --- |
| `--web` | also search the web; only the question is sent |
| `--think` | let the model think before it answers, for one question or the start of a chat |
| `--quick` | let it answer without thinking, for one question or the start of a chat |
| `--sources` | print the notes and the web pages the search found, and ask no model |
| `--config FILE` | the configuration; default `/etc/xdg/ravnix/ask.json` |
| `QUESTION...` | up to 20,000 characters. Options stand before it; the first word that is none begins the question. Without one, `ask` opens a chat |

`--think` and `--quick` together are a wrong call. Without either, the
configuration's `think` decides.

It exits with 0 when the question was answered, also with "the vault holds
nothing about this", with 1 when something failed, and with 64 for a wrong call.

The answer appears as it is written. Below it stand the notes it was given, with
their numbers, and the time to the first word, the speed and the time in all.
These lines are dim on a terminal, unless `NO_COLOR` is set. When the model
fails, the notes are listed all the same.

After a restart the model may load for up to two minutes. When no word has come
after 3 seconds, a dim line counts them, "loading the model, 12 s". Once the
model has begun to think, the line says "thinking, 7 s", counted from the
request, and it goes with the first word of the answer. Before the first thought
it says what it said without thinking. It is on a terminal only.

## The chat

`ask` without a question asks for one, answers it, and asks for the next. It
needs a terminal that can move its cursor, and exits with 64 without one. It
stays in the normal screen, so scrolling and copying work as everywhere.

| Key or line | Does |
| --- | --- |
| Left, Right, Home, End, Ctrl+A, Ctrl+E | move the cursor |
| Up, Down | go through the earlier questions, also those of other chats |
| Ctrl+U, Ctrl+W | delete to the start, or the word before the cursor |
| Ctrl+T | adds the web to the next question, or not; the prompt says `ask + web ›` |
| Ctrl+R | switches thinking for the questions that follow, or not; the prompt says `ask + think ›`, or `ask + web + think ›` with the web |
| Ctrl+C | stops the search, the thought or the answer; at the prompt it empties the line |
| `/1` | opens source 1 of the last answer: a note in Obsidian, a page in the browser |
| `/new` | forgets the talk |
| `/quit`, or Ctrl+D on an empty line | leaves |

Pasted text is one question, whatever its lines. What is typed during an answer
is there at the next prompt. Ctrl+T holds for the next question only, while
Ctrl+R keeps thinking as it was switched for every question after it. `--think`
and `--quick` set the state the chat starts with. The last two questions and
answers go along with a question, each cut to 2000 characters and without their
material. A question of fewer than five words is searched together with the one
before it; the web gets only what was typed. With the web on, pages and notes
share the 12,000 characters, and the pages get half of them at most. Thoughts
are never kept in the talk and never go along with the next question.

SIGTERM and SIGHUP end the chat with 143 and 129. After them, as after every
other end but SIGKILL and a crash, the terminal is as it was.

## How a question is answered

1. When a note or a folder of the vault has changed since the last time, the
   index is brought up to date with `ravnix-wiki refresh --index-only`. After 5
   seconds it is ended, one line says so, and the index is searched as it is.
2. `ravnix-wiki search -n 5` names the notes. Of a question over 2000 characters
   it gets the first and the last 1000.
3. The notes are cut at their headings into pieces of at most 3000 characters.
   BM25 ranks them against the question, and the best go to the model: three per
   note at most, 12,000 characters in all.
4. The model gets the rules in `prompt.md`, the pieces, and the question before
   and after them. Above each piece stands its origin: a note, or a web page and
   its host. The pieces stand between two marks with a random word that is new
   for each question, and whatever looks like such a mark in a title or a text is
   broken. The last line names the language to answer in, which the program tells
   from the words of the question.

Without thinking the request is what it always was: `max_tokens` 500,
`temperature` 0.7, `top_p` 0.8, `top_k` 20, `min_p` 0.01, `presence_penalty`
1.5, and `enable_thinking` false. With thinking it asks for `max_tokens` 2500,
`temperature` 0.6, `top_p` 0.95 and `enable_thinking` true; the rest stays.

The server sends its thoughts as `reasoning_content`, before the answer in
`content`. Thoughts are never printed, never kept in the talk, never sent with
the next question, and never counted as the first word: the time to the first
word is that of the answer. A cut answer says which limit was in force. If the
thought used all 2500 tokens and no answer came, one line says so, `ask` exits
with 1, and the notes are listed as after any failure. In the server's
arguments, `llama-server --reasoning-budget N` bounds the thought.

## The web

With `--web`, the web is asked first and gets 6,000 of the 12,000 characters at
most. The notes get the rest, which is all of them when the web finds nothing.

1. The question goes to one search after the other, until one finds something:
   1. SearXNG, the user's own, through `searx`. It has 5 seconds, and is left out
      when the configuration names none.
   2. DuckDuckGo's HTML page.
   3. Wikipedia, through its open API: the German one for a question in German,
      else the English one.

   A dim line says which one answered, "web: Wikipedia", and in brackets why
   those before it did not. Of a question over 2000 characters they get what the
   search of the notes gets, and Wikipedia, which takes 300, the first and the
   last 149.
2. The pages it found are read in their order until three gave text, each within
   10 seconds and all of it within 30. A page has at least 300 characters of
   text, and is HTML or plain text. Of a page over 2 MB the first 2 MB are read.
   An article of Wikipedia comes as plain text from the API, under the same
   limits and the same check of the address.
3. Their text is cut into windows of 1500 characters. BM25 ranks them against the
   question, and the best go to the model: two per page at most, as far as the
   6,000 characters reach.

Without internet, one line says so, and the notes answer alone. The same holds
when the search or the pages fail.

Without `--web` and Ctrl+T nothing leaves the machine. With them, this does:

- The question as it was typed goes to the searches above, only as far down the
  list as needed, and to nobody else. No note, no answer and no earlier question
  goes along.
- The pages that are read, and Wikipedia for its articles, get a request without
  a cookie, a referrer or the question.
- Each of these servers sees the address of the network, as with a browser, and
  a general name of the program: `Mozilla/5.0 (compatible; ask)`, or
  `ask (command line client)` at Wikipedia.
- The name server is asked for the names of these servers.

No page is read from an address inside the house. `getent` looks a name up, and
one address that is not public refuses the page. Not public are private, shared
(100.64/10), loopback, link-local, multicast and reserved ranges, IPv4 inside
IPv6, and the /56 around each IPv6 address of this machine. `curl` then connects
to the addresses that were checked and asks no name server. A lookup that takes
too long is told as that, and not as a missing internet. `ask` follows no
redirect blindly: it checks each target the same way, five at most. The address
of the SearXNG is the user's own setting and is not checked.

The tests need a server on loopback, which this check refuses. Their way in,
`fake_hosts` in `web.odin`, is compiled under `odin test` alone.

## What it trusts

A note, a web page, an error message and the answer are text from outside. Every control
character but the newline and the tab is taken out of them, and so are the marks
that turn the direction of the text. The prompt says that the material is data
and a web page the text of a stranger, to be named as one in the answer,
but a small model may still follow an instruction it finds in a note or a page. It can
only write text: `ask` gives it no tool, and runs and opens nothing it answers.

The vault is only read. `ask` writes two files, in `$XDG_STATE_HOME/ask`, else
`~/.local/state/ask`: `indexed` holds the time of the last refresh, and
`history` the last 500 to 1000 questions of the chats, for the user's eyes only.
`modelUrl` must be `http://127.0.0.1:PORT` and nothing else, and `curl` is told
to use no proxy.

The two servers answer programs of this machine and no web page. By default
`llama-server` answers a page in the user's browser as well and lets it read the
answer, so the module (`modules/desktop/ask.nix`) starts both with
`--cors-origins localhost`. They then answer 403 to a request with another
origin, to one that a browser marks as cross-site, and to one for another host
name, which is how a page would use a name of its own that leads to `127.0.0.1`.
With `--no-slots` they do not show what they work on. The check
`desktop-ask-server` holds the real `llama-server` to this. They also run in a
sandbox: in the home they can write their cache alone, and they do not reach the
sockets of the user's session, where they could start a program outside it.

`ravnix.ask.model.command` puts another server in the place of the first one, in
the same sandbox. Then the command itself has to listen on `127.0.0.1` alone, to
refuse web pages, and to show nobody what it works on; the check does not cover
it.

## The configuration

A JSON object. An unknown key is an error.

| Key | Is |
| --- | --- |
| `wiki` | the program `ravnix-wiki` |
| `search` | the configuration of its search |
| `vault` | the vault |
| `modelUrl` | `http://127.0.0.1:PORT` of the model's server, without `/v1` |
| `searx` | the program that searches the web, or `null` |
| `open` | the program that opens a link of the chat |
| `refreshMs` | the limit of a refresh; default 5000, and 0 makes none |
| `silenceMs` | how long the model may say nothing; default 150000, since its server may take two minutes to start |
| `think` | whether the model thinks before it answers; default `false`, and a configuration without the key does not think |
| `nvidiaSmi`, `journalctl` | these two programs; by default the ones in `PATH` |

## When the model does not answer

`ask` looks at the graphics card with `nvidia-smi`. When less than 5 GB are free,
it names the program that holds the most. Otherwise it prints the last error in
the journal of the user unit `ask-model-server.service` of the last ten minutes.

## The files

| File | Holds |
| --- | --- |
| `main.odin` | the arguments, and one question from start to end |
| `config.odin` | the configuration |
| `chat.odin` | the chat: the talk, the commands, opening a source, the history |
| `line.odin` | the chat's line: the terminal, the signals, the keys, the drawing |
| `notes.odin` | the refresh, the search, and reading a note |
| `passages.odin` | cutting and ranking |
| `web.odin` | the web search, the check of the addresses, and the text of a page |
| `model.odin` | the request, the stream, and why there is no model |
| `output.odin` | the dim lines |
| `text.odin` | cleaning, the language, JSON |
| `child.odin` | the programs it starts |

Everything is allocated in the arena that `run` makes, and nothing is freed by
itself. In the chat, each question has an arena of its own, and only the talk,
the sources and the history are kept in the one of `run`.

The tests drive the chat through a pseudo terminal (`tests/terminal.odin`). It
needs a process with a terminal of its own, so the test program starts itself.

## Known limits

- The servers have no key, so each program and each user of this machine can use
  them. `qmd`, which `ravnix-wiki` runs, takes a key from its environment alone,
  where other programs of the user could read it.
- A web page gets no answer from a server, but its request still starts the
  server, which then holds memory until the idle time is over.
- The chat waits one second for `open`. When that program cannot be started or
  fails within it, the chat says so with the path; a later failure is not told.
- After the window became narrower, the chat takes it that the terminal has
  broken the rows again. In one that cuts them, a part of the line stays
  on the screen above it.
- A character that the terminal draws with another width than Unicode gives it,
  as with some emoji, puts the cursor beside its place until the line is done.
- With `NO_COLOR` or on a `dumb` terminal, nothing says that the model loads
  or thinks.
- The line about loading is there as well when a loaded model needs more than 3
  seconds to read the material, since the server does not tell the two apart.
- The language is told from German and English words. A question in another one
  gets the line "Answer in the language of the question", which a small model
  does not always follow.
- DuckDuckGo often wants a proof that a human is searching, and `ask` gives none:
  Wikipedia is asked instead. On 2026-12-25 it did so for each search tried by
  hand, so the form of its results was not seen there; the tests hold it as it
  was known before.
- Wikipedia knows what an encyclopedia knows, and searches for the words of a
  question. On 2026-12-25 its API took a request by hand but answered that the
  search was too busy, so the form of its results is the documented one and was
  not seen either.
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
