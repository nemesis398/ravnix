// The web beside the notes, only when it is asked for: a search for the
// question, and the text of the first pages it finds. The question goes to the
// search and nowhere else. No page is read from an address inside the house.
package ask

import "core:encoding/entity"
import "core:fmt"
import "core:net"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:time"

GETENT :: #config(GETENT, "getent") // of glibc

HITS :: 8 // of a search; some of their pages cannot be read
PAGES :: 3
WINDOW :: 1500 // characters
WINDOW_STEP :: 1200 // so that a sentence at a cut stands whole in one of two
PER_PAGE :: 2
READABLE :: 300 // characters; a page with fewer needs scripts, or a sign-in
MAX_PAGE :: 2_000_000 // bytes, unpacked; of a longer page only these are read
MAX_ADDRESS :: 2048
REDIRECTS :: 5

SEARX_TIME :: 5 * time.Second
PAGE_TIME :: 10 * time.Second // with its redirects
WEB_TIME :: 30 * time.Second // for all of it; then the pages that are there must do

DUCKDUCKGO :: Web_Address{"https", "html.duckduckgo.com", 443, "/html/?q="}
CLIENT :: "Mozilla/5.0 (compatible; ask)"

@(private)
Web :: struct {
	stop:  ^bool, // may be nil
	until: time.Tick,
	own:   []net.Address, // of this machine
}

// gather_web finds the material for a question on the web, in at most budget
// characters. told is a line for the user, also when there is no internet; why
// says what failed. In both cases the notes can still answer. A stop ends it
// early, and then the caller looks at its own stop first.
gather_web :: proc(c: Config, question: string, budget: int, stop: ^bool) -> (found: []Passage, told, why: string) {
	w := Web {
		stop  = stop,
		until = time.tick_add(time.tick_now(), WEB_TIME),
	}
	interfaces, err := net.enumerate_interfaces()
	if err != nil {
		return nil, "", "The web was not asked, for the addresses of this machine cannot be read."
	}
	own: [dynamic]net.Address
	for interface in interfaces {
		for lease in interface.unicast {
			append(&own, lease.address)
		}
	}
	w.own = own[:]

	hits: []string
	hits, told, why = find_pages(&w, c, question)
	pages: [dynamic]Note
	last := "there was no time left"
	next: for hit in hits {
		if len(pages) == PAGES || is_over(&w) {
			break
		}
		page, problem := read_page(&w, hit)
		if problem != "" {
			last = problem
			continue
		}
		for other in pages {
			if other.path == page.path {
				continue next
			}
		}
		append(&pages, page)
	}
	if is_stopped(&w) {
		return nil, "", ""
	}
	if len(hits) > 0 && len(pages) == 0 {
		told = fmt.tprintf("No page that the web search found could be read (%s), so the notes answer alone.", last)
	}
	return best_windows(question, pages[:], budget), told, why
}

@(private)
is_stopped :: proc(w: ^Web) -> bool {
	return w.stop != nil && sync.atomic_load(w.stop)
}

@(private)
is_over :: proc(w: ^Web) -> bool {
	return is_stopped(w) || time_left(w.until) <= 0
}

@(private)
time_left :: proc(until: time.Tick) -> time.Duration {
	return time.tick_diff(time.tick_now(), until)
}

// ---------------------------------------------------------------------------
// The search

