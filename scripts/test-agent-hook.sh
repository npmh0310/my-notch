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
