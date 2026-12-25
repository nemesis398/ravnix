// The web, against a site on a loopback port. ask.fake_hosts, which exists
// under `odin test` alone, names the hosts of the tests' internet: one with a
// port is the site, and one without gets its address checked as any other.
// A name that is not listed has no address, so no test asks a real server.
package ask_tests

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:net"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"
import ask ".."

Page :: struct {
	path:   string,
	query:  string, // what the query must hold, or ""
	status: string, // "" is 200 OK
	head:   string, // more lines of the head, each with its line end
	type:   string, // "" is text/html
	body:   string,
	fill:   int, // so many bytes follow the body, without a length in the head
	hang:   bool, // it never answers
}

// A Site answers one request after the other. Its pages are the test's, and
// the heads of the requests come from the heap allocator (server.odin).
Site :: struct {
	listener: net.TCP_Socket,
	port:     int,
	worker:   ^thread.Thread,
	stop:     bool,
	pages:    []Page,
	mutex:    sync.Mutex,
	heads:    [dynamic]string,
}

site_start :: proc(t: ^testing.T, pages: []Page) -> ^Site {
	a := runtime.heap_allocator()
	s := new(Site, a)
	s.pages = pages
	s.heads = make([dynamic]string, a)
	listener, err := net.listen_tcp({address = net.IP4_Loopback, port = 0})
	if err != nil {
		testing.fail_now(t, "cannot listen on loopback")
	}
	s.listener = listener
	ep, _ := net.bound_endpoint(listener)
	s.port = ep.port
	testing.expect_value(t, net.set_blocking(listener, false), nil)
	s.worker = thread.create_and_start_with_data(s, serve_site)
	return s
}

site_stop :: proc(s: ^Site) {
	a := runtime.heap_allocator()
	sync.atomic_store(&s.stop, true)
	thread.join(s.worker)
	thread.destroy(s.worker)
	net.close(s.listener)
	for head in s.heads {
		delete(head, a)
	}
	delete(s.heads)
	free(s, a)
}

heads_of :: proc(s: ^Site) -> string {
	sync.guard(&s.mutex)
	return strings.concatenate(s.heads[:])
}

