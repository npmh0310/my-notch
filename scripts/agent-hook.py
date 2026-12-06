#!/usr/bin/python3
"""Claude Code / Codex hook: writes each session's current state to a small JSON file MyNotch watches.

Usage (from the agent's hook config): /usr/bin/python3 agent-hook.py <claude|codex> "$PPID"
Reads the hook payload on stdin. Only PermissionRequest can emit a decision.
"""
import base64
import fcntl
import json
import math
import os
import re
import shlex
import subprocess
import sys
import time
import uuid
from pathlib import Path
from urllib.parse import urlsplit

FOLDER = os.environ.get("MYNOTCH_AGENTS_DIR") or os.path.expanduser("~/Library/Application Support/MyNotch/agents")
ALLOW_FILE = os.path.expanduser(os.environ.get("AI_APPROVE_ALLOW") or "~/.config/ai/approve-allow.txt")

# shortcut: only simple shell commands, pipelines and literal redirections are auto-approved.
SHELL_TOKEN = re.compile(
    r"""(?P<space>[ \t]+|\#[^\n]*)|(?P<op>[0-9]*(?:>&[0-9]+|>>|>|<)|&&|\|\||[;|\n])"""
    r"""|(?P<word>(?:'[^']*'|"(?:\\.|[^"\\])*"|\\[^\n]|[^\s;&|<>()'"\\])+)|(?P<other>.)"""
)
READ_COMMANDS = {"cat", "ls", "rg", "grep", "ps", "head", "tail", "echo", "printf"}
DANGER_COMMANDS = {"sudo", "doas", "brew", "pip", "pip3", "npx", "deploy", "flyctl", "vercel",
                   "kubectl", "terraform", "psql", "mysql", "sqlite3", "mongosh", "redis-cli"}
PACKAGE_ACTIONS = {"i", "in", "ins", "inst", "insta", "instal", "install", "ci", "add",
                   "update", "upgrade", "uninstall", "remove", "exec", "dlx", "publish"}
SHELL_WRAPPERS = {"sh", "bash", "zsh", "fish", "env", "eval", "exec", "command", "source", ".", "xargs",
                  "time", "nice", "nohup", "timeout", "gtimeout", "setsid", "builtin", "trap", "coproc",
                  "caffeinate", "!", "if", "then", "else", "elif", "while", "until", "for", "case", "do"}


def shell_tokens(command):
    for token in SHELL_TOKEN.finditer(command):
        kind, value = token.lastgroup, token.group()
        if kind == "space":
            continue
        if kind == "word":
            # Inspect expansions outside single quotes, including inside double quotes.
            active = re.sub(
                r"""(?:'(?:[^']*)'|"(?:\\.|[^"\\])*"|\\.)""",
                lambda m: m[0] if m[0].startswith('"') else "", value,
            )
            if "$(" in active or "`" in active:
                yield "other", value
                continue
            word = shlex.split(value)[0]
            tmp = re.match(r'^"?(\$TMPDIR|\$\{TMPDIR\})(?=/|"|$)', value)
            if tmp and os.environ.get("TMPDIR"):
                word = word.replace(tmp[1], os.environ["TMPDIR"], 1)
                active = active.replace(tmp[1], "", 1)
            if value.startswith("~/"):
                word = os.path.expanduser(word)
            if "$" in active or (value.startswith(("~", "{")) and not value.startswith("~/")):
                kind = "dynamic"
            yield kind, word
        else:
            yield kind, value


def writable_path(path, cwd, roots):
    if not path or path == "-" or any(char in path for char in "$*?[]{}"):
        return False
    resolved = Path(cwd, path).resolve()
    return resolved in roots or any(parent in roots for parent in resolved.parents)


