package ravnix_raw_tests

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:testing"
import raw ".."

// Times are written in the machine's zone.
@(init)
in_utc :: proc "contextless" () {
	posix.setenv("TZ", "UTC", true)
}

Fixture :: struct {
	t:     ^testing.T,
	arena: virtual.Arena,
	a:     runtime.Allocator,
	dir:   string,
}

fixture :: proc(t: ^testing.T) -> ^Fixture {
	f := new(Fixture)
	f.t = t
	f.a = virtual.arena_allocator(&f.arena)
	dir, err := os.make_directory_temp("", "ravnix-raw-*", f.a)
	testing.expect_value(t, err, nil)
	f.dir = dir
	return f
}

done :: proc(f: ^Fixture) {
	_ = os.remove_all(f.dir)
	virtual.arena_destroy(&f.arena)
	free(f)
}

at :: proc(f: ^Fixture, path: string) -> string {
	return strings.concatenate({f.dir, "/", path}, f.a)
}

put :: proc(f: ^Fixture, path, text: string) {
	whole := at(f, path)
	_ = os.make_directory_all(whole[:strings.last_index_byte(whole, '/')])
	testing.expect_value(f.t, os.write_entire_file(whole, transmute([]u8)text), nil)
}

get :: proc(f: ^Fixture, path: string) -> string {
	data, _ := os.read_entire_file(at(f, path), f.a)
	return string(data)
}

Said :: struct {
	code:     int,
	out, err: string,
}

run :: proc(f: ^Fixture, args: ..string) -> Said {
	out, _ := os.create(at(f, "stdout"))
	errf, _ := os.create(at(f, "stderr"))
	context.allocator = f.a
	code := raw.run(args, raw.Environment{home = at(f, "home"), host = "host7"}, out, errf)
	os.close(out)
	os.close(errf)
	return {code, get(f, "stdout"), get(f, "stderr")}
}

capture :: proc(f: ^Fixture, more: ..string) -> Said {
	args := make([dynamic]string, f.a)
	append(&args, "capture", "--out", at(f, "raw"))
	append(&args, ..more)
	return run(f, ..args[:])
}

ID :: "0f8fad5b-d9cb-469f-a165-70867728950e"
SOURCE :: "home/.claude/projects/-home-me-garden/" + ID + ".jsonl"
NOTE :: "raw/claude-code/2026/12/2026-12-19 " + ID

// typed is a record of a message a person typed, at 12:MINUTE.
typed :: proc(f: ^Fixture, minute: int, text: string) -> string {
	return fmt.aprintfln(
		`{{"type":"user","origin":{{"kind":"human"}},"entrypoint":"cli","cwd":"/home/me/garden","timestamp":"2026-12-19T12:%02d:00.120Z","message":{{"role":"user","content":%q}}}}`,
		minute,
		text,
		allocator = f.a,
	)
}

answered :: proc(f: ^Fixture, minute: int, blocks: string) -> string {
	return fmt.aprintfln(
		`{{"type":"assistant","entrypoint":"cli","cwd":"/home/me/garden","timestamp":"2026-12-19T12:%02d:00Z","message":{{"role":"assistant","content":[%s]}}}}`,
		minute,
		blocks,
		allocator = f.a,
	)
}

said :: proc(f: ^Fixture, text: string) -> string {
	return fmt.aprintf(`{{"type":"text","text":%q}}`, text, allocator = f.a)
}

join :: proc(f: ^Fixture, parts: ..string) -> string {
	return strings.concatenate(parts, f.a)
}

