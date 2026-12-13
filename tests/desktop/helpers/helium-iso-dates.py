"""Run two Heliums on the date page and compare what it saw.

helium-iso-dates.py PAGE WITH WITHOUT ALONE: WITH is the browser with both
options and the language en_GB, WITHOUT the one with that language alone, ALONE
the one with the dates alone, whose language is the environment's. The page
comes over HTTP, with a Content-Security-Policy as a strict site sends it, from
a server on the loopback that ends with this process.
"""

import html
import http.server
import json
import os
import re
import subprocess
import sys
import tempfile
import threading

page_file, with_iso, without, alone = sys.argv[1:]
language = "en-GB"
PAGE = open(page_file, "rb").read()
FRAME = (
    b'<!doctype html><script nonce="t">parent.postMessage('
    b'["other origin", new Date(2026, 11, 13).toLocaleDateString()], "*")</script>'
)

WANT = {
    "date": "2026-12-13",
    "time": "15:04:05",
    "both": "2026-12-13, 15:04:05",
    "undefined": "2026-12-13",
    "[]": "2026-12-13",
    "options as locales": "2026-12-13",
    "languages": "2026-12-13",
    "new": "2026-12-13",
    "new languages": "2026-12-13",
    "new languages locale": True,
    "call": "2026-12-13",
    "call options": "2026-12-13, 15:04",
    "formatToParts": "2026-12-13",
    # Chromium's en-SE has no ISO pattern for a range of days: a known gap.
    "formatRange": "13/12/2026 – 14/12/2026",
    "formatRange with time": "2026-12-13, 15:04 – 2026-12-14, 15:04",
    "subclass": "2026-12-132026-12-13 true true true",
    "old subclass": "true 5",
    "instanceof": "true true false",
    "constructor": True,
    "Temporal": "2026-12-13 2026-12-13, 15:04:05 13.12.2026",
    "words": "Sunday, 13 December 2026",
    "words parts": "Dec",
    "split en-GB": ["13", "12", "2026"],
    "split en-US": ["12", "13", "2026"],
    "frame srcdoc": "2026-12-13",
    "frame sandboxed": "2026-12-13",
    "frame blob": "2026-12-13",
    "frame data": "2026-12-13",
    "frame other origin": "2026-12-13",
    "frame about:blank": "2026-12-13",
    "frame frozen": "2026-12-13 2026-12-13 " + language,
    "frame replaced": "2026-12-13 2026-12-13 " + language,
    "frame own formatter": "own 13 own",
}


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = FRAME if self.path == "/frame.html" else PAGE
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Security-Policy", "script-src 'nonce-t'")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


def see(browser, port, session="C"):
    """What the page wrote in `browser`, in a profile of its own and a session
    in the language `session`."""
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        env = os.environ | {"LANGUAGE": session, "HOME": tmp, "XDG_CONFIG_HOME": tmp + "/config", "TZ": "UTC"}
        run = subprocess.run(
            [browser + "/bin/helium", "--headless=new", "--no-sandbox", "--disable-gpu",
             "--virtual-time-budget=10000", f"--user-data-dir={tmp}/profile", "--dump-dom",
             f"http://127.0.0.1:{port}/"],
            env=env, capture_output=True, text=True, timeout=120)
    found = re.search(r'<pre id="out">(.+?)</pre>', run.stdout, re.S)
    if not found:
        sys.exit(f"FAIL: {browser} wrote no result\n{run.stdout[-2000:]}\n{run.stderr[-2000:]}")
    return json.loads(html.unescape(found[1]))


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
iso = see(with_iso, server.server_port)
bare = see(without, server.server_port)

failed = []
check = lambda what, got, want: got == want or failed.append(f"{what}: {got!r}, not {want!r}")
for name in sorted(WANT.keys() | iso["is"].keys()):
    check(name, iso["is"].get(name), WANT.get(name))
for name in sorted(bare["same"].keys() | iso["same"].keys()):
    check(name, iso["same"].get(name), bare["same"].get(name))
# The browser without the extension, so that the values above are its doing,
# and the language is the option's.
check("the date without the extension", bare["is"]["date"], "13/12/2026")
check("the language", bare["same"]["navigator"][0], language)
check("the locale", bare["same"]["locale"], language)
# The dates alone: en-US is English too, and a German browser stays German. In
# each, a page that names a locale gets that one.
for session, date in {"en_US": "2026-12-13", "de_DE": "13.12.2026"}.items():
    seen = see(alone, server.server_port, session)["is"]
    check("the date in " + session, seen["date"], date)
    for name in ("split en-GB", "split en-US"):
        check(name + " in " + session, seen[name], WANT[name])
for line in failed:
    print("FAIL:", line)
sys.exit(bool(failed))
