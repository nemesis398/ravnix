// The step topics: a page in Topics/ for each subject the vault names, with the
// notes that are near it in meaning (README.md, "The topic pages").
package ravnix_wiki

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import "core:sys/linux"
import "core:time"
import "core:unicode"
import "core:unicode/utf8"

// Qwen's embedder wants the task before a question, and none before a text.
TOPIC_TASK :: "Instruct: Given the name of a topic, retrieve the notes that are about this topic\nQuery: "
// How far above the average note a note is listed: by its text alone, and when
// it names the subject. They were measured with Qwen3 Embedding 0.6B, and
// another model needs its own.
NEAR :: 0.19
NEAR_AND_NAMED :: 0.13
NOTE_START :: 500 // the runes of a note's text that are compared
MAX_COMPARED :: 2400 // bytes, so no more tokens: the server's window holds 2560
EMBED_BATCH :: 32
EMBED_LIMIT :: 5 * time.Minute // for all requests of a run
MAX_VECTORS :: 8 * 1024 * 1024

TOPICS_FOLDER :: "Topics"
REPORTS :: "reports" // what is in a folder of this name tells of work done: no topic is about it

// A note that may be on a page.
Compared :: struct {
	note:     ^Note,
	area:     string,
	area_hub: bool, // it is about the whole area and near to everything in it
	vector:   []f64,
}

write_topics :: proc(r: ^Run) -> string {
	switch {
	case r.config_why != "":
		return r.config_why
	case r.config.topics_why != "":
		return r.config.topics_why
	}
	if why := warn_about_pages(r); why != "" {
		return why
	}
	if len(r.config.topics) == 0 {
		return ""
	}
	c, why := read_search_config(r.search_file)
	if why != "" {
		return why
	}
	wiki: ^Wiki
	if wiki, why = wiki_of(r); why != "" {
		return why
	}
	texts := make([dynamic]string)
	for topic in r.config.topics {
		append(&texts, strings.concatenate({TOPIC_TASK, topic.name, ": ", topic.sentence}))
	}
	notes := make([dynamic]Compared)
	if why = compared_notes(r, wiki, &notes, &texts); why != "" {
		return why
	}
	vectors: [][]f64
	if vectors, why = embed(c.embed, texts[:]); why != "" {
		return fmt.tprintf("the notes could not be compared: %s", why)
	}
	for &n, i in notes {
		n.vector = vectors[len(r.config.topics) + i]
	}

	failed := make([dynamic]string)
	for topic, i in r.config.topics {
		warn_about_missing(r, wiki, topic)
		if why = write_topic(r, topic, near_notes(wiki, notes[:], topic, vectors[i])); why != "" {
			append(&failed, why)
		}
	}
	return strings.join(failed[:], "; ")
}

// compared_notes gives the notes whose folder is not closed, and adds the text
// of each to texts.
compared_notes :: proc(r: ^Run, wiki: ^Wiki, notes: ^[dynamic]Compared, texts: ^[dynamic]string) -> string {
	for folder in wiki.folders {
		if folder.closed || len(folder.notes) == 0 || in_reports(folder) {
			continue
		}
		fd, why := open_folder(r.vault_fd, folder.path)
		if why != "" || fd < 0 {
			return fmt.tprintf("cannot read %s: %s", folder.path, why if why != "" else "it is gone")
		}
		defer linux.close(fd)
		for note in folder.notes {
			// A note that was moved away just now is compared by its name.
			text, _, problem := read_file_at(fd, strings.concatenate({note.name, ".md"}), context.allocator)
			if problem != "" {
				return fmt.tprintf("cannot read %s: %s", note.path, problem)
			}
			append(notes, Compared{note = note, area = area_of(note), area_hub = folder.above == nil && note == folder.note})
			append(texts, compared_text(note, text))
		}
	}
	return ""
}

// in_reports says whether a folder is a folder named reports or below one.
in_reports :: proc(folder: ^Folder) -> bool {
	for at := folder; at != nil; at = at.above {
		if at.name == REPORTS {
			return true
		}
	}
	return false
}

area_of :: proc(note: ^Note) -> string {
	return note.path[:strings.index_byte(note.path, '/')]
}

// compared_text is what stands for a note: its name, its description, and the
// start of its text without remarks and without this tool's own block.
compared_text :: proc(note: ^Note, text: string) -> string {
	body := strings.to_valid_utf8(text, "\uFFFD")
	if lines, ok := frontmatter_lines(body, true); ok {
		body = body[strings.index_byte(body, '\n') + 1 + len(lines):]
		fence := strings.index_byte(body, '\n')
		body = body[fence + 1:] if fence >= 0 else ""
	}
	body = without(body, "%%", "%%")
	body = strings.trim_space(without(body, BLOCK_BEGIN, BLOCK_END))
	end := len(body)
	runes := 0
	for _, at in body {
		if runes == NOTE_START {
			end = at
			break
		}
		runes += 1
	}
	return cut_at(strings.concatenate({note.name, "\n", note.description, "\n", body[:end]}), MAX_COMPARED)
}

