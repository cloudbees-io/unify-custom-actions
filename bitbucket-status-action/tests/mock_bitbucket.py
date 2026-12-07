"""Tiny mock of the Bitbucket Cloud and Data Center build-status APIs (no real Bitbucket calls).
It records the last request (method, path, auth scheme, body) as JSON in the file given as argv[2].

Behavior that was checked against the real Bitbucket Cloud:
  * POST a build status for a commit hash that does not exist is ACCEPTED (201).
  * Bitbucket Cloud answers 401 for a bad token and 404 for a repository that does not exist.
Data Center behavior is from the documented API and has not been checked against a real server."""
import base64, json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = int(sys.argv[1]); LOG = sys.argv[2]
GOOD = "good-token"
SHA = "a" * 40

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def reply(self, code, body=None):
        data = json.dumps(body).encode() if body is not None else b""
        self.send_response(code)
        if data: self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def token(self):
        auth = self.headers.get("Authorization", "")
        scheme = auth.split(" ")[0] if auth else ""
        tok = auth[7:] if auth.startswith("Bearer ") else ""
        if auth.startswith("Basic "):
            user, _, pw = base64.b64decode(auth[6:]).decode().partition(":")
            tok = pw if user == "me@example.com" else "wrong-user"
        return scheme, tok

    def record(self, method, raw=""):
        scheme, _ = self.token()
        rec = {"method": method, "path": self.path, "auth_scheme": scheme,
               "content_type": self.headers.get("Content-Type", ""), "body": json.loads(raw) if raw else None}
        open(LOG, "w").write(json.dumps(rec))
        return rec

    def do_GET(self):
        self.record("GET")
        _, tok = self.token()
        p = self.path
        if not p.startswith("/2.0/repositories/"): return self.reply(404, {"error": {"message": "no such endpoint"}})
        if tok == "expired-token": return self.reply(401, {"error": {"message": "Token is invalid or expired"}})
        if tok == "noread-token": return self.reply(403, {"error": {"message": "Your credentials lack one or more required privilege scopes."}})
        if tok not in (GOOD, "readonly-token"): return self.reply(401, {"error": {"message": "bad credentials"}})
        parts = p.split("/")  # '', 2.0, repositories, ws, repo, commit, sha
        if len(parts) < 7 or parts[5] != "commit": return self.reply(404, {"error": {"message": "no such endpoint"}})
        ws, repo, sha = parts[3], parts[4], parts[6]
        if repo == "missing-repo": return self.reply(404, {"error": {"message": "You may not have access to this repository or it no longer exists in this workspace."}})
        if sha != SHA: return self.reply(404, {"error": {"message": "Commit not found"}})
        return self.reply(200, {"hash": sha})

    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(n).decode()
        rec = self.record("POST", raw)
        _, tok = self.token()
        p = self.path
        cloud = p.startswith("/2.0/repositories/")
        dc = p.startswith("/rest/build-status/1.0/commits/")
        if not (cloud or dc): return self.reply(404, {"error": {"message": "no such endpoint"}})
        if tok == "expired-token": return self.reply(401, {"error": {"message": "Token is invalid or expired"}})
        if tok in ("readonly-token", "noread-token"): return self.reply(403, {"error": {"message": "Your credentials lack one or more required privilege scopes."}})
        if tok != GOOD: return self.reply(401, {"error": {"message": "bad credentials"}})
        if cloud:
            parts = p.split("/")  # '', 2.0, repositories, ws, repo, commit, sha, statuses, build
            ws, repo = parts[3], parts[4]
            if repo == "missing-repo": return self.reply(404, {"error": {"message": "Repository %s/%s not found" % (ws, repo)}})
            # Real Bitbucket Cloud accepts a status for a commit hash that does not exist (checked 2026-11-06).
            if (rec["body"] or {}).get("state") not in ("INPROGRESS", "SUCCESSFUL", "FAILED", "STOPPED"):
                return self.reply(400, {"error": {"message": "bad state"}})
            return self.reply(201, {"state": rec["body"]["state"], "key": rec["body"]["key"]})
        sha = p.rsplit("/", 1)[1]
        if sha != SHA: return self.reply(404, {"errors": [{"message": "Commit %s does not exist" % sha}]})
        return self.reply(204)

HTTPServer(("127.0.0.1", PORT), H).serve_forever()
