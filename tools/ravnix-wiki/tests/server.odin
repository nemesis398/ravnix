// The stand-in for the server of the model: an HTTP server on a loopback port
// that records what it is asked and answers from a script.
//
// Everything the server's thread owns is allocated with the heap allocator,
// not the test's, so the tracking allocator of a test never sees a pointer
// that crossed a thread.
package ravnix_wiki_tests

import "base:runtime"
import "core:fmt"
import "core:net"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"

// One answer of the script. The request that is nth takes the nth reply, and
// the last reply stays for every request after that.
Reply :: struct {
	status: int,
	body:   string,
	header: string, // one more header line, without its end
	hang:   bool, // read the request and say nothing until the server stops
	delay:  time.Duration, // before the answer
}

Request :: struct {
	line: string, // METHOD TARGET VERSION
	head: string, // the header lines, names in lower case
	body: string,
}

Server :: struct {
	listener: net.TCP_Socket,
	port:     int,
	worker:   ^thread.Thread,
	stop:     bool,
	script:   []Reply,
	mutex:    sync.Mutex,
	requests: [dynamic]Request,
	held:     [dynamic]net.TCP_Socket,
}

server_start :: proc(t: ^testing.T, script: []Reply) -> ^Server {
	a := runtime.heap_allocator()
	s := new(Server, a)
	s.script = script
	s.requests = make([dynamic]Request, a)
	s.held = make([dynamic]net.TCP_Socket, a)
	listener, err := net.listen_tcp({address = net.IP4_Loopback, port = 0})
	if !testing.expectf(t, err == nil, "cannot listen on loopback: %v", err) {
		return s
	}
	s.listener = listener
	ep, _ := net.bound_endpoint(listener)
	s.port = ep.port
	testing.expect_value(t, net.set_blocking(listener, false), nil)
	s.worker = thread.create_and_start_with_data(s, serve)
	return s
}

server_stop :: proc(s: ^Server) {
	a := runtime.heap_allocator()
	sync.atomic_store(&s.stop, true)
	if s.worker != nil {
		thread.join(s.worker)
		thread.destroy(s.worker)
	}
	net.close(s.listener)
	for c in s.held {
		net.close(c)
	}
	delete(s.held)
	for r in s.requests {
		delete(r.line, a)
		delete(r.head, a)
		delete(r.body, a)
	}
	delete(s.requests)
	free(s, a)
}

// silent_port is a port nothing listens on: the server that is down. The socket
// holds the port until the caller closes it, or the server of another test
// could take it.
silent_port :: proc(t: ^testing.T) -> (port: int, socket: net.TCP_Socket) {
	any, err := net.create_socket(.IP4, .TCP)
	testing.expect_value(t, err, nil)
	socket = any.(net.TCP_Socket)
	testing.expect_value(t, net.bind(socket, {address = net.IP4_Loopback, port = 0}), nil)
	ep, _ := net.bound_endpoint(socket)
	return ep.port, socket
}

@(private = "file")
serve :: proc(data: rawptr) {
	s := cast(^Server)data
	context.allocator = runtime.heap_allocator()
	for !sync.atomic_load(&s.stop) {
		client, _, err := net.accept_tcp(s.listener)
		if err != nil {
			time.sleep(time.Millisecond)
			continue
		}
		if !answer_one(s, client) {
			net.close(client)
		}
	}
}

@(private = "file")
answer_one :: proc(s: ^Server, client: net.TCP_Socket) -> (keep: bool) {
	net.set_option(client, .Receive_Timeout, 5 * time.Second)
	buf: [dynamic]byte
	defer delete(buf)
	chunk: [4096]byte
	head_end := -1
	for head_end < 0 {
		n, err := net.recv_tcp(client, chunk[:])
		if err != nil || n == 0 {
			return
		}
		append(&buf, ..chunk[:n])
		head_end = strings.index(string(buf[:]), "\r\n\r\n")
	}
	head := string(buf[:head_end])
	line_end := strings.index(head, "\r\n")
	b := strings.builder_make()
	length := 0
	rest := head[line_end + 2:]
	for h in strings.split_iterator(&rest, "\r\n") {
		colon := strings.index_byte(h, ':')
		if colon < 0 {
			continue
		}
		name := strings.to_lower(h[:colon])
		defer delete(name)
		value := strings.trim_space(h[colon + 1:])
		fmt.sbprintf(&b, "%s: %s\n", name, value)
		if name == "content-length" {
			length, _ = strconv.parse_int(value)
		}
	}
	// What the request asks for is cloned before the buffer grows.
	request := Request {
		line = strings.clone(head[:line_end]),
		head = strings.to_string(b),
	}
	for len(buf) - head_end - 4 < length {
		n, err := net.recv_tcp(client, chunk[:])
		if err != nil || n == 0 {
			break
		}
		append(&buf, ..chunk[:n])
	}
	request.body = strings.clone(string(buf[head_end + 4:]))

	sync.lock(&s.mutex)
	index := len(s.requests)
	append(&s.requests, request)
	sync.unlock(&s.mutex)

	reply := s.script[min(index, len(s.script) - 1)]
	if reply.hang {
		append(&s.held, client)
		return true
	}
	time.sleep(reply.delay)
	response := fmt.aprintf(
		"HTTP/1.1 %d Fake\r\nContent-Type: application/json\r\n%s%sContent-Length: %d\r\nConnection: close\r\n\r\n",
		reply.status,
		reply.header,
		"\r\n" if reply.header != "" else "",
		len(reply.body),
	)
	defer delete(response)
	net.send_tcp(client, transmute([]byte)response)
	net.send_tcp(client, transmute([]byte)reply.body)
	return false
}