def curl_level(args, local):
    def url(value):
        return urlsplit(value if "://" in value else "//" + value)

    def loopback(target):
        return target.scheme in {"", "http", "https"} and target.hostname in {"localhost", "127.0.0.1", "::1"}

    urls = []
    args = iter(args)
    for arg in args:
        if arg in {"-o", "--output"}:
            target = next(args, "")
            if target != "/dev/null" and not local(target):
                return "danger", "Ghi file ngoài worktree hoặc thư mục tạm"
        elif arg in {"-w", "--write-out"}:
            next(args, "")  # only formats what curl prints
        elif arg in {"-I", "-q", "-4", "-6", "--disable", "--silent", "--show-error", "--fail", "--head"}:
            continue
        elif re.fullmatch(r"-[sSf]+", arg):
            continue
        elif arg.startswith("-"):
            # Redirects, config files, proxies and other options can change the destination.
            return "danger", "Tham số curl cần duyệt"
        else:
            if any(char in arg for char in "{}"):
                return "danger", "Đích curl chứa biểu thức mở rộng"
            urls.append(url(arg))
    if urls and all(map(loopback, urls)):
        # A curlrc can add a url or proxy; then even a localhost call may leave the machine.
        homes = [os.environ.get("CURL_HOME"), os.environ.get("XDG_CONFIG_HOME"), os.path.expanduser("~")]
        if any(home and (os.path.exists(os.path.join(home, ".curlrc")) or os.path.exists(os.path.join(home, "curlrc")))
               for home in homes):
            return "danger", "Có file .curlrc có thể đổi đích"
        return "safe", "Truy cập localhost"
    return "danger", "Truy cập mạng ngoài localhost"


def unwrap(words):
    """Drop shell keywords and wrappers that only run the next command, so the command itself is judged."""
    while words:
        head, rest = os.path.basename(words[0]), words[1:]
        if head in {"do", "then", "else", "elif", "if", "while", "until", "!", "time", "nohup"}:
            words = rest
        elif head in {"timeout", "gtimeout"}:
            while rest and rest[0].startswith("-"):
                rest = rest[2:] if rest[0] in {"-s", "-k", "--signal", "--kill-after"} else rest[1:]
            words = rest[1:]  # the duration
        elif head == "nice":
            words = rest[2:] if rest[:1] == ["-n"] else rest[1:] if rest and rest[0].startswith("-") else rest
        elif head == "caffeinate":
            while rest and rest[0].startswith("-"):
                rest = rest[2:] if rest[0] in {"-t", "-w"} else rest[1:]
            words = rest
        else:
            break
    return words


SED_WRITES = re.compile(r"(?:^|[;\n{}])\s*[0-9,$]*\s*[wWe](?:\s|$)|s(.)(?:\\.|(?!\1).)*\1(?:\\.|(?!\1).)*\1[gpiIm0-9]*[we]")


