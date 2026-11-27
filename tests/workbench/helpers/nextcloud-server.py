# A Nextcloud with nothing in it, for nextcloudcmd to sync a local folder to:
# it answers the status and capabilities requests, says every folder is
# empty, and takes every upload, folder and move. Each request that changes
# something is appended to the log as "METHOD /path", so the log lists what
# the client did not leave out. It is a test stand-in, not a server.
#
#   nextcloud-server.py PORT LOG
import http.server
import sys
import urllib.parse

PORT, LOG = int(sys.argv[1]), sys.argv[2]

STATUS = b'{"installed":true,"maintenance":false,"needsDbUpgrade":false,"version":"30.0.0.0","versionstring":"30.0.0","edition":"","productname":"Nextcloud","extendedSupport":false}'
CAPS = b'{"ocs":{"meta":{"status":"ok","statuscode":100,"message":"OK"},"data":{"version":{"major":30,"minor":0,"micro":0,"string":"30.0.0","edition":"","extendedSupport":false},"capabilities":{"core":{"pollinterval":60,"webdav-root":"remote.php/webdav"},"dav":{"chunking":"1.0"}}}}}'
USER = b'{"ocs":{"meta":{"status":"ok","statuscode":100,"message":"OK"},"data":{"id":"nobody","display-name":"nobody"}}}'


def multistatus(href):
    return (
        '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns" '
        'xmlns:nc="http://nextcloud.org/ns"><d:response><d:href>%s</d:href><d:propstat><d:prop>'
        '<d:resourcetype><d:collection/></d:resourcetype><d:getetag>"1"</d:getetag>'
        "<oc:id>00000001ocx</oc:id><oc:fileid>1</oc:fileid><oc:permissions>RDNVCK</oc:permissions>"
        "<oc:size>0</oc:size></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>"
        "</d:response></d:multistatus>" % href
    ).encode()


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def reply(self, code, body=b"", ctype="application/json", extra=()):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        for k, v in extra:
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        data = self.rfile.read(n) if n else b""
        if self.headers.get("Transfer-Encoding") == "chunked":
            while True:
                size = int(self.rfile.readline().strip() or b"0", 16)
                if size == 0:
                    self.rfile.readline()
                    break
                self.rfile.read(size)
                self.rfile.readline()
        return data

    def handle_any(self):
        self.body()
        path = urllib.parse.unquote(self.path.split("?")[0])
        m = self.command
        if m not in ("GET", "PROPFIND", "HEAD", "OPTIONS"):
            with open(LOG, "a") as f:
                f.write("%s %s\n" % (m, path))
        if path.endswith("status.php"):
            self.reply(200, STATUS)
        elif path.endswith("cloud/capabilities"):
            self.reply(200, CAPS)
        elif path.endswith("cloud/user"):
            self.reply(200, USER)
        elif m == "PROPFIND":
            self.reply(207, multistatus(self.path), "application/xml; charset=utf-8")
        elif m == "DELETE":
            self.reply(204)
        elif m in ("PUT", "MKCOL", "MOVE", "COPY"):
            self.reply(201, b"", "text/plain", [("ETag", '"1"'), ("OC-ETag", '"1"'), ("OC-FileId", "00000002ocx")])
        else:
            self.reply(404)

    do_GET = do_PUT = do_PROPFIND = do_MKCOL = do_MOVE = do_DELETE = do_HEAD = do_OPTIONS = do_COPY = handle_any


http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
