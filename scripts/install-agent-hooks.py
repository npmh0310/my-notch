#!/usr/bin/python3
"""Adds MyNotch's agent-status hook to Claude Code and Codex, next to the hooks already there (Orca's).

  scripts/install-agent-hooks.py                    # ~/.claude and ~/.codex
  scripts/install-agent-hooks.py ~/.claude-work     # also these Claude config dirs
  scripts/install-agent-hooks.py --remove           # take MyNotch's entries out again

Run it again after moving the repo or editing agent-hook.py: it replaces its own entries, never duplicates them.
Each settings file is backed up to <file>.mynotch-backup before the first change.
"""
import json
import os
import shutil
import sys

HOME = os.path.expanduser("~")
HOOK = os.path.join(HOME, "Library/Application Support/MyNotch/agent-hook.py")
MARK = "MyNotch/agent-hook.py"
CLAUDE_EVENTS = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest",
                 "Notification", "Stop", "StopFailure", "SessionEnd"]
CODEX_EVENTS = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop"]


def patch(path, agent, events, remove):
    if not os.path.exists(path) and remove:
        return
    try:
        with open(path) as file:
            config = json.load(file)
    except FileNotFoundError:
        config = {}
    hooks = config.setdefault("hooks", {})
    for event in list(hooks):
        hooks[event] = [group for group in hooks[event]
                        if not any(MARK in hook.get("command", "") for hook in group.get("hooks", []))]
        if not hooks[event]:
            del hooks[event]
    if not remove:
        command = f'/usr/bin/python3 "{HOOK}" {agent} "$PPID"'
        for event in events:
            hooks.setdefault(event, []).append({"hooks": [{"type": "command", "command": command, "timeout": 5}]})
    backup = path + ".mynotch-backup"
    if os.path.exists(path) and not os.path.exists(backup):
        shutil.copy2(path, backup)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as file:
        json.dump(config, file, indent=2, ensure_ascii=False)
        file.write("\n")
    print(("Removed from " if remove else "Hooked ") + path)


def main():
    remove = "--remove" in sys.argv
    claude_dirs = [os.path.join(HOME, ".claude")] + [os.path.expanduser(a) for a in sys.argv[1:] if a != "--remove"]
    if not remove:
        os.makedirs(os.path.dirname(HOOK), exist_ok=True)
        shutil.copy2(os.path.join(os.path.dirname(os.path.abspath(__file__)), "agent-hook.py"), HOOK)
    for folder in claude_dirs:
        patch(os.path.join(folder, "settings.json"), "claude", CLAUDE_EVENTS, remove)
    patch(os.path.join(HOME, ".codex/hooks.json"), "codex", CODEX_EVENTS, remove)
    print("Restart running agents (or open new ones) so they load the hooks.")


if __name__ == "__main__":
    main()