def command_level(words, cwd, roots):
    name, *args = words
    tool = os.path.basename(name)
    local = lambda path: writable_path(path, cwd, roots)
    action = args[0] if args else ""
    if tool in DANGER_COMMANDS or re.fullmatch(r"pip[23]?\.\d+", tool):
        return "danger", f"Lệnh cần duyệt: {tool}"
    if tool in {"for", "select"}:
        return "safe", "Đầu vòng lặp (lệnh bên trong được xét riêng)"
    if tool in {"done", "fi"} and not args:
        return "safe", "Kết thúc khối lệnh"
    if tool in {"bash", "sh", "zsh"} and action and not action.startswith("-"):
        if local(action) and Path(cwd, action).is_file():
            return "safe", "Chạy script trong worktree/thư mục tạm"
        return "danger", "Script ngoài worktree/thư mục tạm hoặc không xác định"
    if tool == "kill":
        # 0 is the caller's own process group, -1 every process the user owns.
        if any(arg in {"0", "-0", "-1", "1"} for arg in args):
            return "danger", "kill nhắm cả nhóm hoặc mọi tiến trình"
        return "safe", "Dừng tiến trình theo PID"
    if tool in {"pkill", "killall"}:
        targets = [arg for arg in args if not arg.startswith("-")]
        if not targets or any(len(t) < 3 or re.fullmatch(r"[.*^$\\]+", t) for t in targets) or {"-u", "-U"} & set(args):
            return "danger", f"{tool} có thể dừng quá nhiều tiến trình"
        return "safe", "Dừng tiến trình theo tên"
    if tool == "sed" and any(arg.startswith("-i") or arg.startswith("--in-place") for arg in args):
        scripts, files, rest = [], [], iter(args)
        for arg in rest:
            if arg in {"-e", "--expression"}:
                scripts.append(next(rest, ""))
            elif arg in {"-f", "--file"} or arg.startswith("--file="):
                return "danger", "sed đọc script từ file"
            elif arg == "-i" and not scripts:
                suffix = next(rest, "")
                if suffix in {"-e", "--expression"}:
                    scripts.append(next(rest, ""))
                elif suffix.startswith("-"):
                    return "danger", "Tham số sed cần duyệt"
                elif suffix and not suffix.startswith("."):
                    scripts.append(suffix)  # GNU sed: -i takes no suffix, this is the script
            elif arg.startswith("-"):
                continue  # -i.bak, -E, -n: the backup suffix stays next to the file
            elif not scripts:
                scripts.append(arg)
            else:
                files.append(arg)
        if files and all(map(local, files)) and not any(SED_WRITES.search(s) for s in scripts):
            return "safe", "Sửa file trong worktree/thư mục tạm"
        return "danger", "Thao tác ghi file cần duyệt"
    if tool in SHELL_WRAPPERS or re.match(r"^[A-Za-z_]\w*=", name):
        return "danger", "Lệnh có thể chạy một lệnh shell khác"
    if tool == "git":
        # A global option can precede the subcommand (for example, git -C repo push).
        candidates = args if action.startswith("-") else [action]
        if {"push", "commit", "clean"}.intersection(candidates) or (
            "reset" in candidates and any(arg in {"--ha", "--har", "--hard"} for arg in args)
        ):
            return "danger", "Thao tác Git cần duyệt"
        for i, arg in enumerate(args):
            if (arg == "--output" and not local(args[i + 1] if i + 1 < len(args) else "")) or (
                arg.startswith("--output=") and not local(arg.partition("=")[2])
            ):
                return "danger", "Ghi file ngoài worktree hoặc thư mục tạm"
        if action in {"status", "diff", "log", "show"} and "--ext-diff" not in args:
            return "safe", "Xem trạng thái hoặc lịch sử Git"
    if tool == "tmux" and action in {"capture-pane", "capturep", "list-windows", "lsw", "list-panes", "lsp",
                                     "list-sessions", "ls", "display-message", "display", "has-session", "has"}:
        # Read-only: what a coordinator uses to watch its workers. send-keys stays unknown (it could answer a prompt).
        return "safe", "Xem trạng thái tmux"
    if tool in {"npm", "pnpm", "yarn"}:
        if PACKAGE_ACTIONS.intersection(args if action.startswith("-") else [action]):
            return "danger", "Thay đổi package"
        if any(re.match(r"^(deploy|db|migrate)(?:$|[:_-])", arg, re.I) for arg in args):
            return "danger", "Deploy hoặc thao tác cơ sở dữ liệu"
        if tool == "npm" and action in {"test", "run", "run-script"}:
            return "safe", "Chạy script của repo"
    if tool == "curl":
        return curl_level(args, local)
    if tool == "wget":
        return "danger", "wget có thể chuyển hướng ra ngoài localhost"
    if tool in {"rm", "touch", "mkdir", "tee"}:
        flags = {"rm": r"[-fRrivd]+", "touch": r"[-achm]+", "mkdir": r"[-pv]+", "tee": r"[-ai]+"}[tool]
        paths = []
        options = True
        for arg in args:
            if options and arg == "--":
                options = False
            elif options and arg.startswith("-"):
                if not re.fullmatch(flags, arg):
                    return "danger", f"Tham số ghi/xóa file cần duyệt: {tool}"
            else:
                paths.append(arg)
        if paths and all(map(local, paths)):
            return "safe", "Ghi hoặc xóa file trong worktree/thư mục tạm"
        return "danger", "Ghi hoặc xóa file ngoài worktree/thư mục tạm"
    if tool in {"cp", "mv"}:
        paths = args[1:] if action == "--" else args
        if len(paths) == 2 and all(path and not path.startswith("-") for path in paths):
            source, target = paths
            destination = Path(cwd, target)
            if destination.is_dir():
                destination /= Path(source).name
            if local(str(destination)) and (tool == "cp" or local(source)):
                return "safe", "Sao chép hoặc di chuyển file trong worktree/thư mục tạm"
        return "danger", "Đường dẫn sao chép hoặc di chuyển cần duyệt"
    if tool in {"install", "rsync", "scp", "sftp", "dd", "truncate"} or (
        tool == "sed" and any(arg.startswith("-i") or arg.startswith("--in-place") for arg in args)
    ):
        return "danger", "Thao tác ghi file cần duyệt"
    if tool in {"python3", "node"}:
        if tool == "python3" and any(
            arg == "-m" and re.fullmatch(r"pip(?:\d.*)?", module) for arg, module in zip(args, args[1:])
        ):
            return "danger", "Thay đổi package"
        if action and not action.startswith("-"):
            if local(action) and Path(cwd, action).is_file():
                return "safe", "Chạy script trong worktree/thư mục tạm"
            return "danger", "Script ngoài worktree/thư mục tạm hoặc không xác định"
    if tool == "xcodebuild":
        if {"install", "installsrc", "-exportArchive", "-resolvePackageDependencies"}.intersection(args):
            return "danger", "Cài đặt, xuất bản hoặc tải package"
        output_options = {"-derivedDataPath", "-resultBundlePath", "-archivePath", "-exportPath",
                          "-clonedSourcePackagesDirPath", "-resultStreamPath"}
        for i, arg in enumerate(args):
            option, equal, value = arg.partition("=")
            if option in output_options or re.search(r"(?:DIR|ROOT|PATH)$", option) and not option.startswith("-") and equal:
                if not local(value if equal else args[i + 1] if i + 1 < len(args) else ""):
                    return "danger", "Build ghi ngoài worktree hoặc thư mục tạm"
        return "safe", "Chạy xcodebuild"
    if tool == "make" and args == ["test"]:
        return "safe", "Chạy test hoặc gate"
    if tool == "gate.sh" and Path(name).parent.name == "scripts" and local(name):
        return "safe", "Chạy test hoặc gate"
    if tool == "open" and action == "-R" and all(not arg.startswith("-") for arg in args[1:]):
        return "safe", "Hiện file trong Finder"
    if tool in {"Google Chrome", "chrome", "chromium", "chromium-browser"}:
        if any(re.match(r"--headless(?:=|$)", arg) for arg in args) and any(
            re.match(r"--screenshot(?:=|$)", arg) for arg in args
        ):
            for arg in args:
                option, _, value = arg.partition("=")
                if option in {"--screenshot", "--user-data-dir"} and not local(value or ("screenshot.png" if option == "--screenshot" else "")):
                    return "danger", "Chrome ghi ngoài worktree hoặc thư mục tạm"
            return "safe", "Chụp ảnh bằng Chrome headless"
    if tool == "rg" and any(arg.startswith(("--pre", "--hostname-bin")) for arg in args):
        return "danger", "Tham số rg có thể chạy lệnh khác"
    if tool in READ_COMMANDS:
        return "safe", "Lệnh đọc hoặc xem"
    return "unknown", "Chưa có luật cho lệnh"


