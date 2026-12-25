// The passages of the found notes that go to the model: the notes are cut at
// their headings, and the pieces ranked by BM25 against the question.
package ask

import "core:math"
import "core:slice"
import "core:strings"
import "core:unicode"

PIECE :: 3000 // characters
OVERLAP :: 200 // so that a sentence at a cut stands whole in one of two pieces
PER_SOURCE :: 3
TOO_SHORT :: 40 // a heading alone, or a line without a statement

// Where a passage comes from.
Source :: struct {
	title: string,
	place: string, // the path in the vault, or the address of a page
	about: string, // the note's description, or ""
}

Passage :: struct {
	source:  Source,
	section: string, // the last heading above it, or ""
	text:    string,
	score:   f64,
}

// passages picks what fits into budget characters, best first, and at most
// three from one note. The search finds notes by meaning, also in another
// language than the question's, so a piece without any of its words follows
// after the others, in the order of the notes.
passages :: proc(question: string, notes: []Note, budget: int) -> []Passage {
	asked: map[Token]int
	for token in tokens(question) {
		if !token.stem && strings.contains(STOP, strings.concatenate({" ", token.text, " "})) {
			continue
		}
		if token not_in asked {
			asked[token] = len(asked)
		}
	}
	pieces: [dynamic]Passage
	counts: [dynamic]f64 // of piece i, how often it has word k, at i * len(asked) + k
	sizes: [dynamic]f64
	for note in notes {
		source := Source{note.title, note.path, note.about}
		title, about := tokens(note.title), tokens(note.about)
		for piece in cut(note.text) {
			row := len(counts)
			resize(&counts, row + len(asked))
			size: f64
			section := tokens(piece.section)
			for part in ([]struct {
					tokens: []Token,
					weight: f64,
				}{{title, 6}, {section, 3}, {about, 2}, {tokens(piece.text), 1}}) {
				size += part.weight * f64(len(part.tokens))
				for token in part.tokens {
					if k, is_asked := asked[token]; is_asked {
						counts[row + k] += part.weight
					}
				}
			}
			append(&sizes, size)
			append(&pieces, Passage{source, piece.section, piece.text, 0})
		}
	}
	rank(pieces[:], counts[:], sizes[:], asked)
	return within_budget(pieces[:], PER_SOURCE, budget)
}

// within_budget takes the passages in their order, at most most of one source,
// and leaves out each that no longer fits into budget characters.
within_budget :: proc(ranked: []Passage, most, budget: int) -> []Passage {
	picked: [dynamic]Passage
	per_source: map[string]int
	used := 0
	for passage in ranked {
		size := count_runes(passage.text)
		if per_source[passage.source.place] == most || used + size > budget {
			continue
		}
		per_source[passage.source.place] += 1
		used += size
		append(&picked, passage)
	}
	return picked[:]
}

// rank scores the pieces by BM25 (k1 = 1.2, b = 0.75) and sorts them. The
// start of a word counts less than the word.
rank :: proc(pieces: []Passage, counts, sizes: []f64, asked: map[Token]int) {
	if len(pieces) == 0 {
		return
	}
	number := f64(len(pieces))
	average := max(math.sum(sizes) / number, 1)
	for token, k in asked {
		holding: f64
		for i in 0 ..< len(pieces) {
			holding += 1 if counts[i * len(asked) + k] > 0 else 0
		}
		weight := math.ln(1 + (number - holding + 0.5) / (holding + 0.5)) * (0.4 if token.stem else 1)
		for &piece, i in pieces {
			count := counts[i * len(asked) + k]
			piece.score += weight * count * 2.2 / (count + 1.2 * (0.25 + 0.75 * sizes[i] / average))
		}
	}
	slice.stable_sort_by(pieces, proc(a, b: Passage) -> bool {return a.score > b.score})
}

// sources_of gives each source of the passages once, in their order. The
// place in the list is the number the user sees.
sources_of :: proc(found: []Passage) -> []Source {
	sources: [dynamic]Source
	next: for passage in found {
		for source in sources {
			if source.place == passage.source.place {
				continue next
			}
		}
		append(&sources, passage.source)
	}
	return sources[:]
}

