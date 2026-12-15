#!/bin/bash
# Lightweight hook bridge for Claude Code & Codex CLI -> NotchAgent (127.0.0.1:47891)
# - Normal events fire asynchronously in background (zero latency impact).
# - PermissionRequest events optionally long-poll /approval/wait so you can approve/deny
#   macOS commands directly from Feishu Card 2.0 on your iPhone!
if [ "${NOTCH_AGENT_REMOTE_RUN:-}" = "1" ]; then
  exit 0
fi

AGENT="${1:-claude}"
EVENT="${2:-progress}"

# Read optional hook JSON from stdin without hanging
INPUT=""
if [ ! -t 0 ]; then
  INPUT=$(cat 2>/dev/null || true)
fi

EVENT_LOWER=$(printf '%s' "$EVENT" | tr '[:upper:]' '[:lower:]')

# Synchronous remote approval path for PermissionRequest (only blocks when NotchAgent is alive)
if [ "$EVENT_LOWER" = "permissionrequest" ]; then
  python3 - "$AGENT" "$EVENT" "$INPUT" <<'PY'
import sys, os, json, urllib.request

agent = sys.argv[1]
event = sys.argv[2]
raw = sys.argv[3]

# Fast health probe (0.3s) so CLI never stalls if NotchAgent is closed
try:
    with urllib.request.urlopen("http://127.0.0.1:47891/health", timeout=0.3) as r:
        if r.status != 200:
            sys.exit(0)
except Exception:
    sys.exit(0)

data = {}
if raw.strip():
    try:
        parsed = json.loads(raw)
        if isinstance(parsed, dict):
            data = parsed
    except Exception:
        pass

cwd = str(data.get("cwd") or os.getcwd())
tool_name = str(data.get("tool_name") or "")
tool_input = data.get("tool_input") if isinstance(data.get("tool_input"), dict) else {}

detail = (
    tool_input.get("command")
    or tool_input.get("file_path")
    or tool_input.get("path")
    or tool_input.get("url")
    or tool_input.get("description")
    or ""
)
if not detail and tool_input:
    try:
        detail = json.dumps(tool_input, ensure_ascii=False)[:260]
    except Exception:
        detail = ""

payload = {
    "agent": agent,
    "event": "PermissionRequest",
    "cwd": cwd,
    "project": os.path.basename(cwd.rstrip("/")) or agent,
    "pid": os.getppid(),
    "tool_name": tool_name,
    "tool_input_summary": str(detail)[:400],
    "waiting_kind": "permission",
}
if data.get("session_id"):
    payload["session_id"] = str(data["session_id"])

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

# Special handling if Claude Code invokes AskUserQuestion inside PermissionRequest
if tool_name.lower() in ("askuserquestion", "ask_question", "request_user_input"):
    qs = tool_input.get("questions") if isinstance(tool_input.get("questions"), list) else []
    if qs and isinstance(qs[0], dict):
        q0 = qs[0]
        q_title = str(q0.get("question") or q0.get("title") or "请选择执行方案")
        opts = []
        for o in (q0.get("options") or []):
            if isinstance(o, str) and o.strip():
                opts.append(o.strip())
            elif isinstance(o, dict):
                lbl = str(o.get("label") or o.get("title") or o.get("text") or "").strip()
                desc = str(o.get("description") or "").strip()
                if lbl:
                    opts.append(f"{lbl}（{desc}）" if desc else lbl)
        if opts:
            payload["waiting_kind"] = "choice"
            payload["choice_question"] = q_title
            payload["choice_options"] = opts[:6]
            payload["message"] = q_title

if not payload.get("message"):
    if tool_name and detail:
        payload["message"] = f"请求执行 {tool_name}: {str(detail).splitlines()[0][:110]}"
    elif tool_name:
        payload["message"] = f"等待审批工具权限：{tool_name}"
    else:
        payload["message"] = "需要你审批电脑操作权限"