// find_pages asks the user's SearXNG, and DuckDuckGo when that gives nothing.
@(private)
find_pages :: proc(w: ^Web, c: Config, question: string) -> (hits: []string, told, why: string) {
	text := search_text(clean(question))
	refused := ""
	if searx, has_searx := c.searx.?; has_searx {
		// timeout ends the curl of searx as well (notes.odin).
		limit := fmt.tprintf("%.0f", time.duration_seconds(SEARX_TIME))
		number := fmt.tprintf("%d", HITS)
		res := run_child({TIMEOUT, "--kill-after=1", limit, searx, "-n", number, "--", text}, nil, SEARX_TIME + 3 * time.Second, MAX_PRINTED, {stop = w.stop})
		if res.stopped {
			return nil, "", ""
		}
		refused = child_problem("searx", res)
		if res.exit_code == 124 || res.exit_code == 137 {
			refused = fmt.tprintf("no answer within %s s", limit)
		}
		if refused == "" {
			if hits = searx_hits(string(res.stdout)); len(hits) > 0 {
				return hits, "", ""
			}
			refused = "it found nothing"
		}
	}

	address := DUCKDUCKGO
	query, _, _ := entity.percent_encode(text)
	address.rest = strings.concatenate({address.rest, query})
	reply, _, problem, offline := get_page(w, address)
	if is_stopped(w) {
		return nil, "", ""
	}
	if offline {
		return nil, "No internet, so the notes answer alone.", ""
	}
	if problem != "" {
		return nil, "", fmt.tprintf("The web search did not work: %s", problem)
	}
	if hits = duckduckgo_hits(reply.body); len(hits) == 0 {
		if reply.status != 200 || strings.contains(reply.body, "anomaly") {
			return nil, "", "DuckDuckGo wants a proof that a human is searching, so there is nothing from the web."
		}
		return nil, "The web search found nothing, so the notes answer alone.", ""
	}
	if refused != "" {
		told = fmt.tprintf("SearXNG did not help (%s), so DuckDuckGo was asked.", refused)
	}
	return hits, told, ""
}

// searx_hits reads the numbered list of searx. The address of a hit stands on
// the line after its number; a title or a snippet may hold others.
@(private)
searx_hits :: proc(printed: string) -> []string {
	hits: [dynamic]string
	rest := printed
	for line in strings.split_lines_iterator(&rest) {
		number, _, title := strings.partition(line, ". ")
		if _, is_number := strconv.parse_uint(number, 10); !is_number || title == "" {
			continue
		}
		address := strings.split_lines_iterator(&rest) or_break
		append(&hits, strings.trim_space(address))
	}
	return hits[:]
}

// duckduckgo_hits finds the links of the results, which hold the address of
// the page as uddg=. Those of the advertisements lead to DuckDuckGo itself.
@(private)
duckduckgo_hits :: proc(page: string) -> []string {
	hits: [dynamic]string
	rest := page
	next: for len(hits) < HITS {
		at := strings.index(rest, "uddg=")
		if at < 0 {
			break
		}
		rest = rest[at + len("uddg="):]
		end := strings.index_any(rest, "&\"'<> ")
		link, _, err := entity.percent_decode(rest[:end if end >= 0 else len(rest)])
		address, ok := parse_address(link)
		if err != nil || !ok || address.host == "duckduckgo.com" || strings.has_suffix(address.host, ".duckduckgo.com") {
			continue
		}
		full := address_text(address)
		for hit in hits {
			if hit == full {
				continue next
			}
		}
		append(&hits, full)
	}
	return hits[:]
}

// ---------------------------------------------------------------------------
// The addresses

Web_Address :: struct {
	scheme: string, // http or https
	host:   string, // in lower case; an IPv6 address keeps its brackets
	port:   int,
	rest:   string, // from the first slash on, without the fragment
}

// parse_address reads an address of the web, and is strict: what two programs
// could read in two ways, or what a terminal would act on, is none.
parse_address :: proc(text: string) -> (address: Web_Address, ok: bool) {
	if len(text) > MAX_ADDRESS {
		return
	}
	scheme, slashes, after := strings.partition(text, "://")
	switch {
	case slashes == "":
		return
	case strings.equal_fold(scheme, "http"):
		address.scheme, address.port = "http", 80
	case strings.equal_fold(scheme, "https"):
		address.scheme, address.port = "https", 443
	case:
		return
	}
	end := strings.index_any(after, "/?#")
	if end < 0 {
		end = len(after)
	}
	host, rest := after[:end], after[end:]

	port := ""
	if strings.has_prefix(host, "[") {
		close := strings.index_byte(host, ']')
		if close < 0 {
			return
		}
		if _, is_ip6 := net.parse_ip6_address(host[1:close]); !is_ip6 {
			return
		}
		host, port = host[:close + 1], host[close + 1:]
		if port != "" && port[0] != ':' {
			return
		}
		port = strings.trim_prefix(port, ":")
	} else {
		host, _, port = strings.partition(host, ":")
		if host == "" || len(host) > 253 {
			return
		}
		for c in transmute([]u8)host {
			switch c {
			case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '-', '.', '_':
			case:
				return
			}
		}
	}
	address.host = strings.to_lower(host)
	if port != "" {
		for c in transmute([]u8)port {
			if c < '0' || c > '9' {
				return
			}
		}
		address.port, _ = strconv.parse_int(port, 10)
		if address.port < 1 || address.port > 65535 {
			return
		}
	}

	if fragment := strings.index_byte(rest, '#'); fragment >= 0 {
		rest = rest[:fragment]
	}
	if clean(rest) != rest || strings.contains_any(rest, "\n\t") {
		return
	}
	b: strings.Builder
	if !strings.has_prefix(rest, "/") {
		strings.write_byte(&b, '/')
	}
	for c in transmute([]u8)rest {
		if c <= ' ' || c >= 0x7f {
			fmt.sbprintf(&b, "%%%02X", c)
		} else {
			strings.write_byte(&b, c)
		}
	}
	address.rest = strings.to_string(b)
	return address, true
}

