#!/usr/bin/env python3
"""Progressive delivery driver (rolling, blue/green, canary on Argo Rollouts), used by the argo-rollouts action.

MODE=real  uses helm and kubectl against a cluster (default when K8S_SERVER is set).
MODE=sim   keeps a small JSON "cluster" so the Unify mechanics can be tested without one.

Commands: setup | plan | start | watch | decide | revert | summary
State travels in the STATE_JSON env var (between jobs) or in .state/state.json (same job).
Outputs are files in $CLOUDBEES_OUTPUTS (one per name). Secrets are never printed.
"""
import json
import os
import subprocess
import sys
import time

STATE_FILE = ".state/state.json"


def env(name, default=""):
    return os.environ.get(name, default).strip()


MODE = env("MODE") or ("real" if env("K8S_SERVER") or env("K8S_SKIP_SETUP") else "sim")
NS = env("NAMESPACE", "default")
RELEASE = env("RELEASE", "demo")
CHART = env("CHART_DIR", ".cloudbees/charts/progressive-app")
POLL = float(env("POLL_SECONDS", "3"))
# DEPLOY_TOOL=external: another tool (for example Argo CD) installs the chart. This script then only plans from the live
# Rollout, watches it, applies the Promote or Abort decision and summarizes. It never runs helm in that mode.
EXTERNAL = env("DEPLOY_TOOL").lower() == "external"


# ---------------------------------------------------------------- helpers
def load():
    if os.path.exists(STATE_FILE):
        with open(STATE_FILE) as f:
            return json.load(f)
    return json.loads(env("STATE_JSON"))


def save(state):
    os.makedirs(os.path.dirname(STATE_FILE), exist_ok=True)
    with open(STATE_FILE, "w") as f:
        json.dump(state, f)


def out(name, value):
    d = env("CLOUDBEES_OUTPUTS")
    if d:
        with open(os.path.join(d, name), "w") as f:
            f.write(str(value))
    text = str(value)
    print("output %s=%s" % (name, text if len(text) < 160 else text[:160] + "..."))


def note(state, msg):
    stamp = time.strftime("%H:%M:%S")
    state["log"].append("%s %s" % (stamp, msg))
    print("[%s] %s" % (stamp, msg), flush=True)


def finish_state(state):
    # A job output is limited to a few kB: keep the newest log lines if the state grows too big.
    while len(json.dumps(state, separators=(",", ":"))) > 3500 and len(state["log"]) > 4:
        state["log"].pop(0)
    save(state)
    out("state", json.dumps(state, separators=(",", ":")))


def fail(state, msg):
    note(state, "FAILED: " + msg)
    state["phase"] = "failed"
    finish_state(state)
    sys.exit(1)


def sh(args, check=False):
    """Run a command; return (returncode, stdout, stderr). The command line is printed, never env."""
    print("$ " + " ".join(args), flush=True)
    p = subprocess.run(args, capture_output=True, text=True)
    if check and p.returncode != 0:
        print(p.stderr.strip()[-600:])
        sys.exit(p.returncode)
    return p.returncode, p.stdout, p.stderr


def rollout():
    rc, o, _ = sh(["kubectl", "get", "rollout", RELEASE, "-n", NS, "-o", "json"])
    return json.loads(o) if rc == 0 and o.strip() else None


def helm_history():
    rc, o, _ = sh(["helm", "history", RELEASE, "-n", NS, "-o", "json"])
    return json.loads(o) if rc == 0 and o.strip() else []


def live_version(r):
    """The version a Rollout runs, read from its pod template (env VERSION, else a version label); ? if not found."""
    tpl = r.get("spec", {}).get("template", {})
    for c in tpl.get("spec", {}).get("containers", []):
        for e in c.get("env", []) or []:
            if e.get("name") == "VERSION" and e.get("value"):
                return e["value"]
    return tpl.get("metadata", {}).get("labels", {}).get("version", "?")


def helm_supports_server_side():
    rc, o, e = sh(["helm", "upgrade", "--help"])
    return "--server-side" in (o + e)


def poll_line(r, strategy):
    st = r.get("status", {})
    want = r.get("spec", {}).get("replicas", 0)
    return "phase=%s updated=%s/%s ready=%s/%s message=%s" % (
        st.get("phase", "?"), st.get("updatedReplicas", 0), want, st.get("readyReplicas", 0), want,
        (st.get("message") or "-")[:80])


