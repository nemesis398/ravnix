# A stand-in for llama-server, for tests/desktop/ask-vm.nix. It takes the
# command line the module writes and reads -m, --host and --port from it (the
# last one wins, as in llama-server). The "model" is a text file:
#
#   one that holds "broken"   it says so and ends at once, as llama-server does
#                             when the graphics card is full
#   anything else             after a second of loading, during which /health
#                             answers 503, GET / answers with its own command
#                             line and what its sandbox lets it do
#
# The "model" answers with the line about liters in what it is given, and two
# texts are near each other when they share a word of SUBJECTS. Each start adds a
# line to llama-starts-PORT in the unit's cache directory.
import http.server
import json
import os
import socket
import sys
import threading

SUBJECTS = ["apples", "water", "shears", "door"]

args = sys.argv[1:]


def value(flag):
    return [args[i + 1] for i, arg in enumerate(args[:-1]) if arg == flag][-1]


model, host, port = value("-m"), value("--host"), int(value("--port"))
cache = os.environ["CACHE_DIRECTORY"]
with open(f"{cache}/llama-starts-{port}", "a") as log:
    log.write("start\n")
with open(model) as file:
    if "broken" in file.read():
        print("error: failed to allocate the model on the device", file=sys.stderr)
        sys.exit(1)

loaded = threading.Event()
threading.Timer(1.0, loaded.set).start()


def can_write(folder):
    try:
        with open(f"{folder}/llama-was-here", "w"):
            return True
    except OSError:
        return False


def can_reach(path):
    try:
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(path)
            return True
    except OSError:
        return False


def own_state():
    home = os.path.expanduser("~")
    with open("/proc/self/status") as file:
        status = dict(line.rstrip("\n").split(":\t", 1) for line in file if ":\t" in line)
    return {
        "args": args,
        "wrote": {folder: can_write(folder) for folder in [cache, home, f"{home}/notes", "/tmp"]},
        "reached": [
            name
            for name in ["bus", "systemd/private"]
            if can_reach(f"/run/user/{os.getuid()}/{name}")
        ],
        "no_new_privileges": status["NoNewPrivs"],
    }


def embeddings(asked):
    texts = asked["input"] if isinstance(asked["input"], list) else [asked["input"]]
    data = [
        {"index": i, "embedding": [0.01] + [float(text.lower().count(word)) for word in SUBJECTS]}
        for i, text in enumerate(texts)
    ]
    return json.dumps({"model": value("--alias"), "data": data}).encode()


def answer(asked):
    material = asked["messages"][-1]["content"].splitlines()
    said = next((line for line in material if "liters" in line), "nothing")
    pieces = [
        {"choices": [{"index": 0, "delta": {"content": "The note says: "}}]},
        {"choices": [{"index": 0, "delta": {"content": said}}]},
        {"choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}]},
    ]
    return ("".join(f"data: {json.dumps(p)}\n\n" for p in pieces) + "data: [DONE]\n\n").encode()


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.reply(json.dumps(own_state()).encode(), "application/json")

    def do_POST(self):
        asked = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path == "/v1/embeddings":
            self.reply(embeddings(asked), "application/json")
        else:
            self.reply(answer(asked), "text/event-stream")

    def reply(self, body, kind):
        self.send_response(200 if loaded.is_set() else 503)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *ignored):
        pass


http.server.ThreadingHTTPServer((host, port), Handler).serve_forever()
