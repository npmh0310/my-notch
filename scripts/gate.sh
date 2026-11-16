#!/usr/bin/env bash
# Quality gate dùng chung cho agent và người: scripts/gate.sh [all|app|hook]. Chỉ kiểm tra, không sửa file.
set -uo pipefail
cd "$(dirname "$0")/.."
failed=()
step() { local name=$1; shift; echo "▸ $name"; "$@" || failed+=("$name"); }

app() { step "make test" make test; }
hook() { step "agent hook test" bash scripts/test-agent-hook.sh; }

case "${1:-all}" in
  app) app ;;
  hook) hook ;;
  all) hook; app ;;
  *) echo "usage: scripts/gate.sh [all|app|hook]" >&2; exit 2 ;;
esac

if ((${#failed[@]})); then echo "GATE FAIL: ${failed[*]}"; exit 1; fi
echo "GATE PASS"