def wait_for(state, ok, label, timeout):
    """Poll the rollout, one log line per check, until ok(rollout) or Degraded or timeout."""
    end = time.time() + timeout
    while True:
        r = rollout()
        if r is None:
            note(state, "%s: rollout object not found yet" % label)
        else:
            note(state, "%s: %s" % (label, poll_line(r, state["strategy"])))
            if ok(r):
                return r
            if r.get("status", {}).get("phase") == "Degraded":
                return r
        if time.time() > end:
            return None
        time.sleep(POLL)


# ---------------------------------------------------------------- commands
def cmd_setup():
    if MODE == "sim":
        print("sim mode: no cluster login needed")
        return
    if not env("K8S_SKIP_SETUP"):
        missing = [n for n in ("K8S_SERVER", "K8S_CA", "K8S_TOKEN") if not env(n)]
        if missing:
            print("missing Unify properties: " + ", ".join(missing))
            sys.exit(1)
        path = env("KUBECONFIG", ".kube/kubeconfig")
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        cfg = ("apiVersion: v1\nkind: Config\nclusters:\n- name: lab\n  cluster:\n    server: %s\n"
               "    tls-server-name: kubernetes\n    certificate-authority-data: %s\nusers:\n- name: deployer\n"
               "  user:\n    token: %s\ncontexts:\n- name: lab\n  context:\n    cluster: lab\n    user: deployer\n"
               "    namespace: %s\ncurrent-context: lab\n") % (env("K8S_SERVER"), env("K8S_CA"), env("K8S_TOKEN"), NS)
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(cfg)
        print("wrote cluster login (token not shown)")
    rc, o, e = sh(["kubectl", "get", "rollouts.argoproj.io", "-n", NS, "-o", "name"])
    if rc != 0:
        print("cannot use the cluster login: " + e.strip()[-300:])
        print("check the server address, the CA and the token expiry")
        sys.exit(1)
    print("cluster login works in namespace %s" % NS)


def canary_weights():
    """Traffic percentages of the canary steps, for example '33,66'. 100% is always the last, implicit step."""
    raw = env("CANARY_STEPS", "33,66")
    try:
        weights = [int(w.strip()) for w in raw.split(",") if w.strip()]
    except ValueError:
        weights = []
    if not weights or len(weights) > 10 or any(w < 1 or w > 99 for w in weights) or weights != sorted(set(weights)):
        print("canary-steps %r is not valid: use whole numbers from 1 to 99, rising, separated by commas, "
              "at most 10 (example 10,50,80). 100%% is always the last step." % raw)
        sys.exit(2)
    return weights


def pod_share(new_pods, replicas, fallback):
    """Share of pods that run the new version, in percent. Without a traffic router, Argo Rollouts can only
    split traffic by whole pods, so this is the real traffic share; the configured step is rounded to it."""
    if not replicas:
        return fallback
    return int(round(100.0 * (new_pods or 0) / replicas))


def cmd_plan():
    strategy = env("STRATEGY", "rolling").lower()
    if strategy not in ("rolling", "bluegreen", "canary"):
        print("unknown strategy %r (use rolling, bluegreen or canary)" % strategy)
        sys.exit(2)
    if strategy == "canary":
        canary_weights()                       # stop here, before anything is deployed, if the steps are not valid
    version = env("VERSION")
    if not version:
        print("VERSION is required")
        sys.exit(2)
    state = {"strategy": strategy, "live": env("LIVE_VERSION", "0.9.0"), "candidate": version, "phase": "planned",
             "traffic": 0, "log": [], "mode": MODE, "release": RELEASE, "prev_revision": None, "prev_hash": None,
             "cur_strategy": None}
    if MODE == "real":
        if EXTERNAL:
            state["live"] = "none"           # no Helm record exists: the live version comes from the Rollout below
        else:
            deployed = [h for h in helm_history() if h.get("status") == "deployed"]
            if deployed:
                state["prev_revision"] = deployed[-1]["revision"]
                rc, o, _ = sh(["helm", "get", "values", RELEASE, "-n", NS, "-o", "json"])
                state["live"] = json.loads(o).get("version", "?") if rc == 0 and o.strip() else "?"
            else:
                state["live"] = "none"
        r = rollout()
        if r:
            state["prev_hash"] = r.get("status", {}).get("currentPodHash")
            state["cur_strategy"] = r.get("metadata", {}).get("labels", {}).get("delivery-strategy")
            if EXTERNAL:
                state["prev_revision"] = "external"   # a live Rollout exists, so this is not a first install
                state["live"] = live_version(r)
            earlier = r.get("status", {}).get("phase")
            if earlier != "Healthy":
                # An earlier rollout never finished (paused, still progressing or degraded). Starting another
                # one, or reporting "nothing to do", would hide that, so stop and leave the cluster as it is.
                state["phase"] = "blocked"
                way_out = ("restore the previous version in the deploy tool" if EXTERNAL
                           else "run 'helm rollback %s' in namespace %s" % (RELEASE, NS))
                note(state, "BLOCKED: an earlier rollout of %s is unfinished (phase %s). Finish it with Promote or "
                            "Abort, or %s, then run this release again" % (RELEASE, earlier or "unknown", way_out))
                finish_state(state)
                sys.exit(1)
    note(state, "plan: %s rollout of %s (live is %s, %s)"
         % (strategy, version, state["live"],
            "deployed by an external tool" if EXTERNAL else "previous Helm revision %s" % state["prev_revision"]))
    if MODE == "real" and EXTERNAL and r and state["live"] == version and state["cur_strategy"] == strategy:
        # A rerun after the deploy tool already installed this version: the pod template will not change, so
        # watch would wait for a new pod hash that never comes. Same rule as the Helm path: nothing to do.
        note(state, "version %s is already live with the same strategy: nothing to do" % version)
        state["phase"] = "done"
        state["unchanged"] = True
    save(state)
    out("strategy", strategy)