req = urllib.request.Request(
    "http://127.0.0.1:47891/approval/wait",
    data=json.dumps(payload).encode("utf-8"),
    headers={"Content-Type": "application/json"},
    method="POST",
)
try:
    with urllib.request.urlopen(req, timeout=165) as resp:
        res = json.loads(resp.read().decode("utf-8", errors="ignore") or "{}")
        decision = str(res.get("decision") or "").lower()
        if decision == "allow":
            out = {
                "hookSpecificOutput": {
                    "hookEventName": "PermissionRequest",
                    "decision": {"behavior": "allow"},
                }
            }
            sys.stdout.write(json.dumps(out, ensure_ascii=False))
            sys.stdout.flush()
        elif decision == "deny":
            out = {
                "hookSpecificOutput": {
                    "hookEventName": "PermissionRequest",
                    "decision": {
                        "behavior": "deny",
                        "message": str(res.get("message") or "用户在飞书远程拒绝了本次权限请求"),
                    },
                }
            }
            sys.stdout.write(json.dumps(out, ensure_ascii=False))
            sys.stdout.flush()
except Exception:
    # Timeout or cancelled: output nothing so CLI falls back seamlessly to local terminal prompt
    pass
PY
  exit 0
fi

# Standard non-blocking background telemetry path
python3 - "$AGENT" "$EVENT" "$INPUT" <<'PY' >/dev/null 2>&1 &
import sys, os, json, re, subprocess, urllib.request, urllib.parse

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

def clean_summary(text: str, limit: int = 1800) -> str:
    if not text:
        return ""
    text = re.sub(r"```[\s\S]*?```", "[代码块]", text)
    text = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", text)
    text = text.replace("**", "").replace("__", "").replace("`", "")
    lines = [re.sub(r"^#{1,6}\s*", "", ln).strip() for ln in text.splitlines()]
    lines = [ln for ln in lines if ln and ln != "---"]
    joined = "\n".join(lines).strip()
    if len(joined) > limit:
        return joined[:limit].rstrip() + "…"
    return joined

def is_guardian_review_json(text: str) -> bool:
    t = (text or "").strip()
    return (
        t.startswith("{")
        and '"risk_level"' in t
        and '"user_authorization"' in t
        and '"outcome"' in t
    )

def inspect_transcript(path: str):
    """Returns (latest_text, latest_phase, is_subagent)."""
    if not path:
        return ("", "", False)
    path = os.path.expanduser(path)
    if not os.path.isfile(path):
        return ("", "", False)
    is_subagent = False
    try:
        with open(path, "rb") as f:
            for _ in range(5):
                raw_ln = f.readline(524288)
                if not raw_ln:
                    break
                ln = raw_ln.decode("utf-8", errors="ignore").strip()
                if not ln.startswith("{"):
                    continue
                try:
                    o = json.loads(ln)
                    p = o.get("payload") or {}
                    src = p.get("source")
                    tsrc = str(p.get("thread_source") or "").lower()
                    if (
                        p.get("parent_thread_id")
                        or "guardian" in tsrc
                        or "subagent" in tsrc
                        or (isinstance(src, dict) and "subagent" in src)
                        or (isinstance(src, str) and ("subagent" in src.lower() or "guardian" in src.lower()))
                    ):
                        is_subagent = True
                        break
                except Exception:
                    pass
            f.seek(0, os.SEEK_END)
            size = f.tell()
            if size > 131072:
                f.seek(size - 131072)
            else:
                f.seek(0)
            tail = f.read().decode("utf-8", errors="ignore")
        for line in reversed(tail.splitlines()):
            line = line.strip()
            if not line.startswith("{"):
                continue
            try:
                obj = json.loads(line)
            except Exception:
                continue
            if obj.get("type") == "assistant" and isinstance(obj.get("message"), dict):
                content = obj["message"].get("content")
                if isinstance(content, str) and content.strip():
                    return (content.strip(), "", is_subagent)
                if isinstance(content, list):
                    texts = [
                        c.get("text", "")
                        for c in content
                        if isinstance(c, dict) and c.get("type") == "text" and c.get("text", "").strip()
                    ]
                    if texts:
                        return ("\n".join(texts).strip(), "", is_subagent)
            p = obj.get("payload")
            if isinstance(p, dict):
                if p.get("last_agent_message"):
                    txt = str(p["last_agent_message"]).strip()
                    ph = "commentary" if txt.startswith("[STATUS]") else "final_answer"
                    return (txt, ph, is_subagent)
                if obj.get("type") == "response_item" and p.get("role") == "assistant":
                    phase = str(p.get("phase") or "").lower()
                    content = p.get("content")
                    if isinstance(content, list):
                        texts = [
                            c.get("text", "")
                            for c in content
                            if isinstance(c, dict) and c.get("type") in ("output_text", "text") and c.get("text", "").strip()
                        ]
                        if texts:
                            joined = "\n".join(texts).strip()
                            if joined.startswith("[STATUS]"):
                                phase = "commentary"
                            return (joined, phase, is_subagent)
    except Exception:
        pass
    return ("", "", is_subagent)