// ---------------------------------------------------------------------------
// The pieces

Piece :: struct {
	section: string,
	text:    string,
}

// cut splits a text at its headings, and a long part into pieces that overlap.
// A piece that is too short says nothing, unless the text has no other.
cut :: proc(text: string) -> []Piece {
	pieces: [dynamic]Piece
	section := ""
	start, at := 0, 0
	fence: u8 // the mark of the code block that is open
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		here := at
		at += len(line) + 1
		bare := strings.trim_left_space(line)
		if strings.has_prefix(bare, "```") || strings.has_prefix(bare, "~~~") {
			if fence == 0 {
				fence = bare[0]
			} else if fence == bare[0] {
				fence = 0
			}
		}
		if name, is_heading := heading_of(line); is_heading && fence == 0 {
			cut_part(&pieces, section, text[start:here])
			section, start = name, here
		}
	}
	cut_part(&pieces, section, text[start:])
	if whole := strings.trim_space(text); len(pieces) == 0 && whole != "" {
		// All of it is short parts.
		append(&pieces, Piece{"", clip(whole, PIECE - 1)})
	}
	return pieces[:]
}

cut_part :: proc(pieces: ^[dynamic]Piece, section, part: string) {
	for start := 0; start < len(part); {
		end := after_runes(part, start, PIECE)
		text := strings.trim_space(part[start:end])
		if count_runes(text) > TOO_SHORT {
			append(pieces, Piece{section, text})
		}
		if end == len(part) {
			return
		}
		start = after_runes(part, start, PIECE - OVERLAP)
	}
}

heading_of :: proc(line: string) -> (name: string, ok: bool) {
	after := strings.trim_left(line, "#")
	level := len(line) - len(after)
	if level < 1 || level > 4 || !strings.has_prefix(after, " ") {
		return "", false
	}
	return strings.trim_space(after), true
}

// ---------------------------------------------------------------------------
// The words

// A word in lower case, or the start of a long one, which finds the other
// endings and the compounds of German.
Token :: struct {
	text: string,
	stem: bool,
}

STEM :: 6
LONG :: 7 // a longer word also counts by its start

STOP :: " a an the is are was were be of to in on at for and or what which who how why when where does do did can my me it its with from by as that this der die das den dem des ein eine einen einem einer ist sind war im am auf für und oder welche welcher welches wer wie warum wann wo ich mein meine mir es mit von zu zum zur bei nicht wird werden hat haben kann man "

// tokens gives the words of a text. A word may hold a dot, a dash or a slash
// inside, as names and addresses do; then its parts count too.
tokens :: proc(text: string) -> []Token {
	lower := strings.to_lower(text)
	list: [dynamic]Token
	start, part := -1, -1
	joined := false
	add :: proc(list: ^[dynamic]Token, word: string) -> int {
		length := count_runes(word)
		if length > 1 {
			append(list, Token{word, false})
		}
		return length
	}
	add_word :: proc(list: ^[dynamic]Token, lower: string, start, part, end: int, joined: bool) {
		if joined {
			add(list, lower[part:end])
		}
		if add(list, lower[start:end]) > LONG {
			append(list, Token{lower[start:after_runes(lower, start, STEM)], true})
		}
	}
	for r, i in lower {
		switch {
		case is_word_rune(r):
			if start < 0 {
				start, part, joined = i, i, false
			}
		case start >= 0:
			if (r == '.' || r == '-' || r == '/') && starts_with_word(lower[i + 1:]) {
				add(&list, lower[part:i])
				part, joined = i + 1, true
				continue
			}
			add_word(&list, lower, start, part, i, joined)
			start = -1
		}
	}
	if start >= 0 {
		add_word(&list, lower, start, part, len(lower), joined)
	}
	return list[:]
}

is_word_rune :: proc(r: rune) -> bool {
	return unicode.is_letter(r) || unicode.is_number(r) || r == '_'
}

starts_with_word :: proc(text: string) -> bool {
	for r in text {
		return is_word_rune(r)
	}
	return false
}