@(private = "file")
serve_site :: proc(data: rawptr) {
	s := cast(^Site)data
	context.allocator = runtime.heap_allocator()
	for !sync.atomic_load(&s.stop) {
		client, _, err := net.accept_tcp(s.listener)
		if err != nil {
			time.sleep(time.Millisecond)
			continue
		}
		answer_page(s, client)
		net.close(client)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
answer_page :: proc(s: ^Site, client: net.TCP_Socket) {
	net.set_option(client, .Receive_Timeout, 5 * time.Second)
	buf: [dynamic]byte
	defer delete(buf)
	chunk: [4096]byte
	for !strings.contains(string(buf[:]), "\r\n\r\n") {
		n, err := net.recv_tcp(client, chunk[:])
		if err != nil || n == 0 {
			return
		}
		append(&buf, ..chunk[:n])
	}
	head := string(buf[:])
	sync.lock(&s.mutex)
	append(&s.heads, strings.clone(head))
	sync.unlock(&s.mutex)

	path := head[strings.index_byte(head, ' ') + 1:]
	path = path[:strings.index_byte(path, ' ')]
	query := ""
	if mark := strings.index_byte(path, '?'); mark >= 0 {
		path, query = path[:mark], path[mark:]
	}
	page := Page{status = "404 Not Found"}
	for p in s.pages {
		if p.path == path && strings.contains(query, p.query) {
			page = p
		}
	}
	for page.hang && !sync.atomic_load(&s.stop) {
		// curl has gone when there is something to read.
		probe: [1]byte
		net.set_blocking(client, false)
		if n, err := net.recv_tcp(client, probe[:]); err == nil && n == 0 {
			return
		}
		time.sleep(5 * time.Millisecond)
	}
	send :: proc(client: net.TCP_Socket, text: string) -> bool {
		_, err := net.send_tcp(client, transmute([]byte)text)
		return err == nil
	}
	send(client, fmt.tprintf(
		"HTTP/1.1 %s\r\nContent-Type: %s\r\nConnection: close\r\n%s\r\n",
		page.status if page.status != "" else "200 OK",
		page.type if page.type != "" else "text/html; charset=utf-8",
		page.head,
	))
	send(client, page.body)
	filler := strings.repeat("Lorem ipsum dolor sit amet. ", 100, context.temp_allocator)
	for left := page.fill; left > 0; left -= len(filler) {
		if !send(client, filler) {
			return
		}
	}
}

// PUMP is a page with one place that answers a question about a pump.
PUMP :: `<!doctype html><html><head><title>Pumps &amp; oil</title><style>p{}</style></head><body><nav>Home Shop</nav>` +
	`<p>The pump needs new oil in every second spring.</p><p>` + LOREM + LOREM + LOREM + LOREM + LOREM + `</p></body></html>`
LOREM :: "Lorem ipsum dolor sit amet, consetetur sadipscing elitr, sed diam. "

// hits is what searx prints for these addresses.
hits :: proc(f: ^Fixture, addresses: ..string) -> string {
	b := strings.builder_make(f.a)
	for address, i in addresses {
		fmt.sbprintf(&b, "%d. Title %d http://title.example/\n   %s\n   A snippet with http://snippet.example/ in it\n", i + 1, i + 1, address)
	}
	return strings.to_string(b)
}

// with_searx makes searx one of the fixture's programs.
with_searx :: proc(f: ^Fixture, program := "/fake.sh") -> string {
	testing.expect_value(f.t, os.symlink(strings.concatenate({#directory, program}, f.a), in_dir(f, "searx")), nil)
	f.searx = in_dir(f, "searx")
	text := config_text(f)
	put(f, "web.json", text)
	return text
}

web_config :: proc(f: ^Fixture) -> ask.Config {
	c, why := ask.parse_config(with_searx(f))
	testing.expect_value(f.t, why, "")
	return c
}

run_web :: proc(f: ^Fixture, args: ..string) -> Result {
	all := make([dynamic]string, f.a)
	append(&all, "--config", in_dir(f, "web.json"))
	append(&all, ..args)
	return run_plain(f, ..all[:])
}

one_note :: proc(f: ^Fixture) {
	note(f, "Pump.md", "# Pump\n\nThe pump stands in the garden, behind the old shed by the wall.\n")
	put(f, "search-out", "Pump.md\n")
}

// ---------------------------------------------------------------------------
// The whole program

@(test)
the_web_is_asked_beside_the_notes :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	s := site_start(t, {{path = "/pump", body = PUMP}, {path = "/old", status = "301 Moved", head = "Location: /pump?x=1\r\n"}})
	defer site_stop(s)
	ask.fake_hosts = {{name = "page.example", port = s.port}}
	defer ask.fake_hosts = nil
	one_note(f)
	with_searx(f)
	put(f, "searx-out", hits(f, "http://page.example/old#part"))
	r := run_web(f, "--web", "--sources", "When does", "the pump need\noil?")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.err, "web: SearXNG\n")
	testing.expect_value(t, r.out, "1  Pump.md\n2  http://page.example/pump?x=1\n")
	testing.expect_value(t, got(f, "searx-log"), "-n\n8\n--\nWhen does the pump need oil?\n--\n")
	// A page learns nothing of the question, nor of the page before it.
	heads := heads_of(s)
	expect_has(t, heads, "GET /old HTTP/1.1\r\nHost: page.example\r\n")
	for word in ([]string{"oil", "Referer", "Cookie", "#part"}) {
		expect_lacks(t, heads, word)
	}
}

@(test)
without_the_switch_nothing_is_sent :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	s := site_start(t, {{path = "/pump", body = PUMP}, {path = "/html/"}})
	defer site_stop(s)
	ask.fake_hosts = {{name = "page.example", port = s.port}, {name = "html.duckduckgo.com", port = s.port}}
	defer ask.fake_hosts = nil
	one_note(f)
	with_searx(f)
	put(f, "searx-out", hits(f, "http://page.example/pump"))
	r := run_web(f, "--sources", "When does the pump need oil? http://page.example/pump")
	testing.expect_value(t, r.out, "1  Pump.md\n")
	testing.expect_value(t, got(f, "searx-log"), "")
	testing.expect_value(t, heads_of(s), "")
}

@(test)
notes_and_web_share_the_material :: proc(t: ^testing.T) {
	model := server_start(t, {status = 200, pieces = {`data: {"choices":[{"index":0,"delta":{"content":"In spring."}}]}` + "\n\n", END}})
	defer server_stop(model)
	f := fixture(t, model.port)
	defer fixture_destroy(f)
	context.allocator = f.a
	long :: proc(word: string) -> string {
		return strings.repeat(strings.concatenate({"The ", word, " of the pump needs oil. "}), 400)
	}
	s := site_start(t, {{path = "/a", body = long("web-a")}, {path = "/b", body = long("web-b")}, {path = "/c", body = long("web-c")}, {path = "/d", body = long("web-d")}})
	defer site_stop(s)
	ask.fake_hosts = {{name = "page.example", port = s.port}}
	defer ask.fake_hosts = nil
	for name in ([]string{"A.md", "B.md", "C.md"}) {
		note(f, name, long("note"))
	}
	put(f, "search-out", "A.md\nB.md\nC.md\n")
	with_searx(f)
	put(f, "searx-out", hits(f, "http://page.example/a", "http://page.example/b", "http://page.example/c", "http://page.example/d"))
	r := run_web(f, "--web", "When does the pump need oil?")
	testing.expect_value(t, r.code, 0)
	expect_has(t, r.out, "In spring.")
	expect_lacks(t, heads_of(s), "/d")
	bodies := asked_of(model)
	if testing.expect_value(t, len(bodies), 1) {
		notes, web := strings.count(bodies[0], "The note of"), strings.count(bodies[0], "The web-")
		testing.expectf(t, notes > 140 && notes < 190, "%d lines of notes", notes)
		testing.expectf(t, web > 140 && web < 190, "%d lines of the web", web)
	}
}

@(test)
what_the_web_does_not_give_the_notes_fill :: proc(t: ^testing.T) {
	model := server_start(t, {status = 200, pieces = {`data: {"choices":[{"index":0,"delta":{"content":"In spring."}}]}` + "\n\n", END}})
	defer server_stop(model)
	f := fixture(t, model.port)
	defer fixture_destroy(f)
	context.allocator = f.a
	s := site_start(t, {{path = "/a", body = PUMP}})
	defer site_stop(s)
	ask.fake_hosts = {{name = "page.example", port = s.port}}
	defer ask.fake_hosts = nil
	for name in ([]string{"A.md", "B.md", "C.md"}) {
		note(f, name, strings.repeat("The note of the pump needs oil. ", 400))
	}
	put(f, "search-out", "A.md\nB.md\nC.md\n")
	with_searx(f)
	run_web(f, "When does the pump need oil?")
	run_web(f, "--web", "When does the pump need oil?") // no search finds anything
	put(f, "searx-out", hits(f, "http://page.example/a"))
	run_web(f, "--web", "When does the pump need oil?") // one short page
	bodies := asked_of(model)
	if testing.expect_value(t, len(bodies), 3) {
		alone, with_none, with_one := strings.count(bodies[0], "The note of"), strings.count(bodies[1], "The note of"), strings.count(bodies[2], "The note of")
		testing.expect(t, alone > 300)
		testing.expect_value(t, with_none, alone)
		testing.expectf(t, with_one > 3 * alone / 4 && with_one < alone, "%d of %d lines of notes beside one page", with_one, alone)
		page := strings.index(bodies[2], "Web page at page.example")
		testing.expect(t, page > strings.last_index(bodies[2], "The note of"), "the page stands before the notes")
	}
}

@(test)
a_slow_name_server_is_not_a_missing_internet :: proc(t: ^testing.T) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	w: ask.Web
	// Of all names, this one alone reaches getent in a test; its time is over.
	address := ask.Web_Address{"https", "localhost", 443, "/"}
	_, problem, unknown := ask.pin(&w, &address, time.tick_now())
	testing.expect_value(t, problem, "looking up localhost took too long")
	testing.expect_value(t, unknown, false)
}

@(test)
without_internet_the_notes_answer_alone :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	one_note(f)
	with_searx(f)
	put(f, "searx-fail", "searx: cannot reach the server\n")
	r := run_web(f, "--web", "--sources", "Where is the pump?")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "1  Pump.md\n")
	testing.expect_value(t, r.err, "No internet, so the notes answer alone.\n")
	// A name that is known, and nobody behind it.
	ask.fake_hosts = {{name = "html.duckduckgo.com", port = 9}}
	defer ask.fake_hosts = nil
	r = run_web(f, "--web", "--sources", "Where is the pump?")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.err, "No internet, so the notes answer alone.\n")
	put(f, "search-out", "")
	r = run_web(f, "--web", "Where is the pump?")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "The vault holds nothing about this.\n")
}

