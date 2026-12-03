#!/usr/bin/env python3
"""squeez PreToolUse hook for VS Code's local Copilot agent.

squeez's Copilot hooks live in ~/.copilot/settings.json, which the Copilot
CLI, the GitHub Copilot app and VS Code's Copilot agent host read, but VS
Code's own (local) agent does not. It reads hook files such as
~/.copilot/hooks/*.json, and its terminal tool is `run_in_terminal`, not
`Bash`. This rewrites that tool's `command` to `squeez wrap <cmd>`, using
the same rules as squeez's own hooks.

Contracts this relies on (VS Code Copilot Chat):
  * Payload: {"tool_name", "tool_input", "tool_use_id"}.
  * hookSpecificOutput.updatedInput replaces the tool input after schema
    validation; without permissionDecision the normal approval flow runs.
  * The Copilot CLI also reads ~/.copilot/hooks and sends tool_name "Bash",
    which squeez's own hook already handles, so anything else gets `{}`.
"""

import json
import os
import shlex
import shutil
import subprocess
import sys

TOOL = "run_in_terminal"


def find_squeez():
    for path in (os.path.expanduser("~/.claude/squeez/bin/squeez"),
                 os.path.expanduser("~/.local/bin/squeez")):
        if os.access(path, os.X_OK):
            return path
    return shutil.which("squeez")


def rewrite(cmd, squeez):
    if cmd.startswith("--no-squeez"):
        return cmd[len("--no-squeez"):].lstrip()
    if cmd.startswith(squeez) or "squeez wrap" in cmd:
        return None
    # squeez's security gate: risky or wrap-disabled commands stay untouched
    # so VS Code's approval rules see the original command.
    try:
        if subprocess.run([squeez, "should-wrap", cmd], timeout=2,
                          capture_output=True, check=False).returncode != 0:
            return None
    except Exception:
        return None
    # VS Code's terminal sandbox (chat.tools.terminal.sandbox) may deny
    # ~/.claude, so fall back to the original command when squeez can't run.
    # The original also stays a subcommand of its own, so VS Code's
    # auto-approve rules still judge it. Newlines keep a trailing `# comment`
    # in cmd from eating `fi`.
    sq = shlex.quote(squeez)
    return (f"if {sq} --version >/dev/null 2>&1; then\n"
            f"{sq} wrap {shlex.quote(cmd)}\n"
            f"else\n{cmd}\nfi")


def pre(event, squeez):
    if event.get("tool_name") != TOOL:
        return {}
    args = event.get("tool_input")
    if not squeez or not isinstance(args, dict):
        return {}
    cmd = args.get("command")
    # Background commands (servers, watchers) never exit, and squeez only
    # prints once the command finishes.
    if not isinstance(cmd, str) or not cmd.strip() or args.get("isBackground"):
        return {}
    new = rewrite(cmd, squeez)
    if new is None or new == cmd:
        return {}
    return {"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "updatedInput": {**args, "command": new},
    }}


def main():
    try:
        event = json.loads(sys.stdin.read() or "{}")
        reply = pre(event, find_squeez())
    except Exception:
        reply = {}
    print(json.dumps(reply))


if __name__ == "__main__":
    main()
