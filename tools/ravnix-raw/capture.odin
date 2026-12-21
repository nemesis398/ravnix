// The capture: which sessions are new, and the two files of each.
package ravnix_raw

import "core:crypto/hash"
import "core:encoding/hex"
import "core:encoding/json"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:time"

Source :: struct {
	name: string, // its directory below --out
	read: Read_Record,
}

CLAUDE_CODE :: Source{"claude-code", claude_record}
ANTIGRAVITY :: Source{"antigravity", agy_record}

// What a sidecar says of the source it was made from.
Kept :: struct {
	base:     string, // the path of the two files without their ending
	bytes:    i64,
	modified: i64,
	messages: int,
	// The state of a source that held less than the note, when it was reported.
	short_bytes:    i64,
	short_modified: i64,
}

Outcome :: enum {
	Nothing,
	Written,
	Failed,
}

capture :: proc(o: Options, env: Environment, out, errf: ^os.File) -> int {
	written, failed := 0, 0
	count :: proc(outcome: Outcome, written, failed: ^int) {
		written^ += int(outcome == .Written)
		failed^ += int(outcome == .Failed)
	}

	// Claude Code: PROJECT/SESSION.jsonl. Subagents are a directory deeper.
	kept := read_sidecars(o.out, CLAUDE_CODE.name)
	for project in entries(o.claude_code, errf, &failed) {
		if project.type != .Directory {
			continue
		}
		for file in entries(project.fullpath, errf, &failed) {
			if file.type == .Regular && strings.has_suffix(file.name, ".jsonl") {
				session := strings.trim_suffix(file.name, ".jsonl")
				count(keep_session(o, env, CLAUDE_CODE, session, file.fullpath, kept, errf), &written, &failed)
			}
		}
	}
	// agy: SESSION/.system_generated/logs/. transcript.jsonl beside it is cut.
	kept = read_sidecars(o.out, ANTIGRAVITY.name)
	for session in entries(o.antigravity, errf, &failed) {
		path := strings.concatenate({session.fullpath, "/.system_generated/logs/transcript_full.jsonl"})
		if session.type == .Directory && os.exists(path) {
			count(keep_session(o, env, ANTIGRAVITY, session.name, path, kept, errf), &written, &failed)
		}
	}
	if written > 0 {
		fmt.fprintfln(out, "%d %s written", written, "session" if written == 1 else "sessions")
	}
	return 1 if failed > 0 else 0
}

// entries lists a directory. One that is missing is empty: not every host has
// every agent.
entries :: proc(path: string, errf: ^os.File, failed: ^int) -> []os.File_Info {
	list, err := os.read_all_directory_by_path(path, context.allocator)
	if err != nil && err != os.General_Error.Not_Exist {
		fmt.fprintfln(errf, "ravnix-raw: cannot read %s: %s", path, os.error_string(err))
		failed^ += 1
	}
	return list
}

// keep_session writes the two files of one session, when its source changed
// since the last time. All its memory is gone afterwards.
keep_session :: proc(o: Options, env: Environment, source: Source, session, path: string, kept: map[string]Kept, errf: ^os.File) -> Outcome {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	outcome, why := try_session(o, env, source, session, path, kept)
	if why != "" {
		// A path may hold a secret too. Without a scan only the id is shown.
		shown, _, unsafe := mask(path, o.gitleaks)
		if unsafe != "" {
			shown = strings.concatenate({source.name, " ", session if is_plain_name(session) else "?"})
		}
		fmt.fprintfln(errf, "ravnix-raw: %s: %s", shown, why)
	}
	return outcome
}

try_session :: proc(o: Options, env: Environment, source: Source, session, path: string, kept: map[string]Kept) -> (Outcome, string) {
	if !is_plain_name(session) {
		return .Failed, "its name is no session id"
	}
	info, stat_err := os.stat(path, context.allocator)
	if stat_err != nil {
		return .Failed, os.error_string(stat_err)
	}
	modified := time.time_to_unix_nano(info.modification_time)
	before, is_kept := kept[session]
	if is_kept && before.bytes == info.size && before.modified == modified {
		return .Nothing, ""
	}
	if is_kept && before.short_bytes == info.size && before.short_modified == modified {
		return .Nothing, "" // reported before, and not changed since
	}
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		return .Failed, os.error_string(read_err)
	}
	talk := read_talk(string(data), source.read)
	if talk.headless || talk.by_user == 0 {
		return .Nothing, ""
	}
	if talk.first == "" {
		return .Failed, "none of its messages has a time"
	}
	if is_kept && talk.messages < before.messages {
		// Only the sidecar changes, and only by the state it reports.
		if why := remember_short(before, info.size, modified); why != "" {
			return .Failed, why
		}
		return .Nothing, "it holds less than the note made from it, which stays"
	}

	// The path goes into the sidecar, so it is scanned as the last line.
	scanned, masked, why := mask(strings.concatenate({note_text(talk, env, source, session), path}), o.gitleaks)
	if why != "" {
		return .Failed, why
	}
	end := strings.last_index_byte(scanned, '\n') + 1
	text := cut_lines(scanned[:end])
	base := before.base
	if !is_kept {
		day := talk.first[:len("2026-12-19")]
		base = fmt.aprintf("%s/%s/%s/%s/%s %s", o.out, source.name, day[:4], day[5:7], day, session)
	}
	sidecar := sidecar_text(Sidecar{
		source          = source.name,
		session         = session,
		host            = env.host,
		started         = talk.first,
		ended           = talk.last,
		messages        = talk.messages,
		masked          = masked,
		unreadableLines = talk.unreadable,
		sourcePath      = scanned[end:],
		sourceBytes     = i64(len(data)),
		sourceModified  = modified,
		sourceSha256    = sha256_of(string(data)),
		noteSha256      = sha256_of(text),
	})
	if err := os.make_directory_all(base[:strings.last_index_byte(base, '/')], {.Read_User, .Write_User, .Execute_User}); err != nil && err != os.General_Error.Exist {
		return .Failed, fmt.aprintf("cannot make the directory of %s: %s", base, os.error_string(err))
	}
	// The sidecar comes last: without it the next run writes both again.
	if why = replace_file(strings.concatenate({base, ".md"}), text); why == "" {
		why = replace_file(strings.concatenate({base, ".json"}), sidecar)
	}
	return .Failed if why != "" else .Written, why
}