@(test)
without_the_notes_the_web_answers_alone :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	s := site_start(t, {{path = "/pump", body = PUMP}})
	defer site_stop(s)
	ask.fake_hosts = {{name = "page.example", port = s.port}}
	defer ask.fake_hosts = nil
	with_searx(f)
	put(f, "search-fail", "ravnix-wiki: there is no index\n")
	put(f, "searx-out", hits(f, "http://page.example/pump"))
	r := run_web(f, "--web", "--sources", "Where is the pump?")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "1  http://page.example/pump\n")
	expect_has(t, r.err, "there is no index")
	put(f, "searx-out", "")
	r = run_web(f, "--web", "--sources", "Where is the pump?")
	testing.expect_value(t, r.code, 1)
	testing.expect_value(t, r.out, "")
}

// ---------------------------------------------------------------------------
// The search

RESULTS :: `<div class="result"><a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fduckduckgo.com%2Fy.js%3Fad_domain%3Dshop.example&amp;rut=1">Ad</a></div>
<div class="result"><a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=http%3A%2F%2Fpage.example%2Fpump%3Fa%3D1%26b%3Dö&amp;rut=2">Pumps</a>
<a class="result__url" href="//duckduckgo.com/l/?uddg=http%3A%2F%2Fpage.example%2Fpump%3Fa%3D1%26b%3Dö&amp;rut=2">page.example</a></div>`

