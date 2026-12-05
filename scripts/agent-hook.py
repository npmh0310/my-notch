#!/usr/bin/python3
"""Claude Code / Codex hook: writes each session's current state to a small JSON file MyNotch watches.

Usage (from the agent's hook config): /usr/bin/python3 agent-hook.py <claude|codex> "$PPID"
Reads the hook payload on stdin. Prints nothing and always exits 0, so it never changes what the agent does.
"""
import base64
import json
import os
import re
import sys
import time

FOLDER = os.environ.get("MYNOTCH_AGENTS_DIR") or os.path.expanduser("~/Library/Application Support/MyNotch/agents")


def short(text, limit=160):
    text = " ".join(str(text or "").split())
    return text if len(text) <= limit else text[: limit - 1] + "…"


def tool_target(args):
    """What a tool call acts on: a file name, a command, a pattern."""
    args = args if isinstance(args, dict) else {}
    target = args.get("file_path") or args.get("path") or args.get("notebook_path")
    if target:
        target = os.path.basename(str(target))
    else:
        command = args.get("command")
        if isinstance(command, list):
            command = " ".join(map(str, command))
        target = command or args.get("pattern") or args.get("description") or args.get("url") or args.get("query")
    return short(target, 120) or None


def tool_summary(name, args):
    """'Edit · NotchModel.swift', 'Bash · make test'."""
    target = tool_target(args)
    return short(f"{name} · {target}" if target else name, 120)


def last_model(payload):
    """Codex sends `model`; Claude doesn't, so take the newest one in the tail of its transcript."""
    if payload.get("model"):
        return str(payload["model"])
    path = payload.get("transcript_path")
    if not path:
        return None
    try:
        with open(path, "rb") as file:
            file.seek(0, os.SEEK_END)
            file.seek(max(0, file.tell() - 65536))
            found = re.findall(rb'"model"\s*:\s*"([^"<][^"]*)"', file.read())
    except OSError:
        return None
    return found[-1].decode("utf-8", "replace") if found else None


def account_email(agent):
    """The signed-in account's email, from the agent's own config dir (Orca gives each account its own)."""
    try:
        if agent == "codex":
            home = os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex")
            with open(os.path.join(home, "auth.json")) as file:
                token = json.load(file)["tokens"]["id_token"]
            part = token.split(".")[1]
            email = json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))).get("email")
        else:
            folder = os.environ.get("CLAUDE_CONFIG_DIR")
            path = os.path.join(folder, ".claude.json") if folder else os.path.expanduser("~/.claude.json")
            with open(path) as file:
                email = json.load(file)["oauthAccount"]["emailAddress"]
    except (OSError, ValueError, KeyError, IndexError, TypeError, AttributeError):
        return None
    return str(email) if email else None


def update(state, payload, event):
    if event == "SessionStart":
        state.update(state="idle", detail="Mới mở phiên")
    elif event == "UserPromptSubmit":
        state.update(state="working", detail="Đang suy nghĩ…", prompt=short(payload.get("prompt"), 300), steps=[], result=None)
    elif event == "PreToolUse":
        name, args = payload.get("tool_name", "Tool"), payload.get("tool_input")
        step = {"tool": name, "target": tool_target(args), "at": time.time()}
        # The last 40 tool calls of this request: what MyNotch lists as "what it did".
        state.update(state="working", detail=tool_summary(name, args), steps=(state.get("steps") or [])[-39:] + [step])
    elif event == "PostToolUse":
        # After a permission prompt is answered, this is the first sign the agent moved on.
        state["state"] = "working"
    elif event == "PermissionRequest":
        state.update(state="waiting", detail="Chờ duyệt: " + tool_summary(payload.get("tool_name", "Tool"), payload.get("tool_input")))
    elif event == "Notification":
        message = str(payload.get("message", ""))
        if payload.get("notification_type") == "permission_prompt" or "permission" in message.lower():
            state.update(state="waiting", detail=short(message))
        else:
            return False
    elif event == "Stop":
        message = str(payload.get("last_assistant_message") or "").strip()
        state.update(state="done", detail=short(message) or "Xong lượt, chờ yêu cầu mới", result=message[:1200] or None)
    elif event == "StopFailure":
        state.update(state="error", detail=short(payload.get("error") or payload.get("message")) or "Dừng vì lỗi")
    else:
        return False
    return True


def main():
    agent = sys.argv[1] if len(sys.argv) > 1 else "claude"
    pid = int(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2].isdigit() else os.getppid()
    payload = json.loads(sys.stdin.read() or "{}")
    session = str(payload.get("session_id") or "").replace("/", "_")
    if not session:
        return
    path = os.path.join(FOLDER, f"{agent}-{session}.json")
    event = payload.get("hook_event_name", "")
    if event == "SessionEnd":
        if os.path.exists(path):
            os.remove(path)
        return
    try:
        with open(path) as file:
            state = json.load(file)
    except (OSError, ValueError):
        state = {}
    if not update(state, payload, event):
        return
    if event in ("SessionStart", "UserPromptSubmit", "Stop") or not state.get("model"):
        state["model"] = last_model(payload) or state.get("model")
    if event in ("SessionStart", "UserPromptSubmit") or not state.get("account"):
        state["account"] = account_email(agent) or state.get("account")
    state.update(agent=agent, session=session, cwd=payload.get("cwd") or os.getcwd(), pid=pid,
                 orca=bool(os.environ.get("ORCA_PANE_KEY")), kind=os.environ.get("AI_KIND"),
                 dispatch=os.environ.get("AI_DISPATCH"), updated=time.time())
    os.makedirs(FOLDER, exist_ok=True)
    # Write then rename: MyNotch never reads half a file, and the rename wakes its folder watch.
    temp = f"{path}.{os.getpid()}.tmp"
    with open(temp, "w") as file:
        json.dump(state, file, ensure_ascii=False)
    os.replace(temp, path)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