def canary_gate_enabled():
    """'true' when a canary release must wait for a person (Promote or Abort) after the first step."""
    return "true" if env("CANARY_APPROVAL", "false").lower() == "true" else "false"


def helm_upgrade(state, version, fail_health, step_seconds):
    args = ["helm", "upgrade", "--install", RELEASE, CHART, "-n", NS, "--set", "strategy=" + state["strategy"],
            "--set-string", "version=" + version, "--set", "failHealth=" + fail_health,
            "--set", "canary.stepSeconds=" + step_seconds,
            "--set", "canary.approval=" + canary_gate_enabled()]
    if state["strategy"] == "canary":
        # Helm splits --set values on commas, so each comma is escaped.
        args += ["--set-string", "canary.steps=" + ",".join(str(w) for w in canary_weights()).replace(",", "\\,")]
    if helm_supports_server_side():
        args += ["--server-side=false"]   # Argo's controller owns the Service selector
    return sh(args)


def cmd_start():
    if EXTERNAL:
        print("start is not used when another tool deploys (deploy-tool external): let that tool change the "
              "version, then run watch")
        sys.exit(2)
    state = load()
    state["phase"] = "deploying"
    if MODE == "sim":
        note(state, "SIM: apply candidate %s next to live %s" % (state["candidate"], state["live"]))
        save(state)
        return
    fail_health = env("FAIL_HEALTH", "false").lower()
    step_seconds = env("CANARY_STEP_SECONDS", "20")
    if state["live"] == state["candidate"] and state["cur_strategy"] == state["strategy"]:
        note(state, "version %s is already live with the same strategy: nothing to do" % state["live"])
        state["phase"] = "done"
        state["unchanged"] = True
        save(state)
        return
    if state["cur_strategy"] and state["cur_strategy"] != state["strategy"] and state["prev_revision"]:
        note(state, "strategy changes %s -> %s: applying the strategy alone first, because Argo "
                    "promotes at once when strategy and version change together" % (state["cur_strategy"], state["strategy"]))
        rc, _, e = helm_upgrade(state, state["live"], "false", step_seconds)
        if rc != 0:
            fail(state, "helm upgrade (strategy switch) failed: " + e.strip()[-300:])
        wait_for(state, lambda r: r.get("status", {}).get("phase") == "Healthy", "strategy switch", 120)
    note(state, "deploying version %s (healthy switch off: %s)" % (state["candidate"], fail_health == "true"))
    rc, _, e = helm_upgrade(state, state["candidate"], fail_health, step_seconds)
    if rc != 0:
        fail(state, "helm upgrade failed: " + e.strip()[-300:])
    save(state)


