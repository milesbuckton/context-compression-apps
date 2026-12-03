#!/usr/bin/env bash
#
# install-copilot-squeez.sh — close the gaps in squeez's GitHub Copilot setup
#
# squeez's Copilot hooks (`squeez init --copilot`, ~/.copilot/settings.json)
# already cover the Copilot CLI, the GitHub Copilot app and VS Code's Copilot
# agent host. Two gaps remain:
#
#   sandbox     With Copilot's command sandbox on (`--sandbox`, `/sandbox
#               enable`), hooks run inside it too. It denies ~/.claude, so
#               squeez's hook fails and Copilot DENIES every shell command.
#               Fix: let the sandbox read ~/.claude/squeez and write
#               ~/.copilot/squeez (its state).
#   VS Code     VS Code's local Copilot agent never reads settings.json hooks
#               and calls its terminal tool run_in_terminal, not Bash.
#               Fix: a ~/.copilot/hooks file that wraps run_in_terminal.
#
# Installs:
#   ~/.local/bin/vscode-squeez-hook             PreToolUse hook for VS Code
#   ~/.copilot/hooks/squeez-vscode.json         registers it
#   sandbox.userPolicy.filesystem paths in ~/.copilot/settings.json
#
# Usage:  ./install-copilot-squeez.sh            # install / repair
#         ./install-copilot-squeez.sh --uninstall
#
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$HOME/.local/bin/vscode-squeez-hook"
HOOKFILE="$HOME/.copilot/hooks/squeez-vscode.json"
SETTINGS="$HOME/.copilot/settings.json"

say() { printf '\033[1m[squeez-copilot]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[squeez-copilot] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# Adds (install) or removes (uninstall) only our sandbox paths, keeping the rest.
edit_settings() {
  python3 - "$SETTINGS" "$1" <<'PY'
import json, os, sys
path, action = sys.argv[1], sys.argv[2]
ours = {"readonlyPaths": "~/.claude/squeez", "readwritePaths": "~/.copilot/squeez"}
settings = {}
if os.path.exists(path):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    settings = json.loads(text) if text.strip() else {}
if action == "install":
    fs = (settings.setdefault("sandbox", {}).setdefault("userPolicy", {})
          .setdefault("filesystem", {}))
    for key, entry in ours.items():
        paths = fs.setdefault(key, [])
        if entry not in paths:
            paths.append(entry)
else:
    fs = settings.get("sandbox", {}).get("userPolicy", {}).get("filesystem", {})
    for key, entry in ours.items():
        if entry in fs.get(key, []):
            fs[key].remove(entry)
        if fs.get(key) == []:
            del fs[key]
    # Drop the containers this script created, if nothing else is left in them.
    sandbox = settings.get("sandbox", {})
    if sandbox.get("userPolicy", {}).get("filesystem") == {}:
        del sandbox["userPolicy"]["filesystem"]
    if sandbox.get("userPolicy") == {}:
        del sandbox["userPolicy"]
    if settings.get("sandbox") == {}:
        del settings["sandbox"]
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(settings, f, indent=2)
    f.write("\n")
os.replace(tmp, path)
PY
}

# ---------------------------------------------------------------- uninstall --
if [ "${1:-}" = "--uninstall" ]; then
  if [ -f "$SETTINGS" ]; then
    say "removing the squeez sandbox paths from $SETTINGS"
    edit_settings uninstall
  fi
  say "removing $HOOKFILE and $BIN"
  rm -f "$HOOKFILE" "$BIN"
  say "done. start new Copilot sessions to drop the changes."
  exit 0
fi

# ------------------------------------------------------------- prerequisites --
say "checking prerequisites"
python3 -c "" 2>/dev/null || die "python3 is required (install the Xcode Command Line Tools)"
say "  python3: $(command -v python3)"

# Same lookup order as the hook itself.
SQUEEZ=""
for cand in "$HOME/.claude/squeez/bin/squeez" "$HOME/.local/bin/squeez" "$(command -v squeez || true)"; do
  [ -n "$cand" ] && [ -x "$cand" ] && { SQUEEZ="$cand"; break; }
done
[ -n "$SQUEEZ" ] || die "squeez is not installed. See https://github.com/claudioemmanuel/squeez"
"$SQUEEZ" should-wrap "git status" >/dev/null 2>&1 || \
  die "$SQUEEZ does not support 'should-wrap'; update squeez"
say "  squeez: $SQUEEZ ($("$SQUEEZ" --version 2>/dev/null || echo unknown version))"

grep -q 'copilot-pretooluse' "$SETTINGS" 2>/dev/null || \
  say "  warning: squeez's Copilot hooks are not in $SETTINGS; run 'squeez init --copilot' for the Copilot CLI and app"

# --------------------------------------------------------------------- hook --
say "installing $BIN"
mkdir -p "$(dirname "$BIN")"
cp "$SRC/scripts/vscode-squeez-hook.py" "$BIN"
chmod +x "$BIN"

# Smoke test: run_in_terminal is rewritten, Bash (Copilot CLI) is left alone.
out=$(printf '%s' '{"tool_name":"run_in_terminal","tool_input":{"command":"git status","explanation":"x","isBackground":false}}' | "$BIN")
case "$out" in
  *'"updatedInput"'*'squeez'*' wrap '*) ;;
  *) die "hook smoke test failed: $out" ;;
esac
[ "$(printf '%s' '{"tool_name":"Bash","tool_input":{"command":"git status"}}' | "$BIN")" = "{}" ] || \
  die "hook smoke test (Bash passthrough) failed"

# Copilot CLI also loads this file, and a PreToolUse hook that errors makes it
# deny the tool call, so the command falls back to "no opinion" when the hook
# can't run (for example inside Copilot's sandbox).
say "registering it in $HOOKFILE"
mkdir -p "$(dirname "$HOOKFILE")"
python3 - "$HOOKFILE" "$BIN" <<'PY'
import json, shlex, sys
path, hook = sys.argv[1], sys.argv[2]
command = f"{shlex.quote(hook)} || echo '{{}}'"
with open(path, "w", encoding="utf-8") as f:
    json.dump({"version": 1, "hooks": {"PreToolUse": [
        {"type": "command", "command": command, "timeout": 10}]}}, f, indent=2)
    f.write("\n")
PY

# ------------------------------------------------------------------- config --
if [ -f "$SETTINGS" ]; then
  cp "$SETTINGS" "$SETTINGS.squeez-copilot.bak"
  say "backed up $SETTINGS to $SETTINGS.squeez-copilot.bak"
fi
say "allowing squeez in Copilot's sandbox policy ($SETTINGS)"
edit_settings install

say ""
say "installed. new VS Code agent sessions wrap run_in_terminal with squeez,"
say "and sandboxed Copilot sessions can run squeez's hooks."
say "prefix a command with --no-squeez to run it unwrapped."