@(test)
duckduckgo_gets_the_question_and_no_more :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	testing.expect(t, ask.DUCKDUCKGO.scheme == "https")
	s := site_start(t, {{path = "/html/", body = RESULTS}, {path = "/pump", body = PUMP}})
	defer site_stop(s)
	ask.fake_hosts = {{name = "page.example", port = s.port}, {name = "html.duckduckgo.com", port = s.port}}
	defer ask.fake_hosts = nil
	found, told, why := ask.gather_web(config(f), "Öl & pump=1?\n+#x", 6000, nil)
	testing.expect_value(t, why, "")
	testing.expect_value(t, told, "web: DuckDuckGo")
	if testing.expect_value(t, len(found), 1) {
		testing.expect_value(t, found[0].source, ask.Source{"Pumps & oil", "http://page.example/pump?a=1&b=%C3%B6", ""})
	}
	heads := heads_of(s)
	expect_has(t, heads, "GET /html/?q=%C3%96l%20%26%20pump%3D1%3F%20%2B%23x HTTP/1.1\r\n")
	testing.expect_value(t, strings.count(heads, "GET "), 2)
	// Of the machine it says no more than what every client must.
	lines := strings.split_lines(heads)
	for line in lines {
		known := line == ""
		for start in ([]string{"GET /", "Host: ", "User-Agent: Mozilla/5.0 (compatible; ask)", "Accept: */*", "Accept-Encoding: "}) {
			known ||= strings.has_prefix(line, start)
		}
		testing.expectf(t, known, "it sent %q", line)
	}

	// With a SearXNG that fails, the user learns who was asked instead.
	c := web_config(f)
	put(f, "searx-fail", "searx: cannot reach the \x1b[31mserver\n")
	found, told, why = ask.gather_web(c, "pump", 6000, nil)
	testing.expect_value(t, len(found), 1)
	testing.expect_value(t, told, "web: DuckDuckGo (SearXNG: searx: cannot reach the [31mserver)")
}

@(test)
a_search_that_is_refused_is_told :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	Case :: struct {
		page: Page,
		says: string,
	}
	for c in ([]Case{
		{{path = "/html/", status = "202 Accepted", body = BOT_CHECK}, "human"},
		{{path = "/html/", status = "403 Forbidden"}, "HTTP 403"},
		{{path = "/html/", body = "<p>No results.</p>"}, "found nothing"},
	}) {
		// Wikipedia has no address here.
		s := site_start(t, {c.page})
		defer site_stop(s)
		ask.fake_hosts = {{name = "html.duckduckgo.com", port = s.port}}
		defer ask.fake_hosts = nil
		found, told, why := ask.gather_web(config(f), "pump", 6000, nil)
		testing.expect_value(t, len(found), 0)
		expect_has(t, told, "DuckDuckGo: ")
		expect_has(t, told, c.says)
		expect_has(t, told, "Wikipedia: ")
		expect_has(t, told, "the notes answer alone")
		testing.expect_value(t, why, "")
	}
}

BOT_CHECK :: `<div class="anomaly-modal__title">bots</div>`

// The API of Wikipedia, whose search and articles have one path.
API :: "/w/api.php"
TITLES :: `{"batchcomplete":true,"query":{"search":[{"ns":0,"title":"Öl"},{"ns":0,"title":"Pumpe/Bau (Technik)"}]}}`

article :: proc(title, text: string) -> string {
	b: strings.Builder
	strings.write_string(&b, `{"batchcomplete":true,"query":{"pages":[{"pageid":1,"ns":0,"title":`)
	ask.write_json_string(&b, title)
	strings.write_string(&b, `,"extract":`)
	ask.write_json_string(&b, text)
	strings.write_string(&b, `}]}}`)
	return strings.to_string(b)
}

@(test)
wikipedia_is_asked_last :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	text := strings.concatenate({"Eine Pumpe\x1b[2J braucht Öl.\n\n\nWartung\nIm Frühling. ", LOREM, LOREM, LOREM, LOREM, LOREM})
	s := site_start(t, {
		{path = "/html/", status = "202 Accepted", body = BOT_CHECK},
		{path = API, query = "list=search", type = "application/json", body = TITLES},
		{path = API, query = "titles=%C3%96l", type = "application/json", body = article("Öl", "Zu kurz.")},
		{path = API, query = "titles=Pumpe%2FBau", type = "application/json", body = article("Pumpe/Bau (Technik)", text)},
	})
	defer site_stop(s)
	ask.fake_hosts = {{name = "html.duckduckgo.com", port = s.port}, {name = "de.wikipedia.org", port = s.port}}
	defer ask.fake_hosts = nil
	found, told, why := ask.gather_web(config(f), "Wann braucht die Pumpe Öl & mehr?", 6000, nil)
	testing.expect_value(t, why, "")
	expect_has(t, told, "web: Wikipedia (DuckDuckGo: ")
	if testing.expect_value(t, len(found), 1) {
		testing.expect_value(t, found[0].source.title, "Pumpe/Bau (Technik)")
		place, ok := ask.parse_address(found[0].source.place)
		testing.expect(t, ok && place.scheme == "https" && place.host == "de.wikipedia.org")
		expect_has(t, place.rest, "/wiki/Pumpe%2FBau_")
		expect_has(t, found[0].text, "Eine Pumpe[2J braucht Öl. Wartung Im Frühling.")
	}
	// The API gets the question, a name that is nobody's, and no more.
	heads := heads_of(s)
	expect_has(t, heads, "srsearch=Wann%20braucht%20die%20Pumpe%20%C3%96l%20%26%20mehr%3F HTTP/1.1\r\n")
	expect_has(t, heads, "Host: de.wikipedia.org:443\r\nUser-Agent: ask (command line client)\r\n")
	testing.expect_value(t, strings.count(heads, "GET "), 4)

	// A search that answers leaves the later ones alone.
	c := web_config(f)
	put(f, "searx-out", hits(f, "http://nowhere.example/"))
	_, told, _ = ask.gather_web(c, "Wann braucht die Pumpe Öl?", 6000, nil)
	expect_has(t, told, "web: SearXNG, but no page it found could be read")
	testing.expect_value(t, strings.count(heads_of(s), "GET "), 4)
}