address_text :: proc(a: Web_Address) -> string {
	if a.port == (443 if a.scheme == "https" else 80) {
		return strings.concatenate({a.scheme, "://", a.host, a.rest})
	}
	return fmt.tprintf("%s://%s:%d%s", a.scheme, a.host, a.port, a.rest)
}

// is_public says whether an address lies on the internet, and not in the house,
// on this machine or in a range that has another use. An IPv4 address inside
// an IPv6 one is looked at itself. At home, IPv6 gives each device a public
// address too, so the /56 around each of this machine's own counts as the
// house: a provider gives a home that much.
is_public :: proc(address: net.Address, own: []net.Address) -> bool {
	for mine in own {
		around, _ := net.prefix_from_address(mine, 56 if is_ip6(mine) else 32)
		if net.prefix_contains(around, address) {
			return false
		}
	}
	if v6, ok := address.(net.IP6_Address); ok {
		value := net.ip6_to_u128(v6)
		switch {
		case value >> 32 == 0xffff, value >> 32 == 0x64_ff9b << 64: // mapped, and NAT64
			return is_public(net.ip4_from_u32(u32(value & 0xffff_ffff)), own)
		case value >> 112 == 0x2002: // 6to4
			return is_public(net.ip4_from_u32(u32(value >> 80 & 0xffff_ffff)), own)
		}
	}
	// Not net.is_globally_reachable, which lets some multicast through.
	return net.classify_address(address) == .Global_Unicast
}

@(private)
is_ip6 :: proc(address: net.Address) -> bool {
	_, ok := address.(net.IP6_Address)
	return ok
}

// A Pin holds the addresses that were checked, as curl's --resolve takes them.
@(private)
Pin :: struct {
	addresses: string,
	port:      int,
}

// pin finds the addresses of a host and checks each. One that is not public
// refuses them all, for the next request might get that one. unknown says that
// the host has no address, as every host without the internet.
@(private)
pin :: proc(w: ^Web, a: ^Web_Address, until: time.Tick) -> (p: Pin, problem: string, unknown: bool) {
	p.port = a.port
	listed := ""
	last := strings.trim_suffix(a.host, ".")
	last = last[strings.last_index_byte(last, '.') + 1:]
	_, is_number := strconv.parse_u128(last)
	if a.host[0] == '[' {
		listed = a.host[1:len(a.host) - 1]
	} else if is_number || strings.trim_left(last, "0123456789") == "" {
		// Only the usual form: 127.1 and 0x7f.0.0.1 are 127.0.0.1 as well.
		v4, ok := net.parse_ip4_address(a.host)
		if !ok || net.address_to_string(v4) != a.host {
			return p, fmt.tprintf("%s is no address", a.host), false
		}
		listed = a.host
	} else {
		fake, is_fake := fake_host(a.host)
		if fake.port != 0 {
			a.scheme = "http"
			return {"127.0.0.1", fake.port}, "", false
		}
		listed = fake.addresses
		if !is_fake {
			res := run_child({GETENT, "ahosts", "--", a.host}, nil, time_left(until), MAX_PRINTED, {stop = w.stop})
			if res.start_error != "" {
				return p, child_problem("getent", res), false
			}
			listed = string(res.stdout)
		}
		if strings.trim_space(listed) == "" {
			return p, fmt.tprintf("%s has no address", a.host), true
		}
	}
	b: strings.Builder
	seen: map[string]bool
	for line in strings.split_lines_iterator(&listed) {
		text, _, _ := strings.partition(line, " ")
		if text == "" || seen[text] {
			continue
		}
		seen[text] = true
		address: net.Address
		if v4, is_v4 := net.parse_ip4_address(text); is_v4 {
			address = v4
		} else if v6, is_v6 := net.parse_ip6_address(text); is_v6 {
			address = v6
		}
		if !is_public(address, w.own) {
			return p, fmt.tprintf("%s is not on the internet", a.host), false
		}
		if strings.builder_len(b) > 0 {
			strings.write_byte(&b, ',')
		}
		// Written anew, so curl reads what was checked.
		fmt.sbprintf(&b, "[%s]" if is_ip6(address) else "%s", net.address_to_string(address))
	}
	p.addresses = strings.to_string(b)
	return p, "", false
}