def learned_prefixes():
    try:
        with open(ALLOW_FILE) as file:
            fcntl.flock(file, fcntl.LOCK_SH)
            return [tuple(shlex.split(line, comments=True)) for line in file]
    except FileNotFoundError:
        return []


def runs_other(words):
    """Arguments that run or delete something else: a learned rule for the outer command must not cover them."""
    return any(word in {"-exec", "-execdir", "-ok", "-okdir", "-delete"}
               or os.path.basename(word) in DANGER_COMMANDS | {"sh", "bash", "zsh", "fish", "env", "eval", "xargs",
                                                               "rm", "rmdir", "mv", "dd"}
               for word in words[1:])


def classify(command, cwd):
    cwd = Path(cwd).resolve()
    roots = {Path("/tmp").resolve()}
    if os.environ.get("TMPDIR"):
        roots.add(Path(os.environ["TMPDIR"]).resolve())
    worktree = next((p for p in (cwd, *cwd.parents) if (p / ".git").exists()), None)
    if worktree:
        roots.add(worktree)

    prefixes = [prefix for prefix in learned_prefixes() if 2 <= len(prefix) <= 3]
    tokens = list(shell_tokens(command))
    if any(kind == "other" for kind, _ in tokens):
        return "danger", "Cú pháp shell cần duyệt", ()
    tokens.append(("op", "\n"))
    words, unknown = [], []
    dynamic, redirect = False, None
    reason = "Lệnh thuộc luật an toàn"
    for kind, token in tokens:
        if redirect:
            if kind != "word" or ">" in redirect and not writable_path(token, cwd, roots):
                return "danger", "Đích chuyển hướng cần duyệt", ()
            redirect = None
        elif kind == "op" and ("<" in token or ">" in token):
            if not re.fullmatch(r"\d*>&\d+", token):
                redirect = token
        elif kind == "op":
            words = unwrap(words)
            if not words:
                dynamic = False
                continue
            level, reason = command_level(words, cwd, roots)
            if level == "danger":
                return level, reason, ()
            executable = Path(words[0])
            if level == "safe" and "/" in words[0] and not (
                executable.parent in {Path("/bin"), Path("/usr/bin"), Path("/usr/sbin"),
                                      Path("/opt/homebrew/bin"), Path("/usr/local/bin")}
                or (executable.parent.name == "scripts" and executable.name == "gate.sh"
                    and writable_path(words[0], cwd, roots))
                or executable == Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
            ):
                level = "unknown"
            if dynamic or words[0] in {"cd", "pushd", "popd", "alias", "export", "set", "unset"}:
                unknown.append(())
            elif level == "unknown" and (runs_other(words) or
                                         not any(tuple(words[:len(prefix)]) == prefix for prefix in prefixes)):
                # A learned prefix covers the command itself, never one it runs or deletes with (find -exec rm).
                unknown.append(tuple(words[:3]))
            words, dynamic = [], False
        else:
            words.append(token)
            dynamic |= kind == "dynamic"

    if unknown:
        prefix = next((words for words in unknown if len(words) >= 2 and
                       all("\n" not in word and "\r" not in word for word in words)), ())
        return "unknown", "Chưa có luật cho lệnh", prefix
    return "safe", reason, ()


