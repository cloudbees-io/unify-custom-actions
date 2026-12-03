"""Tiny logging forward proxy (HTTP absolute-URI requests and CONNECT). Test helper.
Usage: log_proxy.py PORT LOGFILE      Listens on 127.0.0.1 only."""
import select, socket, sys, http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

PORT, LOG = int(sys.argv[1]), sys.argv[2]
def log(line):
    with open(LOG, "a") as f: f.write(line + "\n")

class P(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_CONNECT(self):
        host, _, port = self.path.partition(":")
        log(f"CONNECT {self.path}")
        try: up = socket.create_connection((host, int(port or 443)), timeout=15)
        except Exception as e:
            self.send_error(502, str(e)); return
        self.send_response(200, "Connection established"); self.end_headers()
        socks = [self.connection, up]
        try:
            while True:
                r, _, x = select.select(socks, [], socks, 30)
                if x or not r: break
                for s in r:
                    data = s.recv(65536)
                    if not data: return
                    (up if s is self.connection else self.connection).sendall(data)
        finally: up.close()
    def do_ANY(self):
        u = urlsplit(self.path)
        log(f"{self.command} {self.path}")
        n = int(self.headers.get("Content-Length", 0)); body = self.rfile.read(n) if n else None
        c = http.client.HTTPConnection(u.hostname, u.port or 80, timeout=30)
        hdrs = {k: v for k, v in self.headers.items() if k.lower() not in ("proxy-connection", "connection", "accept-encoding")}
        c.request(self.command, (u.path or "/") + ("?" + u.query if u.query else ""), body=body, headers=hdrs)
        r = c.getresponse(); data = r.read()
        self.send_response(r.status)
        self.send_header("Content-Type", r.getheader("Content-Type", "application/json"))
        self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    do_GET = do_POST = do_PUT = do_DELETE = do_ANY

ThreadingHTTPServer(("127.0.0.1", PORT), P).serve_forever()