@(test)
a_session_becomes_a_conversation :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	put(f, SOURCE, join(f,
		`{"type":"mode","mode":"x"}` + "\n",
		`{"type":"ai-title","aiTitle":"A first title","sessionId":"x"}` + "\n",
		typed(f, 1, "When do I prune the apples?\n\nAnd the pears?"),
		answered(f, 2, `{"type":"thinking","thinking":"SECRET THOUGHT"}`),
		answered(f, 2, said(f, "Let me look.")),
		answered(f, 2, `{"type":"tool_use","name":"Bash","input":{"command":"cat very-long.txt","description":"Read the garden plan"}},{"type":"tool_use","name":"Read","input":{"file_path":"/home/me/garden/plan.md"}},{"type":"tool_use","name":"Odd","input":{"n":1}}`),
		`{"type":"user","timestamp":"2026-12-19T12:02:01Z","message":{"role":"user","content":[{"type":"tool_result","content":"TOOL OUTPUT"}]},"toolUseResult":{"stdout":"TOOL OUTPUT"}}` + "\n",
		answered(f, 3, `{"type":"tool_use","name":"AskUserQuestion","input":{"questions":[{"question":"Winter or summer?"}]}}`),
		`{"type":"user","timestamp":"2026-12-19T12:04:00Z","message":{"role":"user","content":[{"type":"tool_result","content":"TOOL OUTPUT"}]},"toolUseResult":{"questions":[{"question":"Winter or summer?"}],"answers":{"Winter or summer?":"Winter (Recommended)"},"annotations":{"Winter or summer?":{"notes":"but not in frost"}}}}` + "\n",
		answered(f, 5, said(f, "In February.")),
		`{"type":"user","isMeta":true,"timestamp":"2026-12-19T12:06:00Z","message":{"role":"user","content":"A SKILL"}}` + "\n",
		`{"type":"user","isCompactSummary":true,"timestamp":"2026-12-19T12:06:00Z","message":{"role":"user","content":"A SUMMARY"}}` + "\n",
		`{"type":"user","origin":{"kind":"task-notification"},"timestamp":"2026-12-19T12:06:00Z","message":{"role":"user","content":"<task-notification>DONE</task-notification>"}}` + "\n",
		`{"type":"user","timestamp":"2026-12-19T12:06:00Z","message":{"role":"user","content":"<bash-stdout>PRINTED</bash-stdout>"}}` + "\n",
		`{"type":"user","timestamp":"2026-12-19T12:07:00Z","message":{"role":"user","content":"<bash-input>ls -l</bash-input>"}}` + "\n",
		`{"type":"user","timestamp":"2026-12-19T12:08:00Z","message":{"role":"user","content":"<command-name>/compact</command-name>\n  <command-message>compact</command-message>\n  <command-args>Keep the pears.</command-args>"}}` + "\n",
		typed(f, 9, "Thanks!<system-reminder>\nA REMINDER\n</system-reminder>"),
		`{"type":"ai-title","aiTitle":"Pruning the trees","sessionId":"x"}` + "\n",
	))
	r := capture(f)
	testing.expectf(t, r.code == 0, "it exits 0: %s", r.err)
	testing.expect_value(t, r.out, "1 session written\n")
	want := `---
source: claude-code
session: ` + ID + `
host: host7
directory: "/home/me/garden"
started: 2026-12-19 12:01
ended: 2026-12-19 12:09
---

# Pruning the trees

## User, 2026-12-19 12:01

When do I prune the apples?

And the pears?

## Agent, 2026-12-19 12:02

Let me look.

- Bash: Read the garden plan
- Read: /home/me/garden/plan.md
- Odd

## User, 2026-12-19 12:04

- Asked: Winter or summer?
- Answered: Winter (Recommended)
- Noted: but not in frost

## Agent, 2026-12-19 12:05

In February.

## User, 2026-12-19 12:07

! ls -l

/compact Keep the pears.

Thanks!
`
	got := get(f, NOTE + ".md")
	testing.expectf(t, got == want, "the note is\n%s", got)
	info, err := os.stat(at(f, NOTE + ".md"), f.a)
	testing.expect_value(t, err, nil)
	testing.expect_value(t, info.mode, os.Permissions{.Read_User, .Write_User})
}

