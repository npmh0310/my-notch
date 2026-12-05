import AppKit
import SwiftUI

/// Clipboard history, Raycast-style: ↑ ↓ to pick, ↩ pastes into the app you were in, click the
/// search field to filter. While Copy liên tục runs, its copies are marked and ↩ pastes them all.
struct ClipboardView: View {
    let store: ClipboardStore
    let pasteStack: PasteStack
    /// Bumped by ⌘⇧V: back to the newest copy.
    var openRequest = 0
    /// Pastes these, in this order, into the app you were in.
    let onPaste: ([ClipboardStore.Clip]) -> Void

    @State private var query = ""
    @State private var selection = 0
    /// ⌘-clicked clips, in the order they were picked; pasted together in that order.
    @State private var chosen: [UUID] = []
    @FocusState private var searchFocused: Bool
    /// The list takes ↑ ↓ ↩ without a focused search field, so typing elsewhere never lands in it.
    @FocusState private var listFocused: Bool

    private var visible: [ClipboardStore.Clip] {
        let all = store.pins + store.history.filter { !store.isPinned($0) }
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return all }
        return all.filter { ClipboardStore.matches(($0.text, $0.kind, $0.appName), query: query) }
    }

    private var picked: ClipboardStore.Clip? { picked(in: visible) }

    private func picked(in list: [ClipboardStore.Clip]) -> ClipboardStore.Clip? {
        list.indices.contains(selection) ? list[selection] : list.first
    }

    var body: some View {
        // Arrow keys keep the picked row on screen.
        ScrollViewReader { proxy in
        NotchSplit {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(spacing: DS.Space.s) {
                    searchField
                    IconButton(symbol: "trash", help: "Xoá lịch sử clipboard (giữ mục đã ghim)", tint: DS.Palette.danger) {
                        store.clearHistory()
                    }
                    .disabled(store.history.isEmpty)
                }
                stackBar
                rows
            }
        } detail: {
            if chosenClips.count > 1 {
                ChosenDetail(clips: chosenClips, onPaste: pasteSelection) { chosen = [] }
            } else if let picked {
                ClipDetail(clip: picked, store: store, onPaste: pasteSelection)
            } else {
                NotchEmptyState(symbol: "doc.on.clipboard",
                                text: query.isEmpty ? "Copy gì đó là hiện ở đây. ⌘⇧V mở nhanh từ bất kỳ app nào."
                                                    : "Không có mục nào khớp")
            }
        }
        // The list (not the search field) gets the keyboard once the notch window is key;
        // set any earlier and macOS drops it.
        .task(id: openRequest) {
            selection = 0
            try? await Task.sleep(for: .milliseconds(80))
            if !searchFocused { listFocused = true }
        }
        .onChange(of: query) { selection = 0 }
        .onChange(of: picked?.id) {
            // Animated scrolling falls behind when arrow keys repeat quickly.
            if let id = picked?.id { proxy.scrollTo(id, anchor: .center) }
        }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Tìm trong clipboard", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit { pasteSelection() }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
        }
        .font(DS.Typography.body)
        .padding(.horizontal, DS.Space.s + 2)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.Palette.hover))
    }

    private func move(_ step: Int) -> KeyPress.Result {
        selection = min(max(selection + step, 0), max(visible.count - 1, 0))
        return .handled
    }

    /// Copy liên tục: the switch, and how many copies wait for the one paste.
    private var stackBar: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "square.stack.3d.up").foregroundStyle(pasteStack.isOn ? DS.Palette.warning : .secondary)
            Text(pasteStack.isOn ? "Copy liên tục · \(pasteStack.clips.count) mục, ↩ dán tất cả" : "Copy liên tục")
                .font(DS.Typography.body)
            Spacer(minLength: DS.Space.xs)
            Toggle("", isOn: Binding(get: { pasteStack.isOn }, set: { _ in pasteStack.toggle() }))
                .labelsHidden().toggleStyle(NotchSwitch())
        }
        .padding(.horizontal, DS.Space.s)
        .frame(height: 36)
        .help("⌃ hai lần để bật / tắt: copy nhiều thứ, rồi ⌘V hoặc ↩ dán tất cả một lần")
    }

    private var rows: some View {
        // Filtered once per redraw, not once per row.
        let list = visible
        let pickedID = picked(in: list)?.id
        return VStack(alignment: .leading, spacing: DS.Space.xxs) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, clip in
                ClipRow(clip: clip, isSelected: chosen.isEmpty ? clip.id == pickedID : chosen.contains(clip.id),
                        isPinned: store.isPinned(clip), mark: pasteStack.mark(for: clip.id),
                        order: chosen.count > 1 ? chosen.firstIndex(of: clip.id).map { $0 + 1 } : nil) {
                    selection = index
                    chosen = []
                    searchFocused = false
                    listFocused = true
                } onToggle: {
                    toggle(clip, at: index)
                } onPaste: {
                    onPaste([clip])
                }
                .id(clip.id)
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($listFocused)
        .onKeyPress(.downArrow) { move(1) }
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.return) {
            guard picked != nil else { return .ignored }
            pasteSelection()
            return .handled
        }
    }

    private var chosenClips: [ClipboardStore.Clip] {
        let all = store.pins + store.history
        return chosen.compactMap { id in all.first { $0.id == id } }
    }

    /// ⌘-click adds or removes a clip, remembering the order they were picked in.
    private func toggle(_ clip: ClipboardStore.Clip, at index: Int) {
        selection = index
        searchFocused = false
        listFocused = true
        // The row already highlighted counts as the first pick.
        if chosen.isEmpty, let picked, picked.id != clip.id { chosen = [picked.id] }
        if let i = chosen.firstIndex(of: clip.id) { chosen.remove(at: i) } else { chosen.append(clip.id) }
    }

    private func pasteSelection() {
        if pasteStack.isOn, !pasteStack.clips.isEmpty {
            onPaste(pasteStack.clips)
            pasteStack.didPaste()
            return
        }
        let clips = chosenClips
        if clips.count > 1 { onPaste(clips) } else if let picked { onPaste([picked]) }
        chosen = []
    }
}