// without drops each piece of text from begin to the next end.
without :: proc(text, begin, end: string) -> string {
	b := strings.builder_make(0, len(text))
	rest := text
	for {
		start := strings.index(rest, begin)
		stop := strings.index(rest[start + len(begin):], end) if start >= 0 else -1
		if stop < 0 {
			strings.write_string(&b, rest)
			return strings.to_string(b)
		}
		strings.write_string(&b, rest[:start])
		rest = rest[start + len(begin) + stop + len(end):]
	}
}

// embed gives a vector of length 1 for each text. server is qmd's form of the
// address, http://HOST/v1#MODEL.
embed :: proc(server: string, texts: []string) -> (vectors: [][]f64, why: string) {
	hash := strings.index_byte(server, '#')
	m := Guess_Model {
		url  = strings.trim_right(server[:hash], "/"),
		name = server[hash + 1:],
	}
	end := time.tick_add(time.tick_now(), EMBED_LIMIT)
	vectors = make([][]f64, len(texts))
	for start := 0; start < len(texts); start += EMBED_BATCH {
		batch := texts[start:min(start + EMBED_BATCH, len(texts))]
		body := strings.builder_make()
		strings.write_string(&body, `{"model":`)
		write_json_string(&body, m.name)
		strings.write_string(&body, `,"input":[`)
		for text, i in batch {
			if i > 0 {
				strings.write_byte(&body, ',')
			}
			write_json_string(&body, text)
		}
		strings.write_string(&body, "]}")
		answer: json.Object
		if answer, why = ask_router(m, "/embeddings", strings.to_string(body), end, MAX_VECTORS); why != "" {
			return nil, why
		}
		if !read_vectors(answer, vectors[start:][:len(batch)]) {
			return nil, "the server did not give a vector for each text"
		}
	}
	for v in vectors {
		if len(v) != len(vectors[0]) {
			return nil, "the server gave vectors of two lengths"
		}
	}
	return vectors, ""
}

// read_vectors puts each vector of the answer where its index says. An index that
// comes twice leaves another vector empty, which embed sees by its length.
read_vectors :: proc(answer: json.Object, into: [][]f64) -> bool {
	data, _ := answer["data"].(json.Array)
	if len(data) != len(into) {
		return false
	}
	for item in data {
		entry, _ := item.(json.Object)
		at, has_index := entry["index"].(json.Integer)
		numbers, _ := entry["embedding"].(json.Array)
		if !has_index || at < 0 || int(at) >= len(into) || len(numbers) == 0 {
			return false
		}
		v := make([]f64, len(numbers))
		sum := 0.0
		for number, i in numbers {
			#partial switch n in number {
			case json.Float:
				v[i] = n
			case json.Integer:
				v[i] = f64(n)
			case:
				return false
			}
			sum += v[i] * v[i]
		}
		if !(sum > 0) || math.is_inf(sum) {
			return false
		}
		for &x in v {
			x /= math.sqrt(sum)
		}
		into[at] = v
	}
	return true
}

// near_notes chooses the notes of a topic's page. A subject is nearer to every
// note than another one, so what counts is how far a note is above the average.
near_notes :: proc(wiki: ^Wiki, notes: []Compared, topic: Topic, subject: []f64) -> []^Note {
	near := make([]f64, len(notes))
	average := 0.0
	for n, i in notes {
		for x, k in n.vector {
			near[i] += x * subject[k]
		}
		average += near[i] / f64(len(notes))
	}
	list := make([dynamic]^Note)
	for n, i in notes {
		above := near[i] - average
		if n.area_hub || has_string(topic.not, n.note.name) || has_string(topic.also, n.note.name) {
			continue
		}
		if above >= NEAR || (above >= NEAR_AND_NAMED && names_subject(topic.name, strings.concatenate({n.note.name, " ", n.note.description}))) {
			append(&list, n.note)
		}
	}
	// A person may name any note, one of a closed folder too, but not a report.
	for folder in wiki.folders {
		if in_reports(folder) {
			continue
		}
		for note in folder.notes {
			if has_string(topic.also, note.name) {
				append(&list, note)
			}
		}
	}
	slice.sort_by(list[:], proc(a, b: ^Note) -> bool {
		order := name_order(a.name, b.name)
		return order == .Less || (order == .Equal && name_less(a.path, b.path))
	})
	return list[:]
}