def git_files_summary(cwd: str) -> str:
    if not cwd or not os.path.isdir(cwd):
        return ""
    home = os.path.expanduser("~")
    if os.path.abspath(cwd) in ("/", home):
        return ""
    try:
        res = subprocess.run(
            ["/usr/bin/git", "-C", cwd, "status", "--porcelain", "-uno"],
            capture_output=True,
            text=True,
            timeout=0.35,
        )
        if res.returncode != 0 or not res.stdout.strip():
            return ""
        names = []
        for ln in res.stdout.splitlines():
            if len(ln) > 3:
                path_part = ln[3:].strip().split(" -> ")[-1].strip('"')
                base = os.path.basename(path_part)
                if base and base not in names:
                    names.append(base)
        if not names:
            return ""
        preview = ", ".join(names[:4])
        if len(names) > 4:
            preview += f" 等 {len(names)} 个文件"
        return f"改动文件：{preview}"
    except Exception:
        return ""

data = {}
if raw.strip():
    try:
        parsed = json.loads(raw)
        if isinstance(parsed, dict):
            data = parsed
    except Exception:
        pass

if data:
    if data.get("session_id"):
        payload["session_id"] = str(data["session_id"])
    if data.get("cwd"):
        payload["cwd"] = str(data["cwd"])
        payload["project"] = os.path.basename(str(data["cwd"]).rstrip("/")) or payload["project"]
    if data.get("tool_name"):
        payload["tool_name"] = str(data["tool_name"])
    if data.get("message"):
        payload["message"] = str(data["message"])[:180]
    if data.get("hook_event_name"):
        payload["event"] = str(data["hook_event_name"])
    if data.get("prompt"):
        p = str(data["prompt"]).strip().splitlines()[0][:56]
        if p:
            payload["step"] = p

ev_lower = str(payload.get("event", "")).lower()
tname_lower = str(data.get("tool_name") or payload.get("tool_name") or "").lower()

# Detect Claude Code AskUserQuestion during PreToolUse so Feishu pops a choice card immediately!
if ev_lower in ("pretooluse", "notification", "waiting") and tname_lower in ("askuserquestion", "ask_question", "request_user_input"):
    tinput = data.get("tool_input") if isinstance(data.get("tool_input"), dict) else {}
    qs = tinput.get("questions") if isinstance(tinput.get("questions"), list) else []
    if qs and isinstance(qs[0], dict):
        q0 = qs[0]
        q_title = str(q0.get("question") or q0.get("title") or "请选择接下来的方案")
        opts = []
        for o in (q0.get("options") or []):
            if isinstance(o, str) and o.strip():
                opts.append(o.strip())
            elif isinstance(o, dict):
                lbl = str(o.get("label") or o.get("title") or o.get("text") or "").strip()
                desc = str(o.get("description") or "").strip()
                if lbl:
                    opts.append(f"{lbl}（{desc}）" if desc else lbl)
        if opts:
            payload["event"] = "waiting"
            payload["waiting_kind"] = "choice"
            payload["choice_question"] = q_title
            payload["choice_options"] = opts[:6]
            payload["message"] = q_title
            ev_lower = "waiting"

