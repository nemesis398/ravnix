# A stand-in for the embedding server, for tests/glue/wiki.nix:
#
#   python3 embed-server.py PORT MODEL
#
# It answers POST /v1/embeddings. A text's vector counts the words of each of
# the subjects below, so two texts about one subject are near each other
# without a word in common, which is what a real model is for.
import http.server
import json
import sys

port, model = int(sys.argv[1]), sys.argv[2]
SUBJECTS = [
    ["prune", "cut", "shears"],
    ["water", "rain", "dry"],
    ["frost", "ice", "cold"],
]


def vector(text):
    text = text.lower()
    return [0.01] + [float(sum(text.count(word) for word in words)) for words in SUBJECTS]


class Handler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        asked = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        texts = asked["input"] if isinstance(asked["input"], list) else [asked["input"]]
        right = self.path == "/v1/embeddings" and asked["model"] == model
        data = [{"index": i, "embedding": vector(text)} for i, text in enumerate(texts)]
        answer = json.dumps({"model": model, "data": data}).encode()
        self.send_response(200 if right else 404)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(answer)))
        self.end_headers()
        self.wfile.write(answer)

    def log_message(self, *args):
        pass


http.server.HTTPServer(("127.0.0.1", port), Handler).serve_forever()
