"""Tiny mock of the Argo CD REST API for testing the action (no real Argo CD calls)."""
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlparse

PORT = int(sys.argv[1]); POSTLOG = sys.argv[2]
TOKEN = "good-token"
state = {}  # app -> dict(gets, synced)

def app_json(name, st):
    n = st["gets"]
    sync, health, phase, started, msg, rev = "Synced", "Healthy", "Succeeded", "2026-01-01T00:00:00Z", "successfully synced", "old0000"
    if st.get("synced"):
        started = "2026-01-02T00:00:00Z"
        if name.startswith("app-good"):
            if n <= 1: phase, health, sync, msg = "Running", "Progressing", "OutOfSync", "running"
            elif n == 2: health = "Progressing"
            rev = "abc1234def"
        elif name.startswith("app-failop"):
            phase, sync, health, msg = "Failed", "OutOfSync", "Missing", "one or more objects failed to apply"
        elif name == "app-degraded":
            health, rev = "Degraded", "abc1234def"
        elif name == "app-stuck":
            phase, sync, health, msg = "Running", "OutOfSync", "Progressing", "running"
    if name.startswith("app-auto"):  # auto-sync after a git push: no sync call, state changes over time
        if n >= 3: rev = "abc1234def"
        else: sync, health = "OutOfSync", "Progressing"
    if name.startswith("app-stale"):  # Degraded + OutOfSync left over from a previous release, then it recovers
        if n <= 2: sync, health, rev = "OutOfSync", "Degraded", "abc1234def"
        else: sync, health, rev = "Synced", "Healthy", "abc1234def"
    if name == "app-oldfail":  # an old failed operation, nothing new running; app is fine
        phase, msg = "Failed", "old failure"
    history = [{"id": 1, "revision": "old0000"}]
    if name.startswith("app-rb"):
        if st.get("synced"):
            rev = "abc1234def"; health = "Degraded"; started = "2026-01-02T00:00:00Z"
            history = [{"id": 1, "revision": "old0000"}, {"id": 2, "revision": "abc1234def"}]
        if st.get("rolled"):  # after a rollback: old revision live, git is ahead, app is Healthy
            sync, health, rev, phase, started = "OutOfSync", "Healthy", "old0000", "Succeeded", "2026-01-03T00:00:00Z"
    if name.startswith("app-rbsame") and st.get("synced"):  # a release that sets Helm parameters: every history entry has the same git revision
        history = [{"id": 1, "revision": "abc1234def", "deployStartedAt": "2026-01-01T00:00:00Z"},
                   {"id": 2, "revision": "abc1234def", "deployStartedAt": "2026-01-02T00:00:01Z"}]
    workload_health = {"status": health}
    if health == "Degraded":
        workload_health["message"] = "Deployment \"demo-app\" exceeded its progress deadline"
    res = [{"group": "apps", "version": "v1", "kind": "Deployment", "namespace": "ns", "name": "demo-app", "health": workload_health}]
    spec = {"syncPolicy": {"automated": {"prune": True}}} if name.startswith("app-rbauto") else {"syncPolicy": {}}
    if name.startswith("app-good4") or name.startswith("app-good-patch"):  # an app that already has two Helm parameters
        spec["source"] = {"helm": {"parameters": [{"name": "version", "value": "1.0.0"}, {"name": "failHealth", "value": "false"}]}}
    return {"metadata": {"name": name}, "spec": spec,
            "status": {"resources": res, "history": history, "sync": {"status": sync, "revision": rev},
                       "health": {"status": health},
                       "operationState": {"phase": phase, "startedAt": started, "message": msg}}}

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, obj):
        b = json.dumps(obj).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def auth(self):
        if self.headers.get("Authorization") != "Bearer " + TOKEN:
            self.send(401, {"error": "invalid session", "code": 16}); return False
        return True
    def do_GET(self):
        if not self.auth(): return
        parts = urlparse(self.path).path.strip("/").split("/")
        if parts[:3] == ["api", "v1", "applications"] and len(parts) == 4:
            name = parts[3]
            if name == "app-missing": return self.send(404, {"error": "not found", "code": 5})
            if name == "app-forbidden": return self.send(403, {"error": "permission denied", "code": 7})
            st = state.setdefault(name, {"gets": 0, "synced": False}); st["gets"] += 1
            return self.send(200, app_json(name, st))
        if parts[:3] == ["api", "v1", "applications"] and len(parts) == 5 and parts[4] == "resource":
            name = parts[3]
            st = state.setdefault(name, {"gets": 0, "synced": False})
            image = "repo/app:old" if st.get("rolled") else "repo/app:good"
            if name.startswith("app-goodver"):  # Healthy from the start, but the new image only shows up later
                st["res"] = st.get("res", 0) + 1
                if name.startswith("app-goodverstuck") or st["res"] <= 3: image = "repo/app:old"
            manifest = {"spec": {"template": {"spec": {"containers": [{"name": "web", "image": image}]}}}}
            if name.startswith("app-noread"): return self.send(403, {"error": "permission denied", "code": 7})
            return self.send(200, {"manifest": json.dumps(manifest)})
        self.send(404, {"error": "no route"})
    def do_PATCH(self):
        if not self.auth(): return
        n = int(self.headers.get("Content-Length", 0)); body = self.rfile.read(n).decode()
        parts = urlparse(self.path).path.strip("/").split("/")
        if parts[:3] == ["api", "v1", "applications"] and len(parts) == 4:
            name = parts[3]
            if "patchdenied" in name: return self.send(403, {"error": "permission denied", "code": 7})
            open(POSTLOG + ".patch", "w").write(body)
            st = state.setdefault(name, {"gets": 0, "synced": False})
            return self.send(200, app_json(name, st))
        self.send(404, {"error": "no route"})
    def do_POST(self):
        if not self.auth(): return
        n = int(self.headers.get("Content-Length", 0)); body = self.rfile.read(n).decode()
        parts = urlparse(self.path).path.strip("/").split("/")
        if parts[:3] == ["api", "v1", "applications"] and len(parts) == 5 and parts[4] == "rollback":
            name = parts[3]
            st = state.setdefault(name, {"gets": 0, "synced": False}); st["rolled"] = True
            open(POSTLOG + ".rollback", "w").write(body)
            return self.send(200, app_json(name, st))
        if parts[:3] == ["api", "v1", "applications"] and len(parts) == 5 and parts[4] == "sync":
            name = parts[3]
            if name == "app-busy": return self.send(400, {"error": "another operation is already in progress", "code": 9})
            st = state.setdefault(name, {"gets": 0, "synced": False}); st["synced"] = True; st["gets"] = 0
            open(POSTLOG, "w").write(body)
            return self.send(200, app_json(name, st))
        self.send(404, {"error": "no route"})

HTTPServer(("127.0.0.1", PORT), H).serve_forever()
