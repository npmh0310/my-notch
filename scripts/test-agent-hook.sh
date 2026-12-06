#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
export MYNOTCH_AGENTS_DIR="$(mktemp -d)"
trap 'rm -rf -- "$MYNOTCH_AGENTS_DIR"' EXIT
export AI_APPROVE_ALLOW="$MYNOTCH_AGENTS_DIR/approve-allow.txt"
export CLAUDE_CONFIG_DIR="$MYNOTCH_AGENTS_DIR/claude-home" CODEX_HOME="$MYNOTCH_AGENTS_DIR/codex-home"
unset AI_DISPATCH AI_KIND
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
# The profile dir names the account for ai-worker and the AI tab's quota.
/usr/bin/python3 -c 'import json, os, sys
got = json.load(open(sys.argv[1])).get("profile")
assert got == os.path.abspath(sys.argv[2]), f"profile: expected {sys.argv[2]}, got {got}"
print("profile:", got)' "$MYNOTCH_AGENTS_DIR/codex-hook-selftest.json" "$CODEX_HOME"
# An unreadable config keeps the account already recorded.
rm "$CLAUDE_CONFIG_DIR/.claude.json"
printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"UserPromptSubmit","prompt":"y"}' |
    /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_account "$STATE_FILE" tp@example.com

# ai-worker passes the task kind and dispatch id through the environment; null without it.
assert_worker() {
    /usr/bin/python3 -c 'import json, sys
state = json.load(open(sys.argv[1]))
got = [state.get("kind") or "", state.get("dispatch") or ""]
assert got == sys.argv[2:], f"worker: expected {sys.argv[2:]}, got {got}"
print("worker:", got)' "$STATE_FILE" "$1" "$2"
}
printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"SessionStart"}' |
    AI_KIND=impl AI_DISPATCH=w1 /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_worker impl w1
printf '%s\n' '{"session_id":"hook-selftest","hook_event_name":"SessionStart"}' |
    env -u AI_KIND -u AI_DISPATCH /usr/bin/python3 "$SCRIPT_DIR/agent-hook.py" claude "$$"
assert_worker "" ""

/usr/bin/python3 - "$SCRIPT_DIR/agent-hook.py" <<'PY'
import json
import os
from pathlib import Path
import subprocess
import sys
import time

root = Path(os.environ["MYNOTCH_AGENTS_DIR"])
approvals = root / "approvals"
rules = Path(os.environ["AI_APPROVE_ALLOW"])
pgrep = root / "pgrep"
pgrep.write_text('#!/bin/sh\n[ "$#" = 2 ] && [ "$1" = -x ] && [ "$2" = MyNotch ]'
                 ' && [ "$MYNOTCH_TEST_RUNNING" = 1 ]\n')
pgrep.chmod(0o700)
env = dict(os.environ, PATH=str(root) + ":" + os.environ["PATH"], TMPDIR=str(root),
           MYNOTCH_TEST_RUNNING="1", MYNOTCH_APPROVAL_WAIT="4")
script = [sys.executable, sys.argv[1], "codex"]


def payload(command, **tool_input):
    return json.dumps({
        "session_id": "hook-selftest", "hook_event_name": "PermissionRequest",
        "cwd": str(root), "tool_name": "Bash", "tool_input": dict(tool_input, command=command),
    })


def assert_response(output, expected):
    if expected is None:
        assert output == "", output
    else:
        data = json.loads(output)["hookSpecificOutput"]
        assert data["hookEventName"] == "PermissionRequest", data
        assert data["decision"]["behavior"] == expected and data["decision"]["message"], data


def manual(command, expected, **tool_input):
    run = subprocess.run(script, input=payload(command, **tool_input), env=env, text=True,
                         capture_output=True, check=True, timeout=5)
    assert bool(run.stdout) == (expected is not None), (command, expected, run.stdout, run.stderr)
    assert_response(run.stdout, expected)
    assert not list(approvals.glob("*"))


