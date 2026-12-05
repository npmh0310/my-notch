# MyNotch — agent guide

App macOS (SwiftUI, Swift 6) biến tai thỏ MacBook thành trung tâm tiện ích. Project sinh bằng XcodeGen (`project.yml`), không sửa tay `MyNotch.xcodeproj`.

- `MyNotch/App`: notch, layout, root view · `MyNotch/Core`: tiện ích chung · `MyNotch/DesignSystem`: `DS.*` (màu, chữ, khoảng cách) — dùng lại, không hard-code.
- `MyNotch/Features/<Tên>/{Services,Views}`: mỗi tab một feature · `MyNotchTests`: Swift Testing + snapshot layout.
- `scripts/agent-hook.py`: hook Claude/Codex ghi trạng thái agent cho tab Agents (test: `scripts/test-agent-hook.sh`).

## Cách làm việc
- Thay đổi nhỏ nhất giải quyết trọn yêu cầu; dùng lại thứ có sẵn trước khi viết mới.
- Worker do ai-worker giao việc (tmux): task spec là plan đã duyệt; bị chặn thì ghi blocker vào `$AI_RESULT` rồi dừng. Không commit.

## Quality gate
`scripts/gate.sh [all|app|hook]`: chỉ đọc, không sửa file. Báo xong chỉ khi gate của phần đã sửa pass.

## Cấm
- `make install` / `make uninstall` (đụng app đang chạy ở ~/Applications) và `make hooks` (sửa cấu hình agent của máy).
- Sửa `~/.claude`, `~/.codex`, `~/Library/Application Support/MyNotch` khi test: hook test dùng `MYNOTCH_AGENTS_DIR` tạm.

## File chỉ sửa tuần tự
Hai agent không được sửa song song; task đụng các file này chạy một mình:
- `project.yml`