if ev_lower in ("notification", "waiting") and not payload.get("message"):
    tname = data.get("tool_name") or payload.get("tool_name") or ""
    tinput = data.get("tool_input") if isinstance(data.get("tool_input"), dict) else {}
    detail = tinput.get("command") or tinput.get("file_path") or tinput.get("path") or ""
    if tname and detail:
        payload["message"] = f"请求执行 {tname}: {str(detail).splitlines()[0][:80]}"
    elif tname:
        payload["message"] = f"等待确认工具：{tname}"

MEDIA_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".mp4", ".mov", ".m4v"}

def extract_media_paths(raw_text: str, cwd: str) -> list:
    found = []
    seen = set()

    def try_add(candidate: str):
        if not candidate:
            return
        c = candidate.strip().strip("`'\"()[]<>.,;:")
        if c.startswith("file://"):
            c = c[7:]
        c = urllib.parse.unquote(c)
        if c.startswith("~"):
            c = os.path.expanduser(c)
        elif not os.path.isabs(c) and cwd and os.path.isdir(cwd):
            c = os.path.normpath(os.path.join(cwd, c))
        ext = os.path.splitext(c)[1].lower()
        if ext in MEDIA_EXTS and os.path.isfile(c):
            real = os.path.abspath(c)
            if real not in seen:
                seen.add(real)
                found.append(real)

    if raw_text:
        for m in re.finditer(r"\[[^\]]*\]\(([^)\n]+)\)", raw_text):
            try_add(m.group(1))
        for m in re.finditer(r"[`'\"]([^`'\"\n]+\.(?:png|jpg|jpeg|webp|gif|mp4|mov|m4v))[`'\"]", raw_text, re.IGNORECASE):
            try_add(m.group(1))
        for m in re.finditer(r"((?:file:///|/|~/|\./)[^\s`'\"()<>]+\.(?:png|jpg|jpeg|webp|gif|mp4|mov|m4v))", raw_text, re.IGNORECASE):
            try_add(m.group(1))

    return found[:8]

if ev_lower in ("stop", "completed", "done"):
    t_reply, t_phase, is_subagent = inspect_transcript(str(data.get("transcript_path") or ""))
    if is_subagent or data.get("parent_thread_id"):
        sys.exit(0)
    raw_reply = str(data.get("last_assistant_message") or data.get("last_agent_message") or "").strip() or t_reply
    if is_guardian_review_json(raw_reply):
        sys.exit(0)
    explicit_phase = str(data.get("phase") or t_phase or "").lower()
    if explicit_phase == "commentary" or raw_reply.lstrip().startswith("[STATUS]"):
        payload["event"] = "progress_update"
        cleaned_prog = clean_summary(raw_reply.replace("[STATUS]", "").strip(), limit=1200)
        payload["reply_summary"] = cleaned_prog
        payload["message"] = cleaned_prog.splitlines()[0][:72] if cleaned_prog else "阶段进展汇报"
    else:
        media = extract_media_paths(raw_reply, str(payload.get("cwd") or ""))
        if media:
            payload["media_paths"] = media
        summary = clean_summary(raw_reply, limit=1800)
        if summary:
            payload["reply_summary"] = summary
            first_line = summary.splitlines()[0][:72]
            if first_line and not payload.get("message"):
                payload["message"] = first_line
        files_note = git_files_summary(str(payload.get("cwd") or ""))
        if files_note:
            payload["files_summary"] = files_note

req = urllib.request.Request(
    "http://127.0.0.1:47891/event",
    data=json.dumps(payload).encode("utf-8"),
    headers={"Content-Type": "application/json"},
    method="POST",
)
try:
    urllib.request.urlopen(req, timeout=0.8)
except Exception:
    pass
PY
exit 0