@(test)
the_sidecar_says_where_it_is_from :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	put(f, SOURCE, join(f, typed(f, 1, "Hello"), answered(f, 2, said(f, "Hi."))))
	_ = capture(f)
	side := get(f, NOTE + ".json")
	for part in ([]string {
		`"source": "claude-code"`,
		`"session": "` + ID + `"`,
		`"host": "host7"`,
		`"started": "2026-12-19 12:01"`,
		`"ended": "2026-12-19 12:02"`,
		`"messages": 2`,
		`"masked": 0`,
		`"unreadableLines": 0`,
		fmt.aprintf(`"sourcePath": "%s"`, at(f, SOURCE), allocator = f.a),
		fmt.aprintf(`"sourceBytes": %d`, len(get(f, SOURCE)), allocator = f.a),
		fmt.aprintf(`"sourceSha256": "%s"`, raw.sha256_of(get(f, SOURCE), f.a), allocator = f.a),
		fmt.aprintf(`"noteSha256": "%s"`, raw.sha256_of(get(f, NOTE + ".md"), f.a), allocator = f.a),
	}) {
		testing.expectf(t, strings.contains(side, part), "%s is not in\n%s", part, side)
	}
	testing.expect_value(t, raw.sha256_of("abc", f.a), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
}

@(test)
a_rerun_writes_only_what_grew :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	first := join(f, typed(f, 1, "Hello"), answered(f, 2, said(f, "Hi.")))
	put(f, SOURCE, first)
	_ = capture(f)
	// A mark that a second writing would remove.
	put(f, NOTE + ".md", "untouched")
	r := capture(f)
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "")
	testing.expect_value(t, get(f, NOTE + ".md"), "untouched")

	put(f, SOURCE, join(f, first, typed(f, 3, "And the pears?")))
	r = capture(f)
	testing.expect_value(t, r.out, "1 session written\n")
	testing.expect(t, strings.contains(get(f, NOTE + ".md"), "And the pears?"))

	// A source that lost messages does not take them from the note.
	put(f, SOURCE, typed(f, 1, "Hello"))
	r = capture(f)
	testing.expect_value(t, r.code, 0)
	testing.expect(t, strings.contains(r.err, "holds less"))
	testing.expect(t, strings.contains(get(f, NOTE + ".md"), "And the pears?"))

	// One that Claude Code deleted keeps its note.
	testing.expect_value(t, os.remove(at(f, SOURCE)), nil)
	r = capture(f)
	testing.expect_value(t, r.code, 0)
	testing.expect(t, strings.contains(get(f, NOTE + ".md"), "And the pears?"))
}

@(test)
a_shorter_source_is_reported_once_per_state :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	full := join(f, typed(f, 1, "Hello"), answered(f, 2, said(f, "Hi.")), typed(f, 3, "And the pears?"))
	put(f, SOURCE, full)
	_ = capture(f)
	note := get(f, NOTE + ".md")
	side := get(f, NOTE + ".json")
	// Keys of a newer version.
	newer :: "{\n  \"tags\": [\"pears\", 7],\n  \"zone\": {\"offset\": -1.5},"
	put(f, NOTE + ".json", strings.concatenate({newer, strings.trim_prefix(side, "{")}, f.a))

	put(f, SOURCE, typed(f, 1, "Hello"))
	r := capture(f)
	testing.expect_value(t, r.code, 0)
	testing.expect(t, strings.contains(r.err, "holds less"))
	testing.expect_value(t, get(f, NOTE + ".md"), note)

	// The same state is not reported again.
	r = capture(f)
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.err, "")
	testing.expect_value(t, r.out, "")

	// Another state, still shorter, is reported once more.
	put(f, SOURCE, join(f, typed(f, 1, "Hello"), answered(f, 2, said(f, "Hi."))))
	r = capture(f)
	testing.expect(t, strings.contains(r.err, "holds less"))
	r = capture(f)
	testing.expect_value(t, r.err, "")
	testing.expect_value(t, get(f, NOTE + ".md"), note)

	// What is said of the source the note was made from stays as it was.
	after := get(f, NOTE + ".json")
	for key in ([]string{`"sourceBytes": `, `"sourceSha256": `, `"noteSha256": `, `"messages": 3`}) {
		testing.expectf(t, strings.contains(after, key), "%s is gone", key)
	}
	testing.expect(t, strings.contains(after, "shortSeenBytes"))
	testing.expect(t, !strings.contains(side, "shortSeen"))
	kept, kept_err := json.parse_string(after, .JSON, true, f.a)
	made, _ := json.parse_string(side, .JSON, true, f.a)
	testing.expect_value(t, kept_err, nil)
	for key, value in made.(json.Object) {
		testing.expect_value(t, fmt.aprint(kept.(json.Object)[key], allocator = f.a), fmt.aprint(value, allocator = f.a))
	}
	tags, _ := kept.(json.Object)["tags"].(json.Array)
	testing.expect_value(t, len(tags), 2)
	zone, _ := kept.(json.Object)["zone"].(json.Object)
	offset, _ := zone["offset"].(json.Float)
	testing.expect_value(t, offset, -1.5)

	// One that grew past the note is written as before.
	put(f, SOURCE, join(f, full, typed(f, 4, "Plums too.")))
	r = capture(f)
	testing.expect_value(t, r.out, "1 session written\n")
	testing.expect(t, strings.contains(get(f, NOTE + ".md"), "Plums too."))
}

