#!/usr/bin/env python3
"""
Safely installs NotchAgent hook entries into ~/.claude/settings.json and ~/.codex/hooks.json.
Preserves all existing user settings and third-party hooks (e.g. ulanzi-studio).
Creates timestamped backups before writing.
"""
import json
import os
import shutil
import time

HOME = os.path.expanduser("~")
HOOK_BIN = os.path.join(HOME, ".local", "bin", "notch-agent-hook")

CLAUDE_EVENTS = [
    "SessionStart",
    "UserPromptSubmit",
    "PreToolUse",
    "PostToolUse",
    "PermissionRequest",
    "Notification",
    "Stop",
    "SessionEnd",
]

CODEX_EVENTS = [
    "SessionStart",
    "UserPromptSubmit",
    "PreToolUse",
    "PostToolUse",
    "PermissionRequest",
    "Stop",
]


def backup_file(path: str):
    if os.path.exists(path):
        ts = time.strftime("%Y%m%d-%H%M%S")
        shutil.copy2(path, f"{path}.notch-backup-{ts}")


def install_claude_hooks():
    path = os.path.join(HOME, ".claude", "settings.json")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    data = {}
    if os.path.exists(path):
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)

    hooks = data.setdefault("hooks", {})
    changed = False

    for ev in CLAUDE_EVENTS:
        entries = hooks.setdefault(ev, [])
        already = any(
            isinstance(item, dict)
            and any("notch-agent-hook" in str(h.get("command", "")) for h in item.get("hooks", []) if isinstance(h, dict))
            for item in entries
        )
        if not already:
            entry = {
                "hooks": [
                    {
                        "type": "command",
                        "command": f'"{HOOK_BIN}" claude "{ev}"',
                        "timeout": 180 if ev == "PermissionRequest" else 5,
                    }
                ]
            }
            if ev in ("PreToolUse", "PostToolUse", "PermissionRequest", "Notification"):
                entry["matcher"] = "*"
            entries.append(entry)
            changed = True
        elif ev == "PermissionRequest":
            for item in entries:
                if isinstance(item, dict):
                    for h in item.get("hooks", []):
                        if isinstance(h, dict) and "notch-agent-hook" in str(h.get("command", "")) and h.get("timeout", 5) < 120:
                            h["timeout"] = 180
                            changed = True

    if changed:
        backup_file(path)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
        print(f"[OK] Installed NotchAgent hooks into {path}")
    else:
        print(f"[SKIP] NotchAgent hooks already present in {path}")


def install_codex_hooks():
    path = os.path.join(HOME, ".codex", "hooks.json")
    if not os.path.exists(os.path.dirname(path)):
        return
    data = {}
    if os.path.exists(path):
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)

    hooks = data.setdefault("hooks", {})
    changed = False

    for ev in CODEX_EVENTS:
        entries = hooks.setdefault(ev, [])
        already = any(
            isinstance(item, dict)
            and (
                item.get("name") == "notch-agent"
                or any("notch-agent-hook" in str(h.get("command", "")) for h in item.get("hooks", []) if isinstance(h, dict))
            )
            for item in entries
        )
        if not already:
            entries.append({
                "name": "notch-agent",
                "matcher": "*",
                "hooks": [
                    {
                        "type": "command",
                        "command": f'"{HOOK_BIN}" codex "{ev}"',
                        "timeout": 180 if ev == "PermissionRequest" else 5,
                    }
                ],
            })
            changed = True
        elif ev == "PermissionRequest":
            for item in entries:
                if isinstance(item, dict):
                    for h in item.get("hooks", []):
                        if isinstance(h, dict) and "notch-agent-hook" in str(h.get("command", "")) and h.get("timeout", 5) < 120:
                            h["timeout"] = 180
                            changed = True

    if changed:
        backup_file(path)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
        print(f"[OK] Installed NotchAgent hooks into {path}")
    else:
        print(f"[SKIP] NotchAgent hooks already present in {path}")


if __name__ == "__main__":
    install_claude_hooks()
    install_codex_hooks()
