#!/usr/bin/python3
"""Adds MyNotch's agent-status hook to Claude Code and Codex, next to the hooks already there (Orca's).

  scripts/install-agent-hooks.py                    # ~/.claude and ~/.codex
  scripts/install-agent-hooks.py ~/.claude-ha ~/.codex-ngph
                                                    # also these homes: ".codex*" is Codex, anything else Claude
  scripts/install-agent-hooks.py --remove           # take MyNotch's entries out again

Run it again after moving the repo or editing agent-hook.py: it replaces its own entries, never duplicates them.
Codex homes also get `hooks = true` under [features] in config.toml (--remove leaves it on).
Each settings file is backed up to <file>.mynotch-backup before the first change.
"""
import json
import os
import re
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
            timeout = 610 if event == "PermissionRequest" else 5
            hooks.setdefault(event, []).append({"hooks": [{"type": "command", "command": command, "timeout": timeout}]})
    write(path, json.dumps(config, indent=2, ensure_ascii=False) + "\n")
    print(("Removed from " if remove else "Hooked ") + path)


def write(path, text):
    backup = path + ".mynotch-backup"
    if os.path.exists(path) and not os.path.exists(backup):
        shutil.copy2(path, backup)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as file:
        file.write(text)


def enable_codex_hooks(path):
    try:
        with open(path) as file:
            text = file.read()
    except FileNotFoundError:
        text = ""
    # shortcut: line-based edit (system python has no tomllib); inline or dotted `features` is left to the user.
    features, hooks = (rf"""(?:{name}|"{name}"|'{name}')""" for name in ("features", "hooks"))
    if re.search(rf"(?m)^[ \t]*{features}[ \t]*[.=]", text):
        print(f"Skipped {path}: set `hooks = true` for `features` by hand.")
        return
    lines = text.splitlines(keepends=True)
    start = next((i for i, line in enumerate(lines) if re.match(rf"\s*\[\s*{features}\s*\]\s*(#.*)?$", line)), None)
    if start is None:
        gap = "" if not text else "\n" if text.endswith("\n") else "\n\n"
        new = text + gap + "[features]\nhooks = true\n"
    else:
        end = next((i for i in range(start + 1, len(lines)) if lines[i].lstrip().startswith("[")), len(lines))
        key = next((i for i in range(start + 1, end) if re.match(rf"\s*{hooks}\s*=", lines[i])), None)
        if key is None:
            lines[start] = lines[start].rstrip("\n") + "\nhooks = true\n"
        else:
            lines[key] = re.sub(r"^([^=#]*=\s*)false\b", r"\1true", lines[key])
        new = "".join(lines)
    if new != text:
        write(path, new)
        print("Enabled hooks in " + path)


def main():
    remove = "--remove" in sys.argv
    claude_dirs = [os.path.join(HOME, ".claude")]
    codex_dirs = [os.path.join(HOME, ".codex")]
    for arg in sys.argv[1:]:
        if arg == "--remove":
            continue
        folder = os.path.normpath(os.path.expanduser(arg))
        dirs = codex_dirs if os.path.basename(folder).startswith(".codex") else claude_dirs
        if folder not in dirs:
            dirs.append(folder)
    # Profiles hooked before (~/.claude-hieu, ~/.codex-ngph) stay in step: a new hook or timeout reaches them too.
    for name in sorted(os.listdir(HOME)):
        folder = os.path.join(HOME, name)
        for prefix, dirs, config in ((".claude-", claude_dirs, "settings.json"), (".codex-", codex_dirs, "hooks.json")):
            try:
                hooked = name.startswith(prefix) and MARK in open(os.path.join(folder, config)).read()
            except OSError:
                hooked = False
            if hooked and folder not in dirs:
                dirs.append(folder)
    if not remove:
        os.makedirs(os.path.dirname(HOOK), exist_ok=True)
        shutil.copy2(os.path.join(os.path.dirname(os.path.abspath(__file__)), "agent-hook.py"), HOOK)
    for folder in claude_dirs:
        patch(os.path.join(folder, "settings.json"), "claude", CLAUDE_EVENTS, remove)
    for folder in codex_dirs:
        patch(os.path.join(folder, "hooks.json"), "codex", CODEX_EVENTS, remove)
        if not remove:
            enable_codex_hooks(os.path.join(folder, "config.toml"))
    if not remove:
        for folder in codex_dirs[1:]:
            print(f'New Codex home: run `CODEX_HOME="{folder}" codex` once to approve the hooks.')
    print("Restart running agents (or open new ones) so they load the hooks.")


if __name__ == "__main__":
    main()
