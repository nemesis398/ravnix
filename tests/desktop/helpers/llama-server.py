# A stand-in for llama-server, for tests/desktop/ask-vm.nix. It takes the
# command line the module writes and reads -m, --host and --port from it (the
# last one wins, as in llama-server). The "model" is a text file:
#
#   one that holds "broken"   it says so and ends at once, as llama-server does
#                             when the graphics card is full
#   anything else             after a second of loading, during which /health
#                             answers 503, GET / answers with its own command
#                             line
#
# Each start adds a line to /tmp/llama-starts-PORT.
import http.server
import json
import sys
import threading

args = sys.argv[1:]


def value(flag):
    return [args[i + 1] for i, arg in enumerate(args[:-1]) if arg == flag][-1]


model, host, port = value("-m"), value("--host"), int(value("--port"))
with open(f"/tmp/llama-starts-{port}", "a") as log:
    log.write("start\n")
with open(model) as file:
    if "broken" in file.read():
        print("error: failed to allocate the model on the device", file=sys.stderr)
        sys.exit(1)

loaded = threading.Event()
threading.Timer(1.0, loaded.set).start()


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = json.dumps({"args": args}).encode()
        self.send_response(200 if loaded.is_set() else 503)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *ignored):
        pass


http.server.ThreadingHTTPServer((host, port), Handler).serve_forever()
