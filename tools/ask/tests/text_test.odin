package ask_tests

import "core:strings"
import "core:testing"
import ask ".."

@(test)
clean_leaves_no_control_character :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	testing.expect_value(t, ask.clean("a\x1b[31mb\x07\r\n\tc\x00\x7f"), "a[31mb\n\tc")
	testing.expect_value(t, ask.clean("a\u009b31mb \u202eevil\u2069 Grüße 👩‍🌾"), "a31mb evil Grüße 👩‍🌾")
	testing.expect_value(t, ask.clean("a\xffb"), "a\uFFFDb")
	testing.expect_value(t, ask.clean(""), "")
}

@(test)
the_language_is_told_by_its_small_words :: proc(t: ^testing.T) {
	for question in ([]string{"Welche Ports hat der Router?", "Wo steht der Kompost", "Was heißt Mulch?", "WIE oft gieße ich?", "Was ist in der Kiste?"}) {
		testing.expectf(t, ask.language_of(question) == "German", "%q", question)
	}
	for question in ([]string{"Which ports does the router have?", "What is in the box?", "How do I water apples", "Was the box moved?"}) {
		testing.expectf(t, ask.language_of(question) == "English", "%q", question)
	}
	for question in ([]string{"", "Router IP?", "Quel est le port du routeur ?"}) {
		testing.expectf(t, ask.language_of(question) == "", "%q", question)
	}
}

@(test)
clip_counts_characters :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	testing.expect_value(t, ask.clip("äöü", 3), "äöü")
	testing.expect_value(t, ask.clip("äöüß", 3), "äöü…")
	testing.expect(t, len(ask.clip(strings.repeat("ä", 5000), 10)) < 30)
}
