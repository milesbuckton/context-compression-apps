#!/usr/bin/env python3
"""squeez hook for the Antigravity desktop app (~/.gemini/config/hooks.json).

squeez ships hooks for Gemini CLI, not for Antigravity, whose hooks use their
own schema. This bridges the two:

  pre      PreToolUse on run_command: rewrite CommandLine to
           `squeez wrap <cmd>` (same rules as squeez's Gemini hook).
  session  SessionStart: inject the `squeez protocol` text so the agent can
           read squeez's output markers.

Antigravity contracts this relies on:
  * A PreToolUse reply without a `decision` DENIES the tool call, so every
    path here prints one, including every failure path.
  * `decision: "ask"` defers to the user's normal permission settings (it is
    what happens without a hook), `allow` would bypass them; so only `ask`.
  * `overwrite` is shallow-merged into the tool args.
"""

import json
import os
import shlex
import shutil
import subprocess
import sys

PASS = {"decision": "ask"}


def find_squeez():
    for path in (os.path.expanduser("~/.claude/squeez/bin/squeez"),
                 os.path.expanduser("~/.local/bin/squeez")):
        if os.access(path, os.X_OK):
            return path
    return shutil.which("squeez")


def pre(event, squeez):
    call = event.get("toolCall") or {}
    if call.get("name") != "run_command":
        return PASS
    cmd = (call.get("args") or {}).get("CommandLine")
    if not squeez or not isinstance(cmd, str) or not cmd.strip():
        return PASS
    if cmd.startswith("--no-squeez"):
        return {**PASS, "overwrite": {"CommandLine": cmd[len("--no-squeez"):].lstrip()}}
    if cmd.startswith(squeez) or "squeez wrap" in cmd:
        return PASS
    # squeez's security gate: risky or wrap-disabled commands stay untouched
    # so Antigravity's own permission flow sees the original command.
    try:
        if subprocess.run([squeez, "should-wrap", cmd], timeout=2,
                          capture_output=True, check=False).returncode != 0:
            return PASS
    except Exception:
        return PASS
    # The terminal may run under a seatbelt sandbox that denies ~/.claude
    # (agy CLI does), so fall back to the original command when squeez can't
    # run there. Newlines keep a trailing `# comment` in cmd from eating `fi`.
    sq = shlex.quote(squeez)
    return {**PASS, "overwrite": {"CommandLine": (
        f"if {sq} --version >/dev/null 2>&1; then\n"
        f"{sq} wrap {shlex.quote(cmd)}\n"
        f"else\n{cmd}\nfi")}}


def session(squeez):
    if not squeez:
        return {}
    try:
        text = subprocess.run([squeez, "protocol"], timeout=5, capture_output=True,
                              text=True, check=False).stdout.strip()
    except Exception:
        return {}
    if not text:
        return {}
    return {"injectSteps": [{"systemMessage": {"systemMessage": text}}]}


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "pre"
    try:
        event = json.loads(sys.stdin.read() or "{}")
        squeez = find_squeez()
        reply = session(squeez) if mode == "session" else pre(event, squeez)
    except Exception:
        reply = {} if mode == "session" else PASS
    print(json.dumps(reply))


if __name__ == "__main__":
    main()
