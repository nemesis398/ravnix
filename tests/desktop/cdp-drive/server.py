# The pages of the cdp-drive test: the files of one directory, and /dl.txt as
# an attachment, which a browser saves instead of showing.
import http.server
import sys


class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/dl.txt":
            body = b"downloaded-content\n"
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Disposition", 'attachment; filename="dl.txt"')
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        super().do_GET()

    def log_message(self, *args):
        pass


root, port = sys.argv[1], int(sys.argv[2])
handler = lambda *a, **k: Handler(*a, directory=root, **k)
http.server.ThreadingHTTPServer(("127.0.0.1", port), handler).serve_forever()
