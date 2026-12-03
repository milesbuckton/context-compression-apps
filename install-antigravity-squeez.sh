#!/usr/bin/env bash
#
# install-antigravity-squeez.sh — route the Antigravity desktop app's shell
# commands through squeez
#
# squeez has no Antigravity host: its Gemini hooks live in ~/.gemini/settings.json,
# which only Gemini CLI reads. Antigravity reads ~/.gemini/config/hooks.json.
#
# Installs:
#   ~/.local/bin/antigravity-squeez-hook   PreToolUse/SessionStart hook
#   "squeez" entry in ~/.gemini/config/hooks.json (other entries untouched)
#
# Usage:  ./install-antigravity-squeez.sh            # install / repair
#         ./install-antigravity-squeez.sh --uninstall
#
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$HOME/.local/bin/antigravity-squeez-hook"
HOOKS="$HOME/.gemini/config/hooks.json"
SOURCE_APP="/Applications/Antigravity.app"

say() { printf '\033[1m[squeez-antigravity]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[squeez-antigravity] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# Adds (install) or removes (uninstall) the "squeez" entry, keeping the rest.
edit_hooks() {
  python3 - "$HOOKS" "$1" <<'PY'
import json, os, sys
path, action = sys.argv[1], sys.argv[2]
hooks = {}
if os.path.exists(path):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    hooks = json.loads(text) if text.strip() else {}
if action == "install":
    # A reply without a decision denies the tool call, so the shell fallback
    # answers "ask" (= no hook) if the script cannot run at all.
    hooks["squeez"] = {
        "SessionStart": [{
            "type": "command",
            "command": "~/.local/bin/antigravity-squeez-hook session || echo '{}'",
            "timeout": 10,
        }],
        "PreToolUse": [{
            "matcher": "^run_command$",
            "hooks": [{
                "type": "command",
                "command": "~/.local/bin/antigravity-squeez-hook pre || echo '{\"decision\":\"ask\"}'",
                "timeout": 10,
            }],
        }],
    }
else:
    hooks.pop("squeez", None)
os.makedirs(os.path.dirname(path), exist_ok=True)
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(hooks, f, indent=2)
    f.write("\n")
os.replace(tmp, path)
PY
}

# ---------------------------------------------------------------- uninstall --
if [ "${1:-}" = "--uninstall" ]; then
  if [ -f "$HOOKS" ]; then
    say "removing the squeez entry from $HOOKS"
    edit_hooks uninstall
  fi
  say "removing $BIN"
  rm -f "$BIN"
  say "done. start a new Antigravity conversation to drop the hook."
  exit 0
fi

# ------------------------------------------------------------- prerequisites --
say "checking prerequisites"
[ -d "$SOURCE_APP" ] || SOURCE_APP="$HOME/Applications/Antigravity.app"
[ -d "$SOURCE_APP" ] || die "Antigravity.app is not installed"
say "  Antigravity: $SOURCE_APP"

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

# --------------------------------------------------------------------- hook --
say "installing $BIN"
mkdir -p "$(dirname "$BIN")"
cp "$SRC/scripts/antigravity-squeez-hook.py" "$BIN"
chmod +x "$BIN"

# Smoke test: both events must produce the reply Antigravity expects.
out=$(printf '%s' '{"hookEventName":"PreToolUse","toolCall":{"name":"run_command","args":{"CommandLine":"git status"}}}' | "$BIN" pre)
case "$out" in
  *'"decision": "ask"'*'squeez'*' wrap '*) ;;
  *) die "hook smoke test failed: $out" ;;
esac
"$BIN" session </dev/null | grep -q injectSteps || die "hook smoke test (session) failed"

# ------------------------------------------------------------------- config --
if [ -f "$HOOKS" ]; then
  cp "$HOOKS" "$HOOKS.bak"
  say "backed up $HOOKS to $HOOKS.bak"
fi
say "registering the squeez hook in $HOOKS"
edit_hooks install

say ""
say "installed. new Antigravity conversations wrap run_command with squeez."
say "prefix a command with --no-squeez to run it unwrapped."