/// One line: an icon (thumbnail, swatch) and the text, like Raycast's list.
private struct ClipRow: View {
    let clip: ClipboardStore.Clip
    let isSelected: Bool
    let isPinned: Bool
    /// Copy liên tục: "#2", its place in the batch.
    let mark: String?
    /// Its place among several ⌘-clicked clips.
    let order: Int?
    let onSelect: () -> Void
    /// ⌘-click.
    let onToggle: () -> Void
    let onPaste: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: DS.Space.s) {
            ClipIcon(clip: clip)
            Text(clip.image != nil ? ClipDetail.imageTitle(clip) : clip.preview)
                .font(DS.Typography.body).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: DS.Space.xs)
            if let order {
                Text("\(order)")
                    .font(.system(size: DS.text(11), weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Color.accentColor))
            } else if let mark {
                Text(mark)
                    .font(.system(size: DS.text(12), weight: .semibold).monospacedDigit())
                    .foregroundStyle(DS.Palette.warning)
            } else if isPinned {
                Image(systemName: "pin.fill").font(.system(size: DS.text(9))).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, DS.Space.s)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(background))
        .overlay {
            if mark != nil {
                RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DS.Palette.warning.opacity(0.45), lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .clickableCursor()
        .onHover { isHovered = $0 }
        // One tap gesture: a separate double-tap one holds every single click back for the double-click interval.
        .onTapGesture { NSApp.currentEvent?.clickCount == 2 ? onPaste() : onSelect() }
        // Recognised only with ⌘ held, ahead of the plain tap.
        .highPriorityGesture(TapGesture().modifiers(.command).onEnded(onToggle))
        .help("Bấm để xem · ⌘ + bấm để chọn nhiều · bấm đúp để dán")
    }
}