def worker(command, level, choice, expected, wait="4"):
    started = time.monotonic()
    worker_env = dict(env, AI_DISPATCH="w-selftest", MYNOTCH_APPROVAL_WAIT=wait)
    with subprocess.Popen(script, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          env=worker_env, text=True) as process:
        process.stdin.write(payload(command))
        process.stdin.close()
        try:
            request = None
            while request is None and time.monotonic() - started < 3 and process.poll() is None:
                request = next(approvals.glob("*.json"), None)
                if request is None:
                    time.sleep(0.02)
            assert request is not None, f"Missing approval request: {command}"
            data = json.loads(request.read_text())
            assert data == dict(id=request.stem, session="hook-selftest", dispatch="w-selftest",
                                agent="codex", account="hoang@example.com", cwd=str(root),
                                command=command, level=level, reason=data["reason"], at=data["at"]), data
            assert data["reason"] and abs(data["at"] - time.time()) < 10, data
            if choice:
                tmp = request.with_suffix(".tmp")
                tmp.write_text(choice)
                tmp.rename(request.with_suffix(".decision"))
            assert process.wait(timeout=5) == 0
            assert_response(process.stdout.read(), expected)
            assert not list(approvals.glob("*")), list(approvals.glob("*"))
            if choice is None:
                assert time.monotonic() - started >= float(wait)
        finally:
            if process.poll() is None:
                process.kill()


seed_rules = "git push\ncurl https://x\nrm -rf /var/empty\ntime git push\nTRACE=1 git push\n"
rules.write_text(seed_rules)
script_file = root / "script.py"
script_file.touch()
(root / "run.sh").touch()
(root / "out-link").symlink_to("/var/empty")
for command in ("git status && rg x | head", "git diff; git log\nls", "npm test", "npm run check",
                "make test", "xcodebuild test", "curl -sS http://localhost:3100/health",
                "open -R file", "tmux capture-pane -p -t @35 -S -12; ls -l /tmp", "tmux list-windows -t factory",
                "curl -sS -o /dev/null -w '%{http_code}' http://localhost:3100/", 'printf "%s\\n" "a | b" > "$TMPDIR/output"',
                "cat < input > output 2>&1", "python3 script.py", "bash run.sh", "sh run.sh x",
                "for w in a b; do git status; done", "for w in a b\ndo\n  rm -rf scratch\ndone",
                "if git diff --quiet; then echo ok; else echo no; fi", "timeout 30 npm test", "nohup make test",
                "sed -i '' 's/a/b/g' file.txt", "sed -i.bak -e 's/the end/x/' file.txt", "sed -i -e 's/a/b/' file.txt", "kill 1234",
                "kill -9 1234 5678", "pkill -x MyNotch", "killall node", "node script.py", "rm -rf scratch",
                '"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless --screenshot=shot.png'):
    manual(command, "allow")
manual("scripts/gate.sh hook", "allow", workdir=str(Path(sys.argv[1]).resolve().parents[1]))
manual("touch relative.txt", None, workdir="/var/empty")
manual("mystery sync workspace extra", None)
manual("git status && mystery sync workspace extra", None)
manual("./git status", None)
manual("tmux send-keys -t @35 y Enter", None)
for command in ("rm -rf /var/empty", "git push", "curl https://x", "git status && sudo true",
                "rg --pre=helper x | head", "git -C . reset --hard", "curl -sSL http://localhost/",
                "npm install", "wget https://x", 'echo "$(git push)"', "cat x > out-link/result",
                "time git push", "TRACE=1 git push", "for w in a; do git push; done", "timeout 5 rm -rf /var/empty",
                "bash /var/empty/x.sh", "bash -c 'git status'", "sed -i '' 's/a/b/' /etc/hosts",
                "sed -i '' 's/a/b/w /var/empty/x' file.txt", "sed -i '' -f cmds file.txt", "sed -i -e 's/a/b/' /etc/hosts", "kill -9 -1", "kill 0",
                "pkill -f .", "pkill -u other node", "killall a"):
    manual(command, None)
    worker(command, "danger", "deny", "deny")

worker("git push", "danger", "allow", "allow")
worker("curl https://x", "danger", "always", None)
assert rules.read_text() == seed_rules
worker("something new", "unknown", "allow", "allow")
worker("mystery sync workspace extra", "unknown", "always", "allow")
assert rules.read_text().splitlines()[-1] == "mystery sync workspace"
manual("mystery sync workspace again", "allow")
# A learned prefix never covers a command run or deleted through it (find -exec rm).
with open(rules, "a") as file:
    file.write("find . -type\n")