def save_prefix(prefix):
    os.makedirs(os.path.dirname(os.path.abspath(ALLOW_FILE)), mode=0o700, exist_ok=True)
    line = shlex.join(prefix)
    with open(ALLOW_FILE, "a+") as file:
        fcntl.flock(file, fcntl.LOCK_EX)
        file.seek(0)
        content = file.read()
        if line not in content.splitlines():
            file.write(("\n" if content and not content.endswith("\n") else "") + line + "\n")
            file.flush()


def wait_for_approval(state, command, level, reason, prefix):
    if not state["dispatch"] or subprocess.run(
        ["pgrep", "-x", "MyNotch"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2
    ).returncode:
        return None
    wait = float(os.environ.get("MYNOTCH_APPROVAL_WAIT", "600"))
    if not math.isfinite(wait) or wait <= 0:
        return None

    folder = Path(FOLDER, "approvals")
    folder.mkdir(mode=0o700, exist_ok=True)
    request_id = uuid.uuid4().hex
    request = folder / f"{request_id}.json"
    decision = request.with_suffix(".decision")
    record = {key: state[key] for key in ("session", "dispatch", "agent", "account", "cwd")}
    record.update(id=request_id, command=command, level=level, reason=reason, at=time.time())
    write_json(request, record)
    deadline = time.monotonic() + wait
    try:
        while time.monotonic() < deadline:
            try:
                choice = decision.read_text().strip()
            except FileNotFoundError:
                time.sleep(max(0, min(0.5, deadline - time.monotonic())))
                continue
            if choice in {"allow", "deny"}:
                return choice
            if choice == "always" and level == "unknown":
                if prefix:
                    save_prefix(prefix)
                return "allow"
            return None
    finally:
        request.unlink(missing_ok=True)
        decision.unlink(missing_ok=True)


def write_json(path, data):
    # Write then rename so the folder watcher only sees complete JSON.
    temp = f"{path}.{os.getpid()}.tmp"
    try:
        with open(temp, "w") as file:
            json.dump(data, file, ensure_ascii=False)
        os.replace(temp, path)
    finally:
        Path(temp).unlink(missing_ok=True)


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


def profile_dir(agent):
    """The agent's config dir ("~/.codex-ngph"): which account it runs as, and the key of its quota in MyNotch."""
    folder = os.environ.get("CODEX_HOME") if agent == "codex" else os.environ.get("CLAUDE_CONFIG_DIR")
    folder = folder or os.path.expanduser("~/.codex" if agent == "codex" else "~/.claude")
    # abspath, not realpath: the AI tab keys quota by the folder as it appears in ~ ("~/.claude-hieu").
    return os.path.abspath(os.path.expanduser(folder))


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
                 dispatch=os.environ.get("AI_DISPATCH"), profile=profile_dir(agent), updated=time.time())
    command = None
    if event == "PermissionRequest" and payload.get("tool_name") == "Bash":
        args = payload.get("tool_input")
        if isinstance(args, dict) and isinstance(args.get("command"), str) and args["command"].strip():
            command = args["command"]
            if args.get("workdir"):
                state["cwd"] = os.path.join(state["cwd"], args["workdir"])

    try:
        if command:
            level, reason, prefix = classify(command, state["cwd"])
            if level == "safe":
                state.update(state="working", detail=tool_summary("Bash", args))
    finally:
        os.makedirs(FOLDER, exist_ok=True)
        write_json(path, state)

    if command:
        if level == "safe":
            choice, message = "allow", reason
        else:
            choice = wait_for_approval(state, command, level, reason, prefix)
            message = "Đã duyệt qua MyNotch" if choice == "allow" else "Đã từ chối qua MyNotch"
        if choice:
            print(json.dumps({"hookSpecificOutput": {
                "hookEventName": event, "decision": {"behavior": choice, "message": message},
            }}, ensure_ascii=False))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
