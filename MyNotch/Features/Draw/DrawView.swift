import AppKit
import SwiftUI

/// ScreenMark's editor (EditorView), hosted in the notch.
struct DrawView: View {
    @ObservedObject var editor: Editor
    let actions: DrawController

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if editor.tool == .text {
                // Its own row: beside the toolbar there's no room left to type in.
                TextField("Chữ cần thêm, rồi bấm lên ảnh để đặt…", text: $editor.text)
                    .textFieldStyle(.plain)
                    .font(.system(size: DS.text(13)))
                    .padding(.horizontal, DS.Space.m)
                    .frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .padding([.horizontal, .bottom], DS.Space.s)
                    .accessibilityLabel("Nội dung chữ cần thêm vào ảnh")
            }
            Divider()
            ZStack {
                Canvas(editor: editor)
                if editor.image == nil { emptyState }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text(editor.status).lineLimit(1)
                Spacer(minLength: 12)
                if editor.image != nil {
                    Text("\(Int(editor.zoom * 100))%")
                        .monospacedDigit().help("Độ phóng so với vừa khung · Cuộn hoặc chụm hai ngón để zoom")
                    Button("Vừa khung") { editor.resetZoom() }
                        .buttonStyle(.borderless).help("Vừa khung · ⌘0")
                    Text("\(Int(editor.pixelSize.width)) × \(Int(editor.pixelSize.height)) px")
                    Text(editor.isDirty ? "Chưa lưu" : "\(editor.marks.count) đánh dấu")
                        .foregroundStyle(editor.isDirty ? Color.primary : Color.secondary)
                }
            }
            .font(.system(size: DS.text(11))).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NotchLayout.Ink.surface)
        .clipShape(RoundedRectangle(cornerRadius: NotchLayout.cardRadius, style: .continuous))
    }

    /// One row of small groups: file · tools · colour · size · (text) · new screenshot · history.
    private var toolbar: some View {
        HStack(spacing: DS.Space.s) {
            group {
                actionButton("Mở ảnh · ⌘O", symbol: "folder") { actions.openImage() }
                actionButton("Dán ảnh · ⌘V", symbol: "clipboard") { actions.pasteImage() }
            }
            group {
                ForEach(Array(Tool.allCases.enumerated()), id: \.element) { index, tool in
                    toolButton(tool, shortcut: index + 1)
                }
            }
            group {
                ForEach(Array(Self.colors.enumerated()), id: \.offset) { _, color in
                    swatch(color)
                }
            }
            group {
                ForEach(editor.tool == .text ? Self.fontSizes : Self.widths, id: \.self) { size in
                    sizeButton(size)
                }
            }
            Spacer(minLength: 0)
            if actions.pendingImage != nil {
                actionButton("Mở ảnh vừa chụp hoặc vừa copy", symbol: "photo.badge.plus") { openPending() }
                    .foregroundStyle(Color.accentColor)
            }
            group {
                actionButton("Hoàn tác · ⌘Z", symbol: "arrow.uturn.backward") { editor.undo() }
                    .disabled(!editor.canUndo)
                actionButton("Làm lại · ⌘Y / ⌘⇧Z", symbol: "arrow.uturn.forward") { editor.redo() }
                    .disabled(!editor.canRedo)
                DrawActions(editor: editor, actions: actions)
            }
        }
        .font(.system(size: DS.text(13)))
        .padding(.horizontal, DS.Space.s)
        .frame(height: 46)
        .help("Ảnh tự xóa sau 3 phút ẩn tai thỏ")
    }

    // Presets instead of the system colour well and slider: annotations use a few clear colours and sizes.
    private static let colors: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .white]
    private static let widths: [CGFloat] = [2, 5, 10]
    private static let fontSizes: [CGFloat] = [20, 28, 44]

    /// Buttons sharing one soft background.
    private func group(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 0) { content() }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func toolButton(_ tool: Tool, shortcut: Int) -> some View {
        let isSelected = editor.tool == tool
        return Button {
            editor.pending = nil
            editor.tool = tool
        } label: {
            Image(systemName: tool.symbol)
                .font(.system(size: DS.text(13), weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.14) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .help("\(tool.title) · ⌥\(shortcut)")
        .accessibilityLabel(tool.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func swatch(_ color: NSColor) -> some View {
        let isSelected = editor.color.isEqual(color)
        return Button { editor.color = color } label: {
            Circle()
                .fill(Color(nsColor: color))
                .frame(width: 14, height: 14)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                .padding(3)
                .overlay(Circle().strokeBorder(isSelected ? Color.primary.opacity(0.85) : .clear, lineWidth: 1.5))
                .frame(width: 22, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .help("Màu nét vẽ")
        .accessibilityLabel("Màu")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// A dot as big as the stroke it picks (or the text size, scaled down).
    private func sizeButton(_ size: CGFloat) -> some View {
        let isText = editor.tool == .text
        let isSelected = isText ? editor.fontSize == size : editor.lineWidth == size
        let dot = isText ? size / 4 : min(size + 2, 12)
        return Button {
            if isText { editor.fontSize = size } else { editor.lineWidth = size }
        } label: {
            Circle()
                .fill(isSelected ? Color.primary : Color.secondary)
                .frame(width: dot, height: dot)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.14) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .help(isText ? "Cỡ chữ \(Int(size)) px" : "Nét \(Int(size)) px")
        .accessibilityLabel(isText ? "Cỡ chữ \(Int(size))" : "Độ dày \(Int(size))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func actionButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: DS.text(13))).foregroundStyle(.secondary)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).clickableCursor().help(title).accessibilityLabel(title)
    }

    /// Opening a screenshot from the notch never asks to save, like ScreenMark's preview.
    private func openPending() { actions.openPending() }

    private var emptyState: some View {
        NotchEmptyState(symbol: "photo",
                        text: "Chụp vùng ⌃⇧⌘4 rồi bấm ảnh hiện dưới tai thỏ, hoặc dán ảnh bằng ⌘V.",
                        actionTitle: actions.pendingImage != nil ? "Mở ảnh vừa chụp" : "Dán ảnh") {
            if actions.pendingImage != nil { openPending() } else { actions.pasteImage() }
        }
        .frame(width: 320)
    }
}

/// Copy, Save and more: shown in the notch band, right of the camera.
struct DrawActions: View {
    @ObservedObject var editor: Editor
    let actions: DrawController

    var body: some View {
        IconButton(symbol: "doc.on.doc", help: "Copy ảnh · ⌘C / ⌘⇧C", tint: .primary) { actions.copyImage() }
            .frame(width: 28, height: 28)
            .disabled(editor.image == nil)
        IconButton(symbol: "square.and.arrow.down", help: "Lưu PNG · ⌘S", tint: .primary) { actions.saveImage() }
            .frame(width: 28, height: 28)
            .disabled(editor.image == nil)
        IconMenu(symbol: "ellipsis", help: "Phím tắt và tùy chọn") {
            Button { actions.clearImage() } label: { Label("Xóa ảnh khỏi ứng dụng", systemImage: "trash") }
                .disabled(editor.image == nil)
            Divider()
            Button("Phím tắt…") { actions.showShortcuts() }
        }
    }
}