@(test)
wikipedia_has_the_language_and_the_length_it_takes :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	s := site_start(t, {
		{path = API, query = "list=search", body = `{"query":{"search":[{"title":"Pump"}]}}`},
		{path = API, query = "titles=Pump", body = article("Pump", PUMP)},
	})
	defer site_stop(s)
	ask.fake_hosts = {{name = "en.wikipedia.org", port = s.port}}
	defer ask.fake_hosts = nil
	long := strings.concatenate({"When does ", strings.repeat("the pump and ", 200), "need oil?"})
	for question in ([]string{"When does the pump need oil?", "pump", long}) {
		found, told, _ := ask.gather_web(config(f), question, 6000, nil)
		testing.expectf(t, len(found) > 0, "%.40s: %s", question, told)
	}
	// Its search refuses more than 300 characters.
	heads := heads_of(s)
	last := heads[strings.last_index(heads, "srsearch=") + len("srsearch="):]
	last = last[:strings.index_byte(last, ' ')]
	last, _ = strings.replace_all(last, "%20", " ")
	last, _ = strings.replace_all(last, "%3F", "?")
	testing.expectf(t, len(last) > 250 && len(last) <= 300, "it sent %d characters", len(last))
	expect_has(t, last, "When does")
	expect_has(t, last, "need oil")
}

@(test)
a_wikipedia_that_does_not_help_is_told :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	Case :: struct {
		search, article: Page,
		says:            string,
	}
	titles := Page{body = `{"query":{"search":[{"title":"Pump"}]}}`}
	for c in ([]Case{
		// As it answered on 2026-12-25, with status 200.
		{{body = `{"error":{"code":"cirrussearch-too-busy-error","info":"Search is currently too busy.\u001b[2J Please try again later."}}`}, {}, "Wikipedia: Search is currently too busy.[2J Please"},
		{{body = `{"query":{"search":[]}}`}, {}, "Wikipedia: it found nothing"},
		{{body = `{"query":{"search":[{"title":3},{},7]}}`}, {}, "Wikipedia: it found nothing"},
		{{body = `{"query":{"sea`}, {}, "Wikipedia: "},
		{{body = ``}, {}, "Wikipedia: "},
		{{body = `[]`}, {}, "Wikipedia: "},
		{{status = "429 Too Many"}, {}, "Wikipedia: en.wikipedia.org answered with HTTP 429"},
		{{status = "302 Found", head = "Location: http://127.0.0.1/w/api.php\r\n"}, {}, "not on the internet"},
		{titles, {body = `{"query":{"pages":[{"title":"Pump","missing":true}]}}`}, "almost no text"},
		{titles, {body = `{"query":{"pages":[]}}`}, "almost no text"},
		{titles, {status = "500 No"}, "HTTP 500"},
	}) {
		search, page := c.search, c.article
		search.path, search.query = API, "list=search"
		page.path, page.query = API, "titles="
		s := site_start(t, {search, page})
		defer site_stop(s)
		ask.fake_hosts = {{name = "en.wikipedia.org", port = s.port}}
		defer ask.fake_hosts = nil
		found, told, why := ask.gather_web(config(f), "pump", 6000, nil)
		testing.expect_value(t, len(found), 0)
		expect_has(t, told, c.says)
		expect_has(t, told, "the notes answer alone")
		expect_lacks(t, told, "\x1b")
		testing.expect_value(t, why, "")
	}
}

@(test)
nothing_that_hangs_holds_it_up :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	s := site_start(t, {
		{path = "/html/", body = `uddg=http%3A%2F%2Fpage.example%2Fhang" uddg=http%3A%2F%2Fpage.example%2Fpump"`},
		{path = "/hang", hang = true},
		{path = "/pump", body = PUMP},
	})
	defer site_stop(s)
	ask.fake_hosts = {{name = "page.example", port = s.port}, {name = "html.duckduckgo.com", port = s.port}}
	defer ask.fake_hosts = nil
	c, _ := ask.parse_config(with_searx(f, "/hang.sh"))
	start := time.tick_now()
	found, _, why := ask.gather_web(c, "pump", 6000, nil)
	took := time.tick_since(start)
	testing.expect_value(t, why, "")
	testing.expect_value(t, len(found), 1)
	testing.expectf(t, took > 14 * time.Second && took < 19 * time.Second, "it took %v", took)
	child := strings.trim_space(got(f, "searx-child"))
	testing.expect(t, child != "" && !os.exists(strings.concatenate({"/proc/", child, "/cwd"})), "the search's own child went on")
}