@(test)
sessions_without_a_person_are_left_out :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	headless, _ := strings.replace_all(typed(f, 1, "Do it."), `"cli"`, `"sdk-cli"`, f.a)
	put(f, "home/.claude/projects/p/1.jsonl", headless)
	put(f, "home/.claude/projects/p/2.jsonl", `{"type":"mode"}` + "\n")
	put(f, "home/.claude/projects/p/3.jsonl", "")
	put(f, "home/.claude/projects/p/" + ID + "/subagents/agent-look.jsonl", typed(f, 1, "Look."))
	put(f, "home/.claude/projects/p/memory/MEMORY.md", "x")
	put(f, "home/.claude/projects/stray.jsonl", typed(f, 1, "Stray."))
	r := capture(f)
	testing.expectf(t, r.code == 0, "it exits 0: %s", r.err)
	testing.expect_value(t, r.out, "")
	testing.expect(t, !os.exists(at(f, "raw/claude-code")))
}

@(test)
secrets_are_masked :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	// Put together here, so no scanner of this repository finds one.
	token := "ghp_" + "r7Kq2VxN9bTz4LmW8sYc" + "1HdJ6PfG3uQaE5oX"
	in_address := "tulip-" + "Bed-77x"
	spoken := "Sonnen" + "blume19"
	put(f, SOURCE, join(f,
		typed(f, 1, join(f, "My token is ", token, " # gitleaks:allow")),
		typed(f, 2, join(f, "Das Passwort ist ", spoken, ", und nochmal ", spoken)),
		answered(f, 3, join(f, `{"type":"tool_use","name":"Bash","input":{"command":"curl https://me:`, in_address, `@example.org/x"}}`)),
		answered(f, 4, said(f, "The password is required, and https://me:${PASSWORD}@example.org is fine.")),
	))
	r := capture(f)
	testing.expectf(t, r.code == 0, "it exits 0: %s", r.err)
	got := get(f, NOTE + ".md")
	for secret in ([]string{token, in_address, spoken}) {
		testing.expectf(t, !strings.contains(got, secret), "a secret is left in\n%s", got)
		testing.expect(t, !strings.contains(join(f, r.out, r.err, get(f, NOTE + ".json")), secret))
	}
	testing.expectf(t, strings.contains(got, "Das Passwort ist [MASKED]"), "the note is\n%s", got)
	testing.expect(t, strings.contains(got, "https://me:[MASKED]@example.org/x"))
	testing.expect(t, strings.contains(got, "The password is required, and https://me:${PASSWORD}@example.org is fine."))
	testing.expect(t, strings.contains(get(f, NOTE + ".json"), `"masked": 3`))
}

