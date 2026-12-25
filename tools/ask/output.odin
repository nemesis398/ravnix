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

// A Printer is the context.user_ptr of print_piece, which is an on_text of
// stream_answer. When nobody reads the output any more, it sets stop.
Printer :: struct {
	out:  Output,
	stop: ^bool,
}

print_piece :: proc(piece: string) {
	p := cast(^Printer)context.user_ptr
	if _, err := os.write(p.out.file, transmute([]u8)piece); err != nil {
		sync.atomic_store(p.stop, true)
	}
}
