#!/bin/bash
# Lightweight hook bridge for Claude Code & Codex CLI -> NotchAgent (127.0.0.1:47891)
# Never blocks or fails the parent CLI agent even if NotchAgent isn't running.

AGENT="${1:-claude}"
EVENT="${2:-progress}"

# Read optional hook JSON from stdin without hanging
INPUT=""
if [ ! -t 0 ]; then
  INPUT=$(cat 2>/dev/null || true)
fi

python3 - "$AGENT" "$EVENT" "$INPUT" <<'PY' >/dev/null 2>&1 &
import sys, os, json, urllib.request

agent = sys.argv[1]
event = sys.argv[2]
raw = sys.argv[3]

payload = {
    "agent": agent,
    "event": event,
    "cwd": os.getcwd(),
    "project": os.path.basename(os.getcwd()) or agent,
    "pid": os.getppid(),
}

term = os.environ.get("TERM_PROGRAM") or ""
if "cursor" in term.lower():
    payload["terminal"] = "Cursor"
elif "vscode" in term.lower():
    payload["terminal"] = "Visual Studio Code"
elif "iterm" in term.lower():
    payload["terminal"] = "iTerm2"
elif "ghostty" in term.lower():
    payload["terminal"] = "Ghostty"
elif "warp" in term.lower():
    payload["terminal"] = "Warp"
elif "apple_terminal" in term.lower():
    payload["terminal"] = "Terminal"

if raw.strip():
    try:
        data = json.loads(raw)
        if isinstance(data, dict):
            if data.get("session_id"):
                payload["session_id"] = str(data["session_id"])
            if data.get("cwd"):
                payload["cwd"] = str(data["cwd"])
                payload["project"] = os.path.basename(str(data["cwd"])) or payload["project"]
            if data.get("tool_name"):
                payload["tool_name"] = str(data["tool_name"])
            if data.get("message"):
                payload["message"] = str(data["message"])[:120]
            if data.get("hook_event_name"):
                payload["event"] = str(data["hook_event_name"])
            if data.get("prompt"):
                p = str(data["prompt"]).strip().splitlines()[0][:48]
                if p:
                    payload["step"] = p
    except Exception:
        pass

req = urllib.request.Request(
    "http://127.0.0.1:47891/event",
    data=json.dumps(payload).encode("utf-8"),
    headers={"Content-Type": "application/json"},
    method="POST",
)
try:
    urllib.request.urlopen(req, timeout=0.6)
except Exception:
    pass
PY
exit 0