manual("find . -type f", "allow")
manual("find . -type f -exec /bin/rm /Users/Shared/victim \\;", None)
manual("find . -type f -delete", None)
# A curlrc can redirect even a localhost call.
curl_home = root / "curl-home"
curl_home.mkdir()
(curl_home / ".curlrc").write_text("url = https://example.com\n")
env["CURL_HOME"] = str(curl_home)
manual("curl -sS http://localhost:3100/health", None)
del env["CURL_HOME"]
manual("mystery sync workspace-other", None)
manual("mystery sync workspace; git push", None)
worker("something new", "unknown", "invalid", None)
worker("something new", "unknown", None, None, wait="1")

run = subprocess.run(script, input=payload("something new"), text=True, capture_output=True,
                     check=True, timeout=5, env=dict(env, AI_DISPATCH="w-selftest", MYNOTCH_TEST_RUNNING="0"))
assert_response(run.stdout, None)
assert not list(approvals.glob("*"))
run = subprocess.run(script, input=payload("git status"), text=True, capture_output=True,
                     check=True, timeout=5, env=dict(env, AI_APPROVE_ALLOW=str(root)))
assert_response(run.stdout, None)
print("permissions: safe/danger/unknown, allow/deny/always, timeout and CLI fallback")
PY

# Installer, with HOME inside the temp dir so the real one is never touched.
FAKE="$MYNOTCH_AGENTS_DIR/install"
mkdir -p "$FAKE/.codex-x" "$FAKE/.codex"
printf '%s\n' '[hooks.state."k"]' 'trusted_hash = "abc"' > "$FAKE/.codex-x/config.toml"
cp "$FAKE/.codex-x/config.toml" "$FAKE/original.toml"
printf '%s\n' '[features]' 'hooks = false' 'other = true' > "$FAKE/.codex/config.toml"
install_hooks() {
    HOME="$FAKE" /usr/bin/python3 "$SCRIPT_DIR/install-agent-hooks.py" "$FAKE/.claude-x" "$FAKE/.codex-x" "$@" >/dev/null
}
assert_installed() {
    /usr/bin/python3 - "$FAKE" "$1" <<'PY'
import json
import sys

fake, count = sys.argv[1], int(sys.argv[2])
for name in (".codex-x/hooks.json", ".claude-x/settings.json", ".codex/hooks.json", ".claude/settings.json"):
    with open(fake + "/" + name) as file:
        hooks = json.load(file)["hooks"]
    for event in set(hooks) | {"Stop", "PermissionRequest"}:
        timeouts = [hook["timeout"] for group in hooks.get(event, []) for hook in group["hooks"]
                    if "MyNotch/agent-hook.py" in hook["command"]]
        assert timeouts == [610 if event == "PermissionRequest" else 5] * count, (name, event, timeouts)
original = open(fake + "/original.toml").read()
assert open(fake + "/.codex-x/config.toml").read() == original + "\n[features]\nhooks = true\n"
assert open(fake + "/.codex-x/config.toml.mynotch-backup").read() == original
assert open(fake + "/.codex/config.toml").read() == "[features]\nhooks = true\nother = true\n"
print("installer entries per file:", count)
PY
}
install_hooks
assert_installed 1
# Without arguments, profiles hooked before are updated too (an old 5 s PermissionRequest timeout becomes 610).
/usr/bin/python3 -c 'import json, sys
path = sys.argv[1]; config = json.load(open(path))
for group in config["hooks"]["PermissionRequest"]:
    for hook in group["hooks"]: hook["timeout"] = 5
json.dump(config, open(path, "w"))' "$FAKE/.codex-x/hooks.json"
HOME="$FAKE" /usr/bin/python3 "$SCRIPT_DIR/install-agent-hooks.py" >/dev/null
assert_installed 1
install_hooks
assert_installed 1
install_hooks --remove
assert_installed 0
printf '%s\n' '[features]' 'other = true' > "$FAKE/.codex/config.toml"
install_hooks
assert_installed 1
echo "installer adds hooks to an existing [features]"
printf '%s\n' '["features"]' '"hooks" = false # default = false' > "$FAKE/.codex/config.toml"
install_hooks
printf '%s\n' '["features"]' '"hooks" = true # default = false' | diff - "$FAKE/.codex/config.toml"
echo "installer handles quoted keys and keeps comments"