Fake_Host :: struct {
	name:      string,
	addresses: string, // as getent prints them, and checked as those
	port:      int, // of a server on loopback, which is taken unchecked; or 0
}

// The tests reach their own server on loopback, which pin refuses, through
// fake_hosts. It exists under `odin test` alone: in the program that is
// installed, fake_host is a constant no, so no setting and no variable of the
// environment opens the check. In a test, a name that is not listed has no
// address.
when ODIN_TEST {
	@(thread_local)
	fake_hosts: []Fake_Host

	@(private)
	fake_host :: proc(name: string) -> (host: Fake_Host, ok: bool) {
		for fake in fake_hosts {
			if fake.name == name {
				return fake, true
			}
		}
		return {}, name != "localhost" // getent answers that one without a server
	}
} else {
	@(private)
	fake_host :: #force_inline proc(name: string) -> (host: Fake_Host, ok: bool) {
		return {}, false
	}
}

// ---------------------------------------------------------------------------
// The requests

@(private)
Reply :: struct {
	status: int,
	type:   string, // the content type in lower case, without its parameters
	body:   string,
	next:   string, // where a redirect leads, or ""
}

// get_page gets a page, and place is the address it came from. curl follows no
// redirect itself: each target is checked like the first address. offline says
// that nobody answered.
@(private)
get_page :: proc(w: ^Web, address: Web_Address) -> (reply: Reply, place, problem: string, offline: bool) {
	a := address
	until := time.tick_add(time.tick_now(), min(PAGE_TIME, time_left(w.until)))
	for _ in 0 ..= REDIRECTS {
		place = address_text(a)
		reply, problem, offline = fetch(w, a, until)
		if problem != "" {
			return reply, place, problem, offline
		}
		if reply.status / 100 == 3 && reply.next != "" {
			ok: bool
			if a, ok = parse_address(reply.next); !ok {
				return reply, place, fmt.tprintf("%s leads to no address of the web", address.host), false
			}
			continue
		}
		if reply.status / 100 != 2 {
			problem = fmt.tprintf("%s answered with HTTP %d", a.host, reply.status)
		}
		return reply, place, problem, false
	}
	return reply, place, fmt.tprintf("%s has more than %d redirects", address.host, REDIRECTS), false
}