// names_subject says whether a word of text begins with the subject's name, in
// any case and without the s of a plural. A name in capitals keeps its S: DNS.
names_subject :: proc(name, text: string) -> bool {
	wanted := strings.to_lower(name)
	if strings.has_suffix(name, "s") {
		wanted = wanted[:len(wanted) - 1]
	}
	words := strings.to_lower(text)
	for at := 0; at < len(words); {
		found := strings.index(words[at:], wanted)
		if found < 0 {
			return false
		}
		at += found
		before, _ := utf8.decode_last_rune_in_string(words[:at])
		if at == 0 || !(unicode.is_letter(before) || unicode.is_number(before)) {
			return true
		}
		at += len(wanted)
	}
	return false
}

// warn_about_missing tells of each name in a topic's lists that no note has any
// more, because Obsidian renames a note in the notes' links and not in there.
warn_about_missing :: proc(r: ^Run, wiki: ^Wiki, topic: Topic) {
	for list, i in ([2][]string{topic.also, topic.not}) {
		next: for name in list {
			for folder in wiki.folders {
				for note in folder.notes {
					if note.name == name {
						continue next
					}
				}
			}
			warn(r, "the topic %s names `%s` in `%s`, and the wiki has no such note", topic.name, name, "also" if i == 0 else "not")
		}
	}
}

// warn_about_pages tells of each page in Topics/ that this tool wrote and whose
// subject the vault does not name any more, since nobody maintains it. It
// deletes nothing: that is a person's step.
warn_about_pages :: proc(r: ^Run) -> string {
	fd, exists, why := open_dir_at(r.vault_fd, TOPICS_FOLDER, false)
	if why != "" || !exists {
		return why
	}
	defer linux.close(fd)
	entries, problem := list_folder(fd)
	if problem != "" {
		return fmt.tprintf("%s: %s", TOPICS_FOLDER, problem)
	}
	slice.sort_by(entries, proc(a, b: Dir_Entry) -> bool {
		return name_less(a.name, b.name)
	})
	next: for entry in entries {
		if entry.type != .REG || !strings.has_suffix(entry.name, ".md") || is_conflicted_copy(entry.name) {
			continue
		}
		for topic in r.config.topics {
			if topic.name == stem_of(entry.name) {
				continue next
			}
		}
		text, there, unread := read_file_at(fd, entry.name, context.allocator)
		if unread != "" {
			return fmt.tprintf("cannot read %s/%s: %s", TOPICS_FOLDER, entry.name, unread)
		}
		if there && is_generated(text) {
			warn(r, "the topic page `%s/%s` has no subject in `%s` any more", TOPICS_FOLDER, entry.name, CONFIG_NAME)
		}
	}
	return ""
}

// write_topic writes the block of a page, and the page around it when there is
// none yet. What a person adds around the block stays.
write_topic :: proc(r: ^Run, topic: Topic, notes: []^Note) -> string {
	path := strings.concatenate({"Topics/", topic.name, ".md"})
	was, why := look(r, path)
	if why != "" {
		return why
	}
	page, there := was.?
	if there && !is_generated(page) {
		return fmt.tprintf("%s is not this tool's: its frontmatter lacks generated: ravnix-wiki", path)
	}
	if !there {
		page = fmt.tprintf("---\ndescription: \"The notes about %s, from every area.\"\ngenerated: ravnix-wiki\n---\n\n# %s\n\n", topic.name, topic.name)
	}
	if page, why = with_block(page, topic_block(r.config.areas, notes)); why != "" {
		return fmt.tprintf("%s: %s", path, why)
	}
	return put(r, path, page, was)
}

topic_block :: proc(areas: []string, notes: []^Note) -> string {
	b := strings.builder_make()
	fmt.sbprintf(&b, "%s\n\n> [!abstract] Notes (%d)\n>\n", BLOCK_BEGIN, len(notes))
	for area in areas {
		empty := true
		for note in notes {
			if area_of(note) != area {
				continue
			}
			if empty {
				fmt.sbprintf(&b, "> **%s**\n>\n", area)
				empty = false
			}
			strings.write_string(&b, "> ")
			write_note_line(&b, note, 0, "", "")
		}
		if !empty {
			strings.write_string(&b, ">\n")
		}
	}
	strings.write_string(&b, "> *Written by `ravnix-wiki`: the notes near this subject in meaning, and the ones `" + CONFIG_NAME + "` names.*\n\n" + BLOCK_END)
	return strings.to_string(b)
}
