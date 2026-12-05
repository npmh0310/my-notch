# MyNotch

Biến tai thỏ MacBook thành nơi gom những thứ mình hay dùng. Rê chuột lên tai thỏ để mở, bấm vào bên trong để giữ mở (bấm ra ngoài, Esc hoặc ⌘W để đóng).

| Tab | Từ đâu | Làm gì |
|---|---|---|
| **Nhạc & việc** | mới | Spotify hoặc YouTube (Chrome, Brave) đang phát + danh sách việc cần làm (↩ thêm, bấm vòng tròn để xong). |
| **Lịch** | mới | Dương lịch + âm lịch Việt Nam; chọn ngày, nhập nội dung và giờ để thêm nhắc việc, đánh dấu xong hoặc xoá. ⌃⌥L mở nhanh; thông báo do macOS lên lịch. |
| **Vẽ** | `../screen-shot` (ScreenMark) | Chụp ⌘⇧4 hoặc copy ảnh → ảnh hiện dưới tai thỏ, bấm để vẽ. Công cụ ⌥1–⌥6. |
| **Kệ file** | ý tưởng RinNotch | Kéo file lên tai thỏ để giữ tạm, kéo ra dùng. Chuột phải: đổi tên, đổi JPG/PNG/HEIC, nén, thu nhỏ, xoá nền, ZIP. ⌘ + bấm chọn nhiều: chép, gộp PDF. Công tắc **Tải về** xem ~/Downloads. File tải xong (Safari/Chrome/AirDrop) tự lên kệ, % tải hiện ở tai thỏ. |
| **Clipboard** | ý tưởng RinNotch | Lịch sử copy dạng thẻ, ghim, tìm không dấu, `@link @code @image @color @<app>`. Công cụ dev: JWT, JSON, epoch, Base64, URL. **Copy liên tục**: ⌃ hai lần, copy nhiều thứ, ⌘V (hoặc ↩ trong tab Clipboard) dán tất cả một lần. |
| **Ghi chú** | mới | Ghi chú nhanh thành file .md trong Tài liệu › MyNotch Notes; tìm, ghim, **riêng tư** (mở bằng vân tay); ⌘↩ gửi sang app Notes. |
| **Ports / AI / Tools / Projects** | `../devdock` | Dev server, quota AI, claude-mem và bot; Tools thêm **Hẹn giờ** (bấm giờ, đếm ngược, Pomodoro), **Giữ máy thức**, **Lấy mã màu**, **Khoá bàn phím**. Projects mở Claude Code theo tài khoản. |

**Agents** (tab cuối, ⌘0): agent Claude Code / Codex gom theo dự án: đang chạy, chờ duyệt hay xong, ở worktree nào, kể cả agent trong Orca, mà không cần mở Orca. Có agent chờ duyệt thì cánh trái tai thỏ hiện chấm cam. Chạy `make hooks` một lần rồi mở lại agent. Gỡ: `scripts/install-agent-hooks.py --remove`.

Tai thỏ đóng: cánh phải hiện vòng quota AI, cánh trái hiện ảnh bìa khi đang phát nhạc hoặc đếm ngược khi sắp họp (≤ 15 phút). Màn hình không có tai thỏ thì hiện dạng viên thuốc giữa thanh menu.

Phím tắt: ⌃⌥N mở/đóng, ⌃⌥D mở Ports, ⌃⌥P mở Projects, ⌃⌥L mở Lịch (đổi trong ⚙︎ → Cài đặt). Khi đang mở: ⌘1–⌘9, ⌘0 (hoặc ⌃1–⌃0) nhảy tới tab, ⌃Tab / ⌃⇧Tab tab kế / trước.

## Build

Cần Xcode 26, macOS 15+, XcodeGen (`brew install xcodegen`).

```sh
make run       # Debug
make test
make install   # Release → ~/Applications, tự mở cùng máy
```

Debug: `open build/Build/Products/Debug/MyNotch.app --args --open media|draw|dev` mở sẵn một tab để chụp màn hình.

Quyền macOS hỏi khi cần: Lịch (cuộc họp), Automation → Spotify (nhạc), Thông báo (quota AI), Desktop / Downloads (ảnh chụp, tải về), Trợ năng (Copy liên tục).