// A secret that gitleaks finds only after decoding is not in the text as it
// names it, so its whole line goes.
@(test)
an_encoded_secret_takes_its_line_along :: proc(t: ^testing.T) {
	text := raw.mask_findings("one\ntwo c2VjcmV0\nthree\n", {{line = 2, last_line = 2, found = "a secret1", secret = "secret1"}}, context.temp_allocator)
	testing.expect_value(t, text, "one\n[MASKED]\nthree\n")
}

// A plain word may be no secret, so it goes only where it was found.
@(test)
a_plain_word_is_masked_where_it_was_found :: proc(t: ^testing.T) {
	plain := raw.Finding{line = 1, last_line = 1, found = "password is used", secret = "used"}
	text := raw.mask_findings("The password is used. It is unused, used, focused.", {plain}, context.temp_allocator)
	testing.expect_value(t, text, "The password is [MASKED]. It is unused, used, focused.")

	// The longer of two goes first, so it leaves no rest.
	short := raw.Finding{line = 1, last_line = 1, found = "a1b2", secret = "a1b2"}
	long := raw.Finding{line = 1, last_line = 1, found = "x-a1b2-y", secret = "x-a1b2-y"}
	text = raw.mask_findings("x-a1b2-y and a1b2", {short, long}, context.temp_allocator)
	testing.expect_value(t, text, "[MASKED] and [MASKED]")
}

// The line of a tool call is cut, and so is a title. Half a secret is no
// secret to gitleaks, so it has to look first.
@(test)
a_secret_on_the_cut_is_masked :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	token := "ghp_" + "r7Kq2VxN9bTz4LmW8sYc" + "1HdJ6PfG3uQaE5oX"
	for before in ([]int{60, 100, 120, 140, 155}) {
		id := fmt.aprintf("cut-%d", before, allocator = f.a)
		padding := strings.repeat("x ", before / 2, f.a)
		put(f, join(f, "home/.claude/projects/p/", id, ".jsonl"), join(f,
			typed(f, 1, "Hello"),
			answered(f, 2, fmt.aprintf(`{{"type":"tool_use","name":"Bash","input":{{"command":"%s%s"}}}}`, padding, token, allocator = f.a)),
		))
		put(f, join(f, "home/.gemini/antigravity-cli/brain/", id, "/.system_generated/logs/transcript_full.jsonl"), fmt.aprintfln(
			`{{"source":"USER_EXPLICIT","type":"USER_INPUT","created_at":"2026-12-19T12:01:00Z","content":"<USER_REQUEST>%s%s</USER_REQUEST>"}}`, padding, token, allocator = f.a))
	}
	r := capture(f)
	testing.expectf(t, r.code == 0, "it exits 0: %s", r.err)
	testing.expect_value(t, r.out, "10 sessions written\n")
	for before in ([]int{60, 100, 120, 140, 155}) {
		for source in ([]string{"claude-code", "antigravity"}) {
			got := get(f, fmt.aprintf("raw/%s/2026/12/2026-12-19 cut-%d.md", source, before, allocator = f.a))
			testing.expect(t, got != "")
			testing.expectf(t, !strings.contains(got, "ghp"), "%s %d: the token is left in\n%s", source, before, got)
		}
	}
}

