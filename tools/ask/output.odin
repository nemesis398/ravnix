// What the user sees: the answer, and dim lines about it.
package ask

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:sys/posix"
import "core:time"

Output :: struct {
	file: ^os.File,
	dim:  bool, // it is a terminal that may be styled
}

output_to :: proc(file: ^os.File, no_color: bool) -> Output {
	return {file, !no_color && bool(posix.isatty(posix.FD(os.fd(file))))}
}

// print_dim prints one line, which is cleaned here: it may hold a path or an
// error from outside.
print_dim :: proc(o: Output, line: string) {
	text, _ := strings.replace_all(clean(line), "\n", " ")
	fmt.fprintf(o.file, "\x1b[2m%s\x1b[0m\n" if o.dim else "%s\n", text)
}

print_sources :: proc(o: Output, sources: []Source) {
	for source, i in sources {
		print_dim(o, fmt.tprintf("%d  %s", i + 1, source.place))
	}
}

// print_answer_end closes what print_answer printed with an empty line, and
// says why the answer is not whole. problem goes to errf.
print_answer_end :: proc(o: Output, errf: ^os.File, answer: Answer, problem: string) {
	if answer.text != "" {
		fmt.fprint(o.file, "\n" if strings.has_suffix(answer.text, "\n") else "\n\n")
	}
	if problem != "" {
		fmt.fprintln(errf, problem)
	}
	if answer.cut_off && !(answer.thought && answer.text == "") {
		limit := answer.limit if answer.limit > 0 else MAX_TOKENS
		print_dim(o, fmt.tprintf("The answer ends here because it reached %d tokens.", limit))
	}
}

// print_time prints how long an answer took; took is since the question.
print_time :: proc(o: Output, answer: Answer, took: time.Duration) {
	b: strings.Builder
	fmt.sbprintf(&b, "first word %.1f s · ", time.duration_seconds(answer.first_word))
	if answer.per_second > 0 {
		fmt.sbprintf(&b, "%.0f tokens/s · ", answer.per_second)
	}
	fmt.sbprintf(&b, "%.1f s in all", time.duration_seconds(took))
	print_dim(o, strings.to_string(b))
}

// print_nothing is the answer when there is no material: the model could say
// no more, and would have to be loaded for it.
print_nothing :: proc(o: Output, question: string) {
	german := language_of(question) == "German"
	fmt.fprintln(o.file, "Dazu steht nichts im Vault." if german else "The vault holds nothing about this.")
}

// A model that is there needs some time to read the material, too.
LOADING_AFTER :: 3 * time.Second

// A Printer is the context.user_ptr of print_piece, print_wait and print_think,
// which are the on_text, on_wait and on_thought of stream_answer. When nobody
// reads the output any more, it sets stop.
Printer :: struct {
	out:             Output,
	stop:            ^bool,
	shown:           bool, // the waiting line stands on the screen
	thinking:        bool, // a thought has come
	showed_thinking: bool, // the waiting line says that it thinks
	seconds:         int, // the seconds the waiting line says
}

// print_answer asks the model and prints the answer as it comes. Until then a
// terminal shows how long the model has been loading, or thinking, in a line
// that goes with the first word.
print_answer :: proc(o: Output, c: Config, messages: []Message, stop: ^bool) -> (answer: Answer, why: string) {
	printer := Printer {
		out  = o,
		stop = stop,
	}
	context.user_ptr = &printer
	answer, why = stream_answer(c, messages, print_piece, stop, print_wait if o.dim else nil, print_think if o.dim else nil)
	end_loading(&printer)
	return
}

print_piece :: proc(piece: string) {
	p := cast(^Printer)context.user_ptr
	end_loading(p)
	if _, err := os.write(p.out.file, transmute([]u8)piece); err != nil {
		sync.atomic_store(p.stop, true)
	}
}

print_think :: proc() {
	p := cast(^Printer)context.user_ptr
	p.thinking = true
}

print_wait :: proc(waited: time.Duration) {
	p := cast(^Printer)context.user_ptr
	seconds := int(waited / time.Second)
	switch {
	case p.thinking:
		if p.shown && p.showed_thinking && seconds == p.seconds {
			return
		}
		p.shown, p.showed_thinking, p.seconds = true, true, seconds
		fmt.fprintf(p.out.file, "\r\x1b[J\x1b[2mthinking, %d s\x1b[0m", seconds)
	case waited >= LOADING_AFTER && (!p.shown || p.showed_thinking || seconds != p.seconds):
		p.shown, p.showed_thinking, p.seconds = true, false, seconds
		fmt.fprintf(p.out.file, "\r\x1b[J\x1b[2mloading the model, %d s\x1b[0m", seconds)
	}
}

end_loading :: proc(p: ^Printer) {
	if p.shown {
		p.shown, p.showed_thinking = false, false
		fmt.fprint(p.out.file, "\r\x1b[J")
	}
}