extension ClipRow {
    private var background: Color {
        if isSelected { return DS.Palette.selected }
        if mark != nil { return DS.Palette.warning.opacity(0.12) }
        return isHovered ? DS.Palette.hover : .clear
    }
}

/// Several ⌘-clicked clips: what will be pasted, in order.
private struct ChosenDetail: View {
    let clips: [ClipboardStore.Clip]
    let onPaste: () -> Void
    let clear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("Đã chọn \(clips.count) mục").font(DS.Typography.title)
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    ForEach(Array(clips.enumerated()), id: \.element.id) { index, clip in
                        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                            Text("\(index + 1).").font(DS.Typography.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text(clip.image != nil ? ClipDetail.imageTitle(clip) : clip.preview)
                                .font(DS.Typography.body).lineLimit(2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            HStack {
                Button("↩ Dán tất cả theo thứ tự chọn", action: onPaste)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.plain).clickableCursor()
                    .font(DS.Typography.caption).foregroundStyle(.secondary)
                    .help("⌘ + bấm để thêm / bỏ")
                Spacer()
                Button("Bỏ chọn", action: clear).buttonStyle(.plain).font(DS.Typography.caption).clickableCursor()
            }
        }
    }
}

/// A thumbnail for images, a swatch for colours, else a document symbol.
private struct ClipIcon: View {
    let clip: ClipboardStore.Clip

    var body: some View {
        Group {
            if let image = clip.image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else if let text = clip.text, let color = ClipText.color(text) {
                Color(nsColor: color)
            } else {
                Image(systemName: clip.kind == .link ? "link" : "doc.text").font(.system(size: DS.text(11))).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DS.Palette.hover)
            }
        }
        .frame(width: 22, height: 22)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// The clip as it is, a few facts, and the window's default paste action.
private struct ClipDetail: View {
    let clip: ClipboardStore.Clip
    let store: ClipboardStore
    let onPaste: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            ScrollView {
                content.frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.never)
            .defaultScrollAnchor(.top)
            VStack(alignment: .leading, spacing: 0) {
                InfoRow(label: "Nguồn", value: clip.appName ?? "–", copyable: false)
                InfoRow(label: "Loại", value: clip.image != nil ? Self.imageTitle(clip) : clip.kind.title, copyable: false)
                if clip.date != .distantPast {
                    InfoRow(label: "Lúc", value: RelativeTime.ago(clip.date), copyable: false)
                }
            }
            HStack(spacing: DS.Space.xs) {
                Button("↩ Dán", action: onPaste)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.plain).clickableCursor()
                Text("· ↑ ↓ Chọn")
                Spacer()
                IconButton(symbol: "doc.on.doc", help: "Chỉ chép, không dán", tint: .primary) { store.copy(clip) }
                if clip.text != nil {
                    IconButton(symbol: store.isPinned(clip) ? "pin.slash" : "pin",
                               help: store.isPinned(clip) ? "Bỏ ghim" : "Ghim (còn sau khi tắt app)", tint: .primary) { store.togglePin(clip) }
                }
                IconButton(symbol: "trash", help: "Xoá mục này", tint: DS.Palette.danger) { store.delete(clip) }
            }
            .font(DS.Typography.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var content: some View {
        if let image = clip.image {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else if let text = clip.text {
            if clip.kind == .color, let color = ClipText.color(text) {
                HStack(spacing: DS.Space.m) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: color)).frame(width: 48, height: 48)
                    Text(text).font(DS.Typography.body).textSelection(.enabled)
                }
            } else {
                // Laying out a whole log or file on every ↑ ↓ stalls the list; paste still sends all of it.
                Text(text.count > 5000 ? text.prefix(5000) + "…" : text).font(DS.Typography.body).textSelection(.enabled)
            }
        }
    }

    /// "Ảnh 1582 × 954".
    static func imageTitle(_ clip: ClipboardStore.Clip) -> String {
        guard let size = clip.pixelSize else { return "Ảnh" }
        return "Ảnh \(Int(size.width)) × \(Int(size.height))"
    }
}
