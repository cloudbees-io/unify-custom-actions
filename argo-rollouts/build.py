#!/usr/bin/env python3
"""Generate action.yaml from action.template.yaml by embedding progressive.py.

Run it after any change to progressive.py or action.template.yaml:
    python3 build.py

Unify does not make the action's own files available to a step, so the script is embedded in the action.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
INDENT = " " * 8   # the run: block of the step is indented by 8 spaces

with open(os.path.join(HERE, "progressive.py"), encoding="utf-8") as f:
    script = f.read().rstrip("\n").split("\n")

if "${{" in "\n".join(script):
    sys.exit("progressive.py contains '${{', which Unify would try to evaluate. Remove it.")
if any(line == "PYEOF" for line in script):
    sys.exit("progressive.py contains a line PYEOF, which would end the here-document.")

embedded = "\n".join((INDENT + line) if line else "" for line in script)

with open(os.path.join(HERE, "action.template.yaml"), encoding="utf-8") as f:
    template = f.read()

if "@@SCRIPT@@" not in template:
    sys.exit("action.template.yaml has no @@SCRIPT@@ line.")

out = template.replace("@@SCRIPT@@", embedded)
with open(os.path.join(HERE, "action.yaml"), "w", encoding="utf-8") as f:
    f.write(out)
print("wrote action.yaml (%d bytes, script %d lines)" % (len(out), len(script)))