def cmd_watch():
    state = load()
    if state.get("unchanged"):
        out("needs-approval", "false")
        out("state", json.dumps(state, separators=(",", ":")))
        return
    timeout = float(env("WATCH_TIMEOUT", "240"))
    strategy = state["strategy"]
    if MODE == "sim":
        return sim_watch(state, strategy)
    first_install = state["prev_revision"] is None
    prev_hash = state["prev_hash"]
    canary_gate = strategy == "canary" and canary_gate_enabled() == "true"

    def ok(r):
        st = r.get("status", {})
        if st.get("currentPodHash") == prev_hash and not first_install:
            return False                       # the controller has not noticed the new version yet
        if first_install:
            return st.get("phase") == "Healthy"
        if strategy == "bluegreen":
            return st.get("phase") == "Paused"     # blue/green waits for the approval
        if canary_gate:
            # step 0 is the first setWeight, step 1 is the pause without a duration: a person decides here
            return st.get("phase") == "Paused" and st.get("currentStepIndex") == 1
        return st.get("phase") == "Healthy"

    r = wait_for(state, ok, "rollout", timeout)
    if r is None:
        fail(state, "timed out after %ds without the rollout becoming ready" % timeout)
    phase = r.get("status", {}).get("phase")
    if phase == "Degraded":
        fail(state, "rollout degraded: %s" % r["status"].get("message", ""))
    if phase == "Paused" and (strategy == "bluegreen" or canary_gate) and not first_install:
        state["phase"] = "awaiting-approval"
        if strategy == "canary":
            first = canary_weights()[0]
            replicas = r.get("spec", {}).get("replicas") or 0
            new_pods = r.get("status", {}).get("updatedReplicas") or 0
            share = pod_share(new_pods, replicas, first)
            state["traffic"] = share
            note(state, "canary %s reached step %d%%: %d of %d pods run the new version, so about %d%% of traffic "
                 "(without a traffic router the share follows the pod count); the rest is still on %s"
                 % (state["candidate"], first, new_pods, replicas, share, state["live"]))
        else:
            note(state, "candidate %s is ready on the preview Service; live traffic is still on %s"
                 % (state["candidate"], state["live"]))
        out("needs-approval", "true")
    else:
        state["live"], state["traffic"], state["phase"] = state["candidate"], 100, "done"
        note(state, "rollout complete, live is %s" % state["live"])
        out("needs-approval", "false")
    finish_state(state)


def sim_check(state, step):
    if env("FAIL_AT", "none") == step:
        fail(state, "health check failed at step '%s' (forced by FAIL_AT)" % step)
    note(state, "health check ok at step '%s'" % step)


def sim_watch(state, strategy):
    pause = float(env("STEP_SECONDS", "5"))
    if strategy == "rolling":
        sim_check(state, "rolling")
        state["live"], state["traffic"], state["phase"] = state["candidate"], 100, "done"
        out("needs-approval", "false")
    elif strategy == "bluegreen":
        sim_check(state, "preview")
        state["phase"] = "awaiting-approval"
        out("needs-approval", "true")
    else:
        for pct in canary_weights() + [100]:
            state["traffic"] = pct
            note(state, "canary at %d%%, observing for %ss" % (pct, int(pause)))
            time.sleep(pause)
            sim_check(state, "canary-%d" % pct)
        state["live"], state["phase"] = state["candidate"], "done"
        out("needs-approval", "false")
    finish_state(state)


def cmd_decide():
    state = load()
    raw = env("APPROVAL_INPUTS")
    decision = ""
    if raw:
        try:
            decision = str(json.loads(raw).get("decision", "")).strip()
        except ValueError:
            decision = ""
    note(state, "approver decision: %r" % (decision or "none"))
    comment = env("APPROVAL_COMMENTS").strip()
    note(state, "approver comment: %s" % (repr(comment) if comment else "none recorded"))
    note(state, "approver name and time: recorded by Unify on the approval job's evidence page")
    promote = decision.lower() == "promote"
    if MODE == "real":
        if promote:
            patch = {"status": {"pauseConditions": None}}
            if state["strategy"] == "canary":
                # Move on to the step after the pause (the next setWeight, its timed pause, and so on up to 100%).
                cur = (rollout() or {}).get("status", {}).get("currentStepIndex")
                if isinstance(cur, int):
                    patch["status"]["currentStepIndex"] = cur + 1
            rc, _, e = sh(["kubectl", "patch", "rollout", RELEASE, "-n", NS, "--subresource=status",
                           "--type=merge", "-p", json.dumps(patch)])
            if rc != 0:
                fail(state, "promote failed: " + e.strip()[-300:])
            r = wait_for(state, lambda r: r.get("status", {}).get("phase") == "Healthy", "promotion", 180)
            if r is None or r.get("status", {}).get("phase") != "Healthy":
                fail(state, "rollout did not become healthy after the promotion")
        else:
            sh(["kubectl", "patch", "rollout", RELEASE, "-n", NS, "--subresource=status", "--type=merge",
                "-p", '{"status":{"abort":true}}'])
    if promote:
        state["live"], state["traffic"], state["phase"] = state["candidate"], 100, "done"
        note(state, "traffic switched; live is now %s" % state["live"])
        finish_state(state)
    else:
        state["traffic"], state["phase"] = 0, "aborted"
        note(state, "aborted; live stays %s (%s)" % (state["live"],
             "restore the previous version through the deploy tool" if EXTERNAL else "revert will restore Helm to match"))
        finish_state(state)
        print("run marked failed so the release does not move on")
        sys.exit(1)