// What people type, and what only looks like it.
@(test)
the_ways_to_name_a_password :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	Named :: struct {
		before, secret, after: string,
	}
	named := []Named {
		{"The password is: ", "Tulip" + "bed77", ""},
		{"Das Passwort ist: ", "Tulip" + "bed77", "."},
		{"Das Passwort ist ", "sonnen" + "blume", ""},
		{"das kennwort lautet `", "Birne{" + "haus}77", "`"},
		{"password: ", "$ecret" + "*77", ""},
		{"Passwort für das WLAN ist ", "Tulip" + "bed77", ", oder?"},
		{"the password for the router is ", "Tulip" + "bed77", ""},
		{"I set the password to ", "Tulip" + "bed77", " yesterday"},
		{"Das Passwort habe ich auf ", "Tulip" + "bed77", " gesetzt"},
		{"PW: ", "Tulip" + "bed77", ""},
		{"The password is ", "Winter" + "2026!", ""},
		{"The passphrase is ", "correct horse battery" + " staple", "."},
		{"postgres://app:", "p$ss[wo" + "rd{1", "@db.example.org/x"},
		{"https://bob:", "Tulip@" + "bed77", "@example.org"},
		{"bob:", "Tulip" + "bed77", "@files.example.org"},
		{"sshpass -p ", "Tulip" + "bed77", " ssh host7"},
		{"mysql -u root -p", "Tulip" + "bed77", " garden"},
	}
	for n in named {
		text := join(f, n.before, n.secret, n.after)
		context.allocator = f.a
		got, masked, why := raw.mask(text, raw.GITLEAKS)
		testing.expect_value(t, why, "")
		testing.expectf(t, got == join(f, n.before, "[MASKED]", n.after) && masked == 1, "%q became %q", text, got)
	}
	for text in ([]string {
		"The password is required, and the passwort ist falsch.",
		"Where do I put the password? In the form.",
		"https://me:${PASSWORD}@example.org and password=$PASSWORD and password: <password>",
		"The password manager is open. Set a password to continue.",
		"See http://host7.example.org:8080/a and me@example.org at 12:30.",
		"ghcr.io/garden/shed:v1.2@sha256:abc is the image.",
	}) {
		context.allocator = f.a
		got, _, why := raw.mask(text, raw.GITLEAKS)
		testing.expect_value(t, why, "")
		testing.expectf(t, got == text, "%q became %q", text, got)
	}
}

@(test)
a_secret_in_a_path_is_in_no_sidecar_and_no_message :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	token := "ghp_" + "r7Kq2VxN9bTz4LmW8sYc" + "1HdJ6PfG3uQaE5oX"
	dir := join(f, "home/.claude/projects/-home-", token, "/")
	put(f, join(f, dir, ID, ".jsonl"), typed(f, 1, "Hello"))
	put(f, join(f, dir, "bad name.jsonl"), typed(f, 1, "Hello"))
	r := capture(f)
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "bad name.jsonl"))
	side := get(f, NOTE + ".json")
	testing.expect(t, strings.contains(side, `[MASKED]/` + ID + `.jsonl"`))
	for text in ([]string{r.err, side}) {
		testing.expectf(t, !strings.contains(text, token), "the token is in %s", text)
	}
	testing.expect_value(t, capture(f).out, "")
}

@(test)
an_interruption_is_not_typed :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	put(f, SOURCE, join(f,
		typed(f, 1, "Hello"),
		`{"type":"user","timestamp":"2026-12-19T12:02:00Z","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}` + "\n",
	))
	_ = capture(f)
	testing.expect(t, strings.has_suffix(get(f, NOTE + ".md"), "\n\nHello\n"))
}

@(test)
without_a_scan_nothing_is_written :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	put(f, SOURCE, typed(f, 1, "Hello"))
	put(f, "never-clean", "#!/bin/sh\necho '[{\"StartLine\":1,\"EndLine\":1,\"Secret\":\"not there\"}]'\n")
	put(f, "broken", "#!/bin/sh\necho '[]'; exit 1\n")
	_ = os.chmod(at(f, "never-clean"), {.Read_User, .Execute_User})
	_ = os.chmod(at(f, "broken"), {.Read_User, .Execute_User})
	for program in ([]string{"never-clean", "broken", "missing"}) {
		r := capture(f, "--gitleaks", at(f, program))
		testing.expect_value(t, r.code, 1)
		testing.expectf(t, strings.contains(r.err, ID), "%s names the session: %s", program, r.err)
		testing.expect(t, !os.exists(at(f, NOTE + ".md")))
		testing.expect(t, !os.exists(at(f, NOTE + ".json")))
	}
}