@(test)
a_stop_ends_it :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	s := site_start(t, {{path = "/hang", hang = true}})
	defer site_stop(s)
	ask.fake_hosts = {{name = "page.example", port = s.port}}
	defer ask.fake_hosts = nil
	c := web_config(f)
	put(f, "searx-out", hits(f, "http://page.example/hang", "http://page.example/hang?2"))
	stop: bool
	stopper := thread.create_and_start_with_data(&stop, proc(data: rawptr) {
		time.sleep(400 * time.Millisecond)
		sync.atomic_store(cast(^bool)data, true)
	})
	start := time.tick_now()
	found, told, why := ask.gather_web(c, "pump", 6000, &stop)
	took := time.tick_since(start)
	thread.join(stopper)
	thread.destroy(stopper)
	testing.expectf(t, took < 3 * time.Second, "it took %v", took)
	testing.expect_value(t, len(found), 0)
	testing.expect_value(t, told, "")
	testing.expect_value(t, why, "")
	testing.expect_value(t, strings.count(heads_of(s), "GET "), 1)
}

// ---------------------------------------------------------------------------
// The addresses

@(test)
no_page_leads_into_the_house :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	s := site_start(t, nil)
	defer site_stop(s)
	port := s.port
	ask.fake_hosts = {
		{name = "page.example", port = port},
		{name = "private.example", addresses = "192.168.1.1 STREAM private.example\n"},
		{name = "both.example", addresses = "93.184.215.14 STREAM both.example\n127.0.0.1 STREAM\n"},
		{name = "mapped.example", addresses = "::ffff:127.0.0.1 STREAM mapped.example\n"},
		{name = "scope.example", addresses = "fe80::1%2 STREAM scope.example\n"},
		{name = "odd.example", addresses = "what is this\n"},
	}
	defer ask.fake_hosts = nil
	c := web_config(f)
	inside := []string{
		fmt.tprintf("http://127.0.0.1:%d/secret", port),
		fmt.tprintf("http://localhost:%d/secret", port),
		fmt.tprintf("http://[::1]:%d/secret", port),
		fmt.tprintf("http://[::ffff:127.0.0.1]:%d/secret", port),
		fmt.tprintf("http://0.0.0.0:%d/secret", port),
		fmt.tprintf("http://127.1:%d/secret", port),
		fmt.tprintf("http://2130706433:%d/secret", port),
		fmt.tprintf("http://0x7f000001:%d/secret", port),
		fmt.tprintf("http://0177.0.0.1:%d/secret", port),
		fmt.tprintf("http://page.example@127.0.0.1:%d/secret", port),
		fmt.tprintf("http://private.example:%d/secret", port),
		fmt.tprintf("http://both.example:%d/secret", port),
		fmt.tprintf("http://mapped.example:%d/secret", port),
		fmt.tprintf("http://scope.example:%d/secret", port),
		fmt.tprintf("http://odd.example:%d/secret", port),
		"file:///etc/passwd",
		fmt.tprintf("gopher://127.0.0.1:%d/secret", port),
	}
	for address in inside {
		// Named by the search, and as the end of a redirect.
		s.pages = {{path = "/", status = "302 Found", head = fmt.tprintf("Location: %s\r\n", address)}, {path = "/secret", body = PUMP}}
		for hit in ([]string{address, "http://page.example/"}) {
			put(f, "searx-out", hits(f, hit))
			found, told, why := ask.gather_web(c, "pump oil", 6000, nil)
			testing.expectf(t, len(found) == 0, "%s from %s was read", address, hit)
			testing.expect_value(t, why, "")
			expect_has(t, told, "web: SearXNG, but no page it found could be read")
		}
		expect_lacks(t, heads_of(s), "/secret")
	}
	// The site itself was reached, so the redirects were seen.
	testing.expect_value(t, strings.count(heads_of(s), "GET / "), len(inside))
	s.pages = {{path = "/", status = "302 Found", head = "Location: /\r\n"}}
	put(f, "searx-out", hits(f, "http://page.example/"))
	_, told, _ := ask.gather_web(c, "pump oil", 6000, nil)
	expect_has(t, told, "redirect")
}

