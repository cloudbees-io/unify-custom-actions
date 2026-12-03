"""HTTPS front for a plain-HTTP upstream (stands in for an Argo CD behind a private CA). Test helper.
Usage: tls_front.py PORT UPSTREAM_HOST:PORT CERT KEY      Listens on 127.0.0.1 only."""
import http.client, ssl, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT, UP, CERT, KEY = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
UHOST, _, UPORT = UP.partition(":")

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_ANY(self):
        n = int(self.headers.get("Content-Length", 0)); body = self.rfile.read(n) if n else None
        c = http.client.HTTPConnection(UHOST, int(UPORT or 80), timeout=30)
        hdrs = {k: v for k, v in self.headers.items() if k.lower() not in ("host", "connection", "accept-encoding")}
        c.request(self.command, self.path, body=body, headers=hdrs)
        r = c.getresponse(); data = r.read()
        self.send_response(r.status)
        self.send_header("Content-Type", r.getheader("Content-Type", "application/json"))
        self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    do_GET = do_POST = do_PUT = do_DELETE = do_ANY

srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); ctx.load_cert_chain(CERT, KEY)
srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
srv.serve_forever()
