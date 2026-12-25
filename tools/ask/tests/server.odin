// The stand-in for the model's server: an HTTP server on a loopback port that
// records what it is asked and sends a script, piece by piece.
//
// What the server's thread owns comes from the heap allocator, not the test's,
// so the tracking allocator of a test never sees a pointer that crossed a
// thread.
package ask_tests

import "base:runtime"
import "core:fmt"
import "core:net"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"

Script :: struct {
	status: int,
	pieces: []string, // each is a chunk of its own, 20 ms after the one before
	gaps:   []time.Duration, // after each piece; a missing or zero one is 20 ms
	cut:    bool, // close without the end of the stream
	hang:   bool, // after the pieces, say nothing until the server stops
	wait:   time.Duration, // before anything is sent
	once:   bool, // hang only for the first request, and only while it is there
}

Server :: struct {
	listener: net.TCP_Socket,
	port:     int,
	worker:   ^thread.Thread,
	stop:     bool,
	script:   Script,
	mutex:    sync.Mutex,
	asked:    [dynamic]string, // the bodies
}

server_start :: proc(t: ^testing.T, script: Script) -> ^Server {
	a := runtime.heap_allocator()
	s := new(Server, a)
	s.script = script
	s.asked = make([dynamic]string, a)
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
	for body in s.asked {
		delete(body, a)
	}
	delete(s.asked)
	free(s, a)
}

// asked_of gives the bodies of the requests so far.
asked_of :: proc(s: ^Server) -> []string {
	sync.guard(&s.mutex)
	bodies := make([]string, len(s.asked))
	for body, i in s.asked {
		bodies[i] = strings.clone(body)
	}
	return bodies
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
		answer(s, client)
		net.close(client)
	}
}

@(private = "file")
answer :: proc(s: ^Server, client: net.TCP_Socket) {
	net.set_option(client, .Receive_Timeout, 5 * time.Second)
	buf: [dynamic]byte
	defer delete(buf)
	chunk: [4096]byte
	head_end, length := -1, 0
	for head_end < 0 || len(buf) - head_end - 4 < length {
		n, err := net.recv_tcp(client, chunk[:])
		if err != nil || n == 0 {
			return
		}
		append(&buf, ..chunk[:n])
		if head_end < 0 {
			head_end = strings.index(string(buf[:]), "\r\n\r\n")
			if at := strings.index(string(buf[:]), "Content-Length: "); head_end >= 0 && at >= 0 {
				rest := string(buf[at + len("Content-Length: "):])
				length, _ = strconv.parse_int(rest[:strings.index(rest, "\r\n")], 10)
			}
		}
	}
	sync.lock(&s.mutex)
	append(&s.asked, strings.clone(string(buf[head_end + 4:])))
	hang := s.script.hang && !(s.script.once && len(s.asked) > 1)
	sync.unlock(&s.mutex)

	for start := time.tick_now(); time.tick_since(start) < s.script.wait && !sync.atomic_load(&s.stop); {
		time.sleep(5 * time.Millisecond)
	}
	send(client, fmt.tprintf("HTTP/1.1 %d Fake\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n", s.script.status))
	for piece, i in s.script.pieces {
		send(client, fmt.tprintf("%x\r\n", len(piece)))
		send(client, piece)
		send(client, "\r\n")
		pause := 20 * time.Millisecond
		if i < len(s.script.gaps) && s.script.gaps[i] > 0 {
			pause = s.script.gaps[i]
		}
		time.sleep(pause)
	}
	if s.script.once {
		net.set_option(client, .Receive_Timeout, 5 * time.Millisecond)
	}
	for hang && !sync.atomic_load(&s.stop) {
		if !s.script.once {
			time.sleep(5 * time.Millisecond)
		} else if n, err := net.recv_tcp(client, chunk[:]); err == nil && n == 0 {
			break // the client has gone
		}
	}
	if s.script.once && !hang {
		send(client, fmt.tprintf("%x\r\n%s\r\n", len(END), END))
	}
	if !s.script.cut {
		send(client, "0\r\n\r\n")
	}
	free_all(context.temp_allocator)
}

@(private = "file")
send :: proc(client: net.TCP_Socket, text: string) {
	net.send_tcp(client, transmute([]byte)text)
}
