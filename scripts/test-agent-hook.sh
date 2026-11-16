#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
export MYNOTCH_AGENTS_DIR="$(mktemp -d)"
trap 'rm -rf -- "$MYNOTCH_AGENTS_DIR"' EXIT
STATE_FILE="$MYNOTCH_AGENTS_DIR/claude-hook-selftest.json"

assert_state() {
    /usr/bin/python3 - "$STATE_FILE" "$1" "$2" <<'PY'
import json
import os
import sys

path, expected, event = sys.argv[1:]
if expected == "absent":
    assert not os.path.exists(path), f"{event}: session file still exists"
else:
    with open(path) as file:
        state = json.load(file)
    assert state["state"] == expected, f"{event}: expected {expected}, got {state['state']}"
    if event == "UserPromptSubmit":
        assert state["prompt"] == "First line Second line", state["prompt"]
print(f"{event}: {expected}")
PY
}

printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"SessionStart"}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_state idle SessionStart

printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"UserPromptSubmit","prompt":"First line\nSecond line"}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_state working UserPromptSubmit

printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"pwd"}}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_state working PreToolUse

printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"pwd"}}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_state waiting PermissionRequest

printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"pwd"},"tool_response":"/tmp"}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_state working PostToolUse

printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"Stop","last_assistant_message":"Done"}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_state done Stop

printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"SessionEnd"}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_state absent SessionEnd

assert_model() {
    /usr/bin/python3 -c 'import json, sys
model = json.load(open(sys.argv[1])).get("model")
assert model == sys.argv[2], f"model: expected {sys.argv[2]}, got {model}"
print("model:", model)' "$1" "$2"
}

# Claude: the newest real model in the transcript tail; "<synthetic>" entries are skipped.
TRANSCRIPT="$MYNOTCH_AGENTS_DIR/transcript.jsonl"
printf '%s\n' '{"message":{"model":"claude-old"}}' '{"message":{"model":"claude-opus-5-5"}}' '{"message":{"model":"<synthetic>"}}' > "$TRANSCRIPT"
printf '{"session_id":"hook-selftest","hook_event_name":"UserPromptSubmit","prompt":"x","transcript_path":"%s"}\n' "$TRANSCRIPT" |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_model "$STATE_FILE" claude-opus-5-5

# Codex sends the model in the payload.
printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"UserPromptSubmit","prompt":"x","model":"gpt-6.1"}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" codex "$$"
assert_model "$MYNOTCH_AGENTS_DIR/codex-hook-selftest.json" gpt-6.1

# Each tool call is kept as a step; a new request starts the list again.
for command in "make build" "make test"; do
    printf '{"session_id":"hook-selftest","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"%s"}}\n' "$command" |
        /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
done
/usr/bin/python3 -c 'import json, sys
steps = json.load(open(sys.argv[1]))["steps"]
assert [s["target"] for s in steps] == ["make build", "make test"], steps
print("steps:", len(steps))' "$STATE_FILE"
printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"Stop","last_assistant_message":"Xong.\n**103** test đạt"}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
/usr/bin/python3 -c 'import json, sys
state = json.load(open(sys.argv[1]))
assert state["result"] == "Xong.\n**103** test đạt", state["result"]
print("result kept with line breaks")' "$STATE_FILE"

# Account: Claude reads $CLAUDE_CONFIG_DIR/.claude.json, Codex decodes the id_token in $CODEX_HOME/auth.json.
export CLAUDE_CONFIG_DIR="$MYNOTCH_AGENTS_DIR/claude-home" CODEX_HOME="$MYNOTCH_AGENTS_DIR/codex-home"
mkdir -p "$CLAUDE_CONFIG_DIR" "$CODEX_HOME"
printf '%s\n' '{"oauthAccount":{"emailAddress":"tp@example.com"}}' > "$CLAUDE_CONFIG_DIR/.claude.json"
/usr/bin/python3 -c 'import base64, json, sys
part = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip("=")
token = ".".join([part({"alg": "none"}), part({"email": "hoang@example.com"}), "sig"])
json.dump({"tokens": {"id_token": token}}, open(sys.argv[1], "w"))' "$CODEX_HOME/auth.json"
assert_account() {
    /usr/bin/python3 -c 'import json, sys
account = json.load(open(sys.argv[1])).get("account")
assert account == sys.argv[2], f"account: expected {sys.argv[2]}, got {account}"
print("account:", account)' "$1" "$2"
}
printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"UserPromptSubmit","prompt":"x"}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_account "$STATE_FILE" tp@example.com
printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"SessionStart"}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" codex "$$"
assert_account "$MYNOTCH_AGENTS_DIR/codex-hook-selftest.json" hoang@example.com
# An unreadable config keeps the account already recorded.
rm "$CLAUDE_CONFIG_DIR/.claude.json"
printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"UserPromptSubmit","prompt":"y"}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_account "$STATE_FILE" tp@example.com