// is_plain_name says whether a name can be part of a path and of a YAML line.
is_plain_name :: proc(name: string) -> bool {
	for r in name {
		switch r {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '-', '_':
		case:
			return false
		}
	}
	return name != ""
}

note_text :: proc(talk: Talk, env: Environment, source: Source, session: string) -> string {
	b := strings.builder_make()
	fmt.sbprintf(&b, "---\nsource: %s\nsession: %s\nhost: %s\ndirectory: %q\n", source.name, session, env.host, talk.directory)
	fmt.sbprintf(&b, "started: %s\nended: %s\n---\n\n%s# %s\n", talk.first, talk.last, CUT, talk.title if talk.title != "" else session)
	talk := talk
	strings.write_string(&b, strings.to_string(talk.text))
	return strings.to_string(b)
}

Sidecar :: struct {
	source:          string,
	session:         string,
	host:            string,
	started:         string,
	ended:           string,
	messages:        int,
	masked:          int,
	unreadableLines: int,
	sourcePath:      string,
	sourceBytes:     i64,
	sourceModified:  i64, // nanoseconds since 1970
	sourceSha256:    string,
	noteSha256:      string,
}

// The optional keys of a sidecar: the state of a shorter source that was
// reported, so it is reported once. A sidecar that never saw one has neither.
Short_Seen :: struct {
	shortSeenBytes:    i64,
	shortSeenModified: i64,
}

// remember_short adds the state of a source that holds less than its note to
// the sidecar of the note. Every other key stays, one that a newer version
// wrote too, since the note stays as well. A note that is made anew gets a new
// sidecar.
remember_short :: proc(before: Kept, bytes, modified: i64) -> string {
	path := strings.concatenate({before.base, ".json"})
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		return fmt.aprintf("cannot read %s: %s", path, os.error_string(read_err))
	}
	// As integers, since a time in nanoseconds does not fit a float.
	value, err := json.parse(data, .JSON, true)
	object, is_object := value.(json.Object)
	if err != nil || !is_object {
		return fmt.aprintf("cannot read %s: %v", path, err)
	}
	object["shortSeenBytes"] = json.Integer(bytes)
	object["shortSeenModified"] = json.Integer(modified)
	return replace_file(path, sidecar_text(object))
}

// sidecar_text is what a sidecar holds, as a file.
sidecar_text :: proc(sidecar: any) -> string {
	data, err := json.marshal(sidecar, {pretty = true, use_spaces = true, spaces = 2, sort_maps_by_key = true})
	assert(err == nil)
	return strings.concatenate({string(data), "\n"})
}

// read_sidecars finds what is kept of a source, by session.
read_sidecars :: proc(out, source: string) -> map[string]Kept {
	kept := make(map[string]Kept)
	root := strings.concatenate({out, "/", source})
	if !os.exists(root) {
		return kept
	}
	walker := os.walker_create(root)
	defer os.walker_destroy(&walker)
	for info in os.walker_walk(&walker) {
		if info.type != .Regular || !strings.has_suffix(info.name, ".json") {
			continue
		}
		data, read_err := os.read_entire_file(info.fullpath, context.allocator)
		s: Sidecar
		if read_err != nil || json.unmarshal(data, &s) != nil || s.session == "" {
			continue // as if there were none, so it is written again
		}
		seen: Short_Seen
		_ = json.unmarshal(data, &seen) // absent in a sidecar that never saw one
		kept[s.session] = {
			base     = strings.clone(strings.trim_suffix(info.fullpath, ".json")),
			bytes    = s.sourceBytes,
			modified = s.sourceModified,
			messages = s.messages,
			short_bytes    = seen.shortSeenBytes,
			short_modified = seen.shortSeenModified,
		}
	}
	return kept
}

replace_file :: proc(path, text: string) -> string {
	part := strings.concatenate({path, ".part"})
	err := os.write_entire_file(part, transmute([]u8)text, {.Read_User, .Write_User})
	if err == nil {
		err = os.rename(part, path)
	}
	if err != nil {
		_ = os.remove(part)
		return fmt.aprintf("cannot write %s: %s", path, os.error_string(err))
	}
	return ""
}

sha256_of :: proc(text: string, allocator := context.allocator) -> string {
	digest: [32]u8
	hash.hash_string_to_buffer(.SHA256, text, digest[:])
	return string(hex.encode(digest[:], allocator))
}
