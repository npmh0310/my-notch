#!/usr/bin/env bash
# Quality gate dùng chung cho agent và người: scripts/gate.sh [all|app|hook]. Chỉ kiểm tra, không sửa file (chỉ ghi một dòng kết quả vào .git/ai/gate.log).
set -uo pipefail
cd "$(dirname "$0")/.."
failed=()
step() { local name=$1; shift; echo "▸ $name"; "$@" || failed+=("$name"); }
# Ghi kết quả (ngoài cây làm việc, trong .git/ai/gate.log) để MyNotch hiện "Gate gần nhất".
record() { local d; d=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/ai || return 0
  mkdir -p "$d" 2>/dev/null && printf '%s %s %s %s\n' "$(date +%s)" "${1:-all}" "$2" "$(basename "$PWD")" >>"$d/gate.log" 2>/dev/null || true; }

app() { step "make test" make test; }
hook() { step "agent hook test" bash scripts/test-agent-hook.sh; }

case "${1:-all}" in
  app) app ;;
  hook) hook ;;
  all) hook; app ;;
  *) echo "usage: scripts/gate.sh [all|app|hook]" >&2; exit 2 ;;
esac

if ((${#failed[@]})); then record "${1:-all}" FAIL; echo "GATE FAIL: ${failed[*]}"; exit 1; fi
record "${1:-all}" PASS
echo "GATE PASS"