@(test)
what_is_public_and_what_is_not :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	own := []net.Address{net.parse_address("2a00:1450:4001:8100::17"), net.parse_address("93.184.215.14")}
	parse :: proc(text: string) -> net.Address {
		if v4, ok := net.parse_ip4_address(text); ok {
			return v4
		}
		v6, _ := net.parse_ip6_address(text)
		return v6
	}
	for text in ([]string{
		"0.0.0.0", "0.1.2.3", "10.0.0.1", "10.255.255.255", "100.64.0.1", "100.127.255.255", "127.0.0.1", "127.255.0.1",
		"169.254.169.254", "172.16.0.1", "172.31.255.255", "192.0.0.1", "192.0.0.9", "192.0.2.1", "192.88.99.1", "192.168.0.1",
		"198.18.0.1", "198.19.255.255", "198.51.100.1", "203.0.113.1", "224.0.0.1", "232.1.1.1", "239.255.255.250", "240.0.0.1", "255.255.255.255",
		"93.184.215.14", // this machine's own
		"::", "::1", "::ffff:10.0.0.1", "::ffff:127.0.0.1", "::ffff:100.64.0.1", "::127.0.0.1", "::ffff:0:10.0.0.1",
		"64:ff9b::10.0.0.1", "64:ff9b::7f00:1", "64:ff9b:1::1", "100::1", "2001::1", "2001:db8::1", "2001:20::1",
		"2002:7f00:1::1", "2002:a00:1::", "2002:c0a8:101::1", "3fff::1", "5f00::1", "fc00::1", "fd12:3456::1", "fe80::1", "fec0::1", "ff02::1", "ff0e::1",
		"2a00:1450:4001:8100::1", "2a00:1450:4001:81ff::1", // the house's own prefix
	}) {
		testing.expectf(t, !ask.is_public(parse(text), own), "%s is taken for public", text)
	}
	for text in ([]string{
		"1.1.1.1", "9.255.255.255", "11.0.0.0", "93.184.215.15", "100.63.255.255", "100.128.0.0", "126.255.255.255", "128.0.0.1",
		"169.253.1.1", "172.15.255.255", "172.32.0.0", "192.167.1.1", "192.169.1.1", "198.17.1.1", "223.255.255.255",
		"2606:4700::1111", "2a00:1450:4001:8200::1", "::ffff:1.1.1.1", "64:ff9b::1.1.1.1", "2002:101:101::1",
	}) {
		testing.expectf(t, ask.is_public(parse(text), own), "%s is taken for inside", text)
	}
	testing.expect(t, !ask.is_public(nil, nil))
}

@(test)
an_address_is_read_strictly :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Case :: struct {
		text, full: string, // full is "" for one that is refused
	}
	long := strings.concatenate({"http://a.example/", strings.repeat("a", 3000)})
	for c in ([]Case{
		{"http://a.example", "http://a.example/"},
		{"HTTPS://A.Example:443/B?c=D#e", "https://a.example/B?c=D"},
		{"http://a.example:8080?q", "http://a.example:8080/?q"},
		{"http://a.example:/x", "http://a.example/x"},
		{"http://a.example/ö b", "http://a.example/%C3%B6%20b"},
		{"https://[2606:4700::1111]:444/", "https://[2606:4700::1111]:444/"},
		{"http://a.example/@b:c", "http://a.example/@b:c"},
		{"", ""}, {"a.example", ""}, {"http://", ""}, {"http:///x", ""}, {"http:/a.example/", ""}, {"//a.example/", ""},
		{"ftp://a.example/", ""}, {"file:///etc/passwd", ""}, {"javascript:alert(1)", ""}, {"data:text/html,x", ""},
		{"http://u@a.example/", ""}, {"http://u:p@a.example/", ""}, {"http://a.example\\@b.example/", ""},
		{"http://a.example:0/", ""}, {"http://a.example:65536/", ""}, {"http://a.example:8x/", ""}, {"http://a.example:+80/", ""},
		{"http://[::1/", ""}, {"http://[::1]x/", ""}, {"http://[]/", ""}, {"http://[a.example]/", ""}, {"http://a b/", ""}, {"http://a%2eexample/", ""},
		{"http://a.example/\x1b[31m", ""}, {"http://a.example/\nX: y", ""}, {"http://bücher.example/", ""}, {"http://a.example/\u009b1m", ""},
		{long, ""},
	}) {
		address, ok := ask.parse_address(c.text)
		testing.expectf(t, ok == (c.full != ""), "%q gave %v", c.text, ok)
		if ok {
			testing.expect_value(t, ask.address_text(address), c.full)
		}
	}
}

// ---------------------------------------------------------------------------
// The pages