// fetch makes one request. Whatever name curl reads in the address, it
// connects to the checked addresses, and it asks no name server. The files and
// the variables of the user that would change that are left out.
@(private)
fetch :: proc(w: ^Web, address: Web_Address, until: time.Tick) -> (reply: Reply, problem: string, offline: bool) {
	a := address
	p: Pin
	if p, problem, offline = pin(w, &a, until); problem != "" {
		return
	}
	left := time_left(until)
	if left <= 0 {
		return {}, fmt.tprintf("%s took too long", a.host), true
	}
	PINNED :: "pinned.invalid"
	res := run_child(
		{
			CURL,
			"-q",
			"--silent",
			"--show-error",
			"--include",
			"--compressed",
			"--globoff",
			"--noproxy",
			"*",
			"--proto",
			"=http,https",
			"--user-agent",
			CLIENT,
			"--max-time",
			fmt.tprintf("%.3f", time.duration_seconds(left)),
			"--resolve",
			fmt.tprintf("%s:%d:%s", PINNED, p.port, p.addresses),
			"--connect-to",
			fmt.tprintf("::%s:%d", PINNED, p.port),
			"--write-out",
			"%{stderr}%{redirect_url}",
			"--url",
			address_text(a),
		},
		nil,
		left + time.Second,
		MAX_PAGE,
		{stop = w.stop},
	)
	// Of a page that is too long, the first part does.
	if problem = child_problem("curl", res); problem != "" && !res.too_much {
		return {}, fmt.tprintf("%s: %s", a.host, problem), len(res.stdout) == 0 && res.start_error == ""
	}
	ok: bool
	if reply, ok = parse_reply(string(res.stdout[:min(len(res.stdout), MAX_PAGE)])); !ok {
		return {}, fmt.tprintf("%s gave no answer that can be read", a.host), false
	}
	if !res.too_much {
		reply.next = string(res.stderr)
	}
	return reply, "", false
}

// parse_reply takes the head off an answer. An answer with a status below 200
// comes before the real one.
@(private)
parse_reply :: proc(text: string) -> (reply: Reply, ok: bool) {
	rest := text
	for {
		head, _, body := strings.partition(rest, "\r\n\r\n")
		if !strings.has_prefix(head, "HTTP/") {
			return {}, false
		}
		first := strings.split_lines_iterator(&head) or_else ""
		_, _, status := strings.partition(first, " ")
		reply.status = strconv.parse_int(status[:min(3, len(status))], 10) or_return
		if reply.status < 200 {
			rest = body
			continue
		}
		for line in strings.split_lines_iterator(&head) {
			name, _, value := strings.partition(line, ":")
			if strings.equal_fold(name, "content-type") {
				type, _, _ := strings.partition(value, ";")
				reply.type = strings.to_lower(strings.trim_space(type))
			}
		}
		reply.body = body
		return reply, true
	}
}

// ---------------------------------------------------------------------------
// The pages

// read_page gets a page as a note, with its address as the path.
@(private)
read_page :: proc(w: ^Web, hit: string) -> (page: Note, problem: string) {
	address, ok := parse_address(hit)
	if !ok {
		return {}, "the search gave no address of the web"
	}
	reply: Reply
	if reply, page.path, problem, _ = get_page(w, address); problem != "" {
		return {}, problem
	}
	switch reply.type {
	case "text/html", "application/xhtml+xml":
		page.title, page.text = page_text(reply.body)
	case "text/plain":
		page.text = plain(reply.body)
	case:
		return {}, fmt.tprintf("%s gave no text", address.host)
	}
	if count_runes(page.text) < READABLE {
		return {}, fmt.tprintf("%s gave almost no text", address.host)
	}
	if page.title == "" {
		page.title = address.host
	}
	return page, ""
}

// What is left out of a page: the parts around its text, and those that a
// browser does not show.
@(private, rodata)
LEFT_OUT := []string{"nav", "header", "footer", "svg", "noscript", "template"}
// What stands in these is no HTML, up to their end.
@(private, rodata)
RAW := []string{"script", "style", "title"}