def cmd_revert():
    try:
        state = load()
    except (OSError, ValueError):
        print("no rollout state exists (the run failed before it started): nothing to roll back")
        return
    if state.get("phase") == "blocked":
        print("blocked by an earlier unfinished rollout: leaving the cluster exactly as it is")
        return
    state["traffic"] = 0
    if MODE == "real":
        r = rollout()
        if r and r.get("status", {}).get("phase") not in ("Healthy",):
            sh(["kubectl", "patch", "rollout", RELEASE, "-n", NS, "--subresource=status", "--type=merge",
                "-p", '{"status":{"abort":true}}'])
        if EXTERNAL:
            note(state, "no Helm rollback: the tool that deployed must restore the previous version (%s)" % state["live"])
        elif state.get("prev_revision"):
            note(state, "rolling Helm back to revision %s (version %s)" % (state["prev_revision"], state["live"]))
            args = ["helm", "rollback", RELEASE, str(state["prev_revision"]), "-n", NS, "--timeout", "60s"]
            if helm_supports_server_side():
                args += ["--server-side=false"]
            rc, _, e = sh(args)
            if rc != 0:
                note(state, "helm rollback problem: " + e.strip()[-200:])
            wait_for(state, lambda r: r.get("status", {}).get("phase") == "Healthy", "after rollback", 120)
        else:
            note(state, "first install failed: removing the release")
            sh(["helm", "uninstall", RELEASE, "-n", NS])
    if state["phase"] != "aborted":
        state["phase"] = "reverted"
    note(state, "revert done; live stays %s" % state["live"])
    save(state)


def cmd_summary():
    try:
        state = load()
    except (OSError, ValueError):
        # Nothing was started (for example the cluster login failed): still produce an evidence text.
        out("markdown", "## Rollout outcome: Did not start\n\nNo rollout state exists; see the first failed step.")
        out("promoted", "false")
        out("outcome", "Did not start")
        return
    outcome = {"done": "Promoted", "aborted": "Aborted by approver", "reverted": "Failed and rolled back",
               "failed": "Failed and rolled back",
               "blocked": "Blocked: earlier rollout unfinished, nothing changed",
               "awaiting-approval": "Awaiting approval"}.get(state["phase"], "Incomplete (%s)" % state["phase"])
    if state.get("unchanged"):
        outcome = "No change (already live)"
    facts = []
    if MODE == "real":
        if not EXTERNAL:
            hist = helm_history()
            facts.append("| Helm revision | %s |" % (hist[-1]["revision"] if hist else "none"))
        r = rollout()
        if r:
            facts.append("| Rollout phase | %s |" % r.get("status", {}).get("phase", "?"))
    md = ["## Rollout outcome: %s" % outcome, "", "| Field | Value |", "|---|---|",
          "| Mode | %s |" % state.get("mode", MODE), "| Strategy | %s |" % state["strategy"],
          "| Candidate version | %s |" % state["candidate"], "| Live version after the run | %s |" % state["live"],
          "| Traffic on candidate (by pod share) | %s%% |" % state["traffic"]] + facts + ["", "Steps:"]
    md += ["- " + line for line in state["log"]]
    out("markdown", "\n".join(md))
    out("promoted", "true" if state["phase"] == "done" and not state.get("unchanged") else "false")
    out("outcome", outcome)


COMMANDS = {"setup": cmd_setup, "plan": cmd_plan, "start": cmd_start, "watch": cmd_watch,
            "decide": cmd_decide, "revert": cmd_revert, "summary": cmd_summary}

if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in COMMANDS:
        print("usage: progressive.py %s" % "|".join(COMMANDS))
        sys.exit(2)
    COMMANDS[sys.argv[1]]()