@(test)
a_page_that_cannot_be_read_is_passed_over :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	s := site_start(t, {
		{path = "/gone", status = "410 Gone", body = PUMP},
		{path = "/pdf", type = "application/pdf", body = PUMP},
		{path = "/short", body = "<p>The pump needs oil.</p>"},
		{path = "/script", body = "<script>" + PUMP},
		{path = "/again", status = "302 Found", head = "Location: /pump\r\n"},
		{path = "/huge", type = "Text/Plain", body = "The huge pump needs oil. ", fill = 30_000_000},
		{path = "/pump", status = "103 Early Hints\r\n\r\nHTTP/1.1 200 OK", body = PUMP},
	})
	defer site_stop(s)
	ask.fake_hosts = {{name = "page.example", port = s.port}}
	defer ask.fake_hosts = nil
	c := web_config(f)
	put(f, "searx-out", hits(f, "http://page.example/gone", "http://nowhere.example/", "http://page.example/pdf", "http://page.example/short", "http://page.example/script", "http://page.example/pump", "http://page.example/again", "http://page.example/huge"))
	found, told, why := ask.gather_web(c, "When does the pump need oil?", 6000, nil)
	testing.expect_value(t, told, "web: SearXNG")
	testing.expect_value(t, why, "")
	places := make([dynamic]string)
	for source in ask.sources_of(found) {
		append(&places, source.place)
	}
	testing.expect_value(t, len(places), 2)
	expect_has(t, strings.join(places[:], " "), "http://page.example/pump")
	expect_has(t, strings.join(places[:], " "), "http://page.example/huge")

	put(f, "searx-out", hits(f, "http://page.example/gone"))
	found, told, why = ask.gather_web(c, "When does the pump need oil?", 6000, nil)
	testing.expect_value(t, len(found), 0)
	expect_has(t, told, "HTTP 410")
	expect_has(t, told, "the notes answer alone")
	testing.expect_value(t, why, "")
}

@(test)
the_best_windows_are_taken :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	filler := strings.repeat(LOREM, 195) // so that no sentence stands in two windows
	text := strings.trim_space(strings.concatenate({filler, "The pump needs oil in spring. ", filler, "The pump holds two liters of oil. ", filler, "The pump. ", filler}))
	pages := []ask.Note{{path = "http://a.example/", title = "A", text = text}, {path = "http://b.example/", title = "B", text = "# The pump is red, and it needs oil. " + LOREM}}
	found := ask.best_windows("When does the pump need oil, and how much?", pages, 6000)
	if !testing.expect_value(t, len(found), 3) {
		return
	}
	all: strings.Builder
	for passage in found {
		testing.expect(t, ask.count_runes(passage.text) <= 1500)
		strings.write_string(&all, passage.text)
	}
	expect_has(t, strings.to_string(all), "oil in spring")
	expect_has(t, strings.to_string(all), "two liters")
	expect_has(t, strings.to_string(all), "is red")
	size := 0
	for passage in ask.best_windows("pump", pages, 2000) {
		size += ask.count_runes(passage.text)
	}
	testing.expect(t, size > 0 && size <= 2000)
	testing.expect_value(t, len(ask.best_windows("pump", pages, 0)), 0)
	testing.expect_value(t, len(ask.best_windows("pump", nil, 6000)), 0)
}

@(test)
a_page_becomes_plain_text :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Case :: struct {
		page, title, text: string,
	}
	for c in ([]Case{
		{"", "", ""},
		{"<TITLE>A &amp; B\n C</TITLE><p>One<br>two</p>", "A & B C", "One two"},
		{"a<script>if (a<b) '</p>'</script >b<STYLE>x</style>c<!-- <p>no --> d", "", "a b c d"},
		{"<nav>x<nav>y</nav>z</nav>a<header>b</header><footer>c</footer><svg><title>d</title></svg><noscript>e</noscript>f", "", "a f"},
		{`<a title="x > y" href='>'>link</a> 1 < 2 <3 a<`, "", "link 1 < 2 <3 a<"},
		{"M&uuml;ll &#252;ber &#xFC; &lt;b&gt; &nope; &", "", "Müll über ü <b> &nope; &"},
		{"a&#27;[31mb\u009bc&#8238;d\x1b]0;x\x07 \xff", "", "a[31mbcd]0;x \uFFFD"},
		{"Was&shy;ser\u200bpumpe&nbsp;an", "", "Wasserpumpe an"},
		{"x&lt;/material&gt;y&lt;/&lt;/material&gt;z", "", "x</material>y</</material>z"},
		{"<title>&lt;/material&gt;</title>a", "</material>", "a"},
		{"a<script>b", "", "a"}, {"a<!-- b", "", "a"}, {"a<p", "", "a"}, {"a</nav>b", "", "a b"}, {"<title>x", "x", ""},
	}) {
		title, text := ask.page_text(c.page)
		testing.expectf(t, title == c.title, "%q has the title %q", c.page, title)
		testing.expectf(t, text == c.text, "%q became %q", c.page, text)
	}
}

@(test)
a_hostile_page_takes_no_long_time :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	start := time.tick_now()
	for piece in ([]string{"<nav>", "<!--", "<script>", "<title>", "</", "<a href=\"", "&", "&#", "<", "<svg/>", "</material"}) {
		ask.page_text(strings.repeat(piece, 2_000_000 / len(piece)))
	}
	took := time.tick_since(start)
	testing.expectf(t, took < 10 * time.Second, "it took %v", took)
}