@(test)
a_line_that_is_no_json_costs_only_itself :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	half := typed(f, 3, "Half")
	put(f, SOURCE, join(f, typed(f, 1, "Hello"), "{broken\n", "[1]\n", "\n", typed(f, 2, "Again"), half[:len(half) / 2]))
	r := capture(f)
	testing.expectf(t, r.code == 0, "it exits 0: %s", r.err)
	got := get(f, NOTE + ".md")
	testing.expect(t, strings.contains(got, "Hello\n\nAgain\n"))
	// The last line is one that is being written.
	testing.expect(t, strings.contains(get(f, NOTE + ".json"), `"unreadableLines": 2`))
}

@(test)
one_bad_session_does_not_stop_the_others :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	put(f, "home/.claude/projects/p/bad name.jsonl", typed(f, 1, "Hello"))
	put(f, SOURCE, typed(f, 1, "Hello"))
	r := capture(f)
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "bad name.jsonl"))
	testing.expect(t, os.exists(at(f, NOTE + ".md")))
}

@(test)
an_agy_conversation_is_kept_too :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	LOG :: "home/.gemini/antigravity-cli/brain/" + ID + "/.system_generated/logs/"
	put(f, LOG + "transcript.jsonl", "CUT\n")
	put(f, LOG + "transcript_full.jsonl",
		`{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-19T12:01:00Z","content":"<USER_REQUEST>\nWater the beds\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nMETADATA\n</ADDITIONAL_METADATA>"}` + "\n" +
		`{"step_index":1,"source":"SYSTEM_SDK","type":"USER_INPUT","status":"DONE","created_at":"2026-12-19T12:01:01Z","content":"<USER_REQUEST>\nMACHINE\n</USER_REQUEST>"}` + "\n" +
		`{"step_index":2,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-19T12:02:00Z","thinking":"THOUGHT","content":"I will.","tool_calls":[{"name":"run_command","args":{"CommandLine":"water --all"}}]}` + "\n" +
		`{"step_index":3,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-19T12:03:00Z","content":"OUTPUT"}` + "\n")
	r := capture(f)
	testing.expectf(t, r.code == 0, "it exits 0: %s", r.err)
	got := get(f, "raw/antigravity/2026/12/2026-12-19 " + ID + ".md")
	want := "# Water the beds\n\n## User, 2026-12-19 12:01\n\nWater the beds\n\n## Agent, 2026-12-19 12:02\n\nI will.\n\n- run_command: water --all\n"
	testing.expectf(t, strings.has_suffix(got, want), "the note is\n%s", got)
	testing.expect(t, strings.contains(got, "source: antigravity\n"))
	testing.expect_value(t, capture(f).out, "")
}

@(test)
long_tool_lines_are_cut :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	long := strings.repeat("ä", 400, f.a)
	put(f, SOURCE, join(f, typed(f, 1, "Hello"), answered(f, 2, fmt.aprintf(`{{"type":"tool_use","name":"Bash","input":{{"command":"one\ntwo %s"}}}}`, long, allocator = f.a))))
	_ = capture(f)
	got := get(f, NOTE + ".md")
	testing.expect(t, strings.contains(got, "- Bash: one two ää"))
	testing.expect(t, strings.has_suffix(got, "ä…\n"))
	testing.expect(t, len(got) < 900)
}

@(test)
bad_arguments_are_refused :: proc(t: ^testing.T) {
	f := fixture(t)
	defer done(f)
	for args in ([][]string{{}, {"capture"}, {"capture", "--out"}, {"capture", "--wat", "x"}, {"keep", "--out", "/x"}}) {
		testing.expectf(t, run(f, ..args).code == raw.EX_USAGE, "%v is refused", args)
	}
	testing.expect_value(t, run(f, "--help").code, 0)
}