// page_text gives the title and the text of an HTML page, each on one line. It
// goes over the page once, whatever is in it. Like a browser, it leaves out
// the rest of the page after a part that has no end.
page_text :: proc(page: string) -> (title, text: string) {
	b := strings.builder_make(0, len(page) / 2)
	left_out := "" // the outermost part that is being left out
	depth := 0 // of the parts with its name
	for at := 0; at < len(page); {
		size := strings.index_byte(page[at:], '<')
		if size < 0 {
			size = len(page) - at
		}
		if left_out == "" {
			strings.write_string(&b, page[at:at + size])
		}
		at += size
		if at == len(page) {
			break
		}

		rest := page[at:]
		closes := strings.has_prefix(rest, "</")
		name := tag_name(rest[2 if closes else 1:])
		if strings.has_prefix(rest, "<!--") {
			end := strings.index(rest, "-->")
			at += end + len("-->") if end >= 0 else len(rest)
		} else if name == "" && !strings.has_prefix(rest, "<!") && !strings.has_prefix(rest, "<?") {
			if left_out == "" {
				strings.write_byte(&b, '<') // as in 1 < 2
			}
			at += 1
			continue
		} else {
			size = tag_size(rest)
			at += size
			ends_itself := strings.has_suffix(rest[:size], "/>")
			switch {
			case !closes && one_of(name, RAW) != "":
				inside := page[at:][:raw_size(page[at:], name)]
				if left_out == "" && title == "" && strings.equal_fold(name, "title") {
					unescaped, _, _ := entity.unescape_html(inside)
					title = clip(plain(unescaped), 300)
				}
				at += len(inside)
			case left_out == "":
				if !closes && !ends_itself {
					left_out = one_of(name, LEFT_OUT)
					depth = 1
				}
			case strings.equal_fold(name, left_out) && !ends_itself:
				depth += -1 if closes else 1
				if depth == 0 {
					left_out = ""
				}
			}
		}
		if left_out == "" {
			strings.write_byte(&b, ' ')
		}
	}
	unescaped, _, _ := entity.unescape_html(strings.to_string(b))
	return title, plain(unescaped)
}

@(private)
one_of :: proc(name: string, names: []string) -> string {
	for other in names {
		if strings.equal_fold(name, other) {
			return other
		}
	}
	return ""
}

// tag_name is the name at the start of text, or "" when no tag starts so.
@(private)
tag_name :: proc(text: string) -> string {
	for c, i in transmute([]u8)text {
		switch c {
		case 'a' ..= 'z', 'A' ..= 'Z':
			continue
		case '0' ..= '9', '-', ':':
			if i > 0 {
				continue
			}
		}
		return text[:i]
	}
	return text
}

// tag_size is the length of the tag at the start of text. A value in quotes
// may hold the sign that ends a tag.
@(private)
tag_size :: proc(text: string) -> int {
	quote, last: u8
	for c, i in transmute([]u8)text {
		switch {
		case quote != 0:
			if c == quote {
				quote = 0
			}
		case c == '>':
			return i + 1
		case (c == '"' || c == '\'') && last == '=':
			quote = c
		}
		if c != ' ' && c != '\t' && c != '\r' && c != '\n' {
			last = c
		}
	}
	return len(text)
}

// raw_size is the length of what stands in a script, a style or a title.
@(private)
raw_size :: proc(text, name: string) -> int {
	for at := 0; at < len(text); {
		size := strings.index(text[at:], "</")
		if size < 0 {
			break
		}
		at += size
		if strings.equal_fold(tag_name(text[at + 2:]), name) {
			return at
		}
		at += 2
	}
	return len(text)
}

// plain is a text from the web on one line, cleaned, without the marks that
// only say where a word may break, and without the end of the material
// (build_messages).
@(private)
plain :: proc(text: string) -> string {
	bare, _ := strings.replace_all(clean(text), "\u00ad", "")
	bare, _ = strings.replace_all(bare, "\u200b", "")
	bare = strings.join(strings.fields(bare), " ")
	bare, _ = strings.replace_all(bare, "</material", "< /material")
	return bare
}

// best_windows picks what fits into budget characters, best first, and at most
// two windows of one page. passages ranks them, each as a note of its own.
best_windows :: proc(question: string, pages: []Note, budget: int) -> []Passage {
	windows: [dynamic]Note
	for page in pages {
		for start := 0; start < len(page.text); {
			end := after_runes(page.text, start, WINDOW)
			window := page
			// A sign at the start would make it a heading.
			window.text = strings.trim_left(page.text[start:end], "# ")
			append(&windows, window)
			if end == len(page.text) {
				break
			}
			start = after_runes(page.text, start, WINDOW_STEP)
		}
	}
	picked: [dynamic]Passage
	per_page: map[string]int
	used := 0
	for passage in passages(question, windows[:], max(int)) {
		size := count_runes(passage.text)
		if per_page[passage.source.place] == PER_PAGE || used + size > budget {
			continue
		}
		per_page[passage.source.place] += 1
		used += size
		append(&picked, passage)
	}
	return picked[:]
}
