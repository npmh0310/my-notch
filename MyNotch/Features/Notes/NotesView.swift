import AppKit
import LocalAuthentication
import SwiftUI

/// "Ghi chú": a list of quick notes on the left, the note being typed on the right.
/// Edits save on their own after a short pause and when switching notes or closing the notch.
/// Private notes stay blurred until Touch ID, and lock again when the tab closes.
struct NotesView: View {
    let store: NotesStore
    /// Keeps the notch open while the Touch ID dialog is up.
    let holdOpen: (Bool) -> Void

    private enum Filter { case all, pinned, locked }

    @State private var picked: NotesStore.Note?
    @State private var text = ""
    /// What the file holds, so only real edits are written (and reorder the list).
    @State private var saved = ""
    @State private var message: String?
    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var unlocked = false
    @FocusState private var editorFocused: Bool

    private func isLocked(_ note: NotesStore.Note) -> Bool { store.isPrivate(note) && !unlocked }

    private var visible: [NotesStore.Note] {
        store.notes.filter { note in
            switch filter {
            case .all: break
            case .pinned: guard store.isPinned(note) else { return false }
            case .locked: guard store.isPrivate(note) else { return false }
            }
            // Locked notes never show up in a search: their text would give them away.
            return query.trimmingCharacters(in: .whitespaces).isEmpty
                || (!isLocked(note) && NotesStore.matches(note, query: query))
        }
    }

    var body: some View {
        NotchSplit {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(spacing: DS.Space.xs) {
                    searchField
                    IconButton(symbol: "square.and.pencil", help: "Ghi chú mới · ⌘N", tint: .primary) { create("") }
                        .keyboardShortcut("n", modifiers: .command)
                    IconButton(symbol: "doc.on.clipboard", help: "Dán clipboard thành ghi chú mới", tint: .primary) {
                        create(NSPasteboard.general.string(forType: .string) ?? "")
                    }
                }
                HStack(spacing: DS.Space.xs) {
                    FilterChip(symbol: "square.grid.2x2", title: "Tất cả", count: store.notes.count, isOn: filter == .all) { filter = .all }
                    FilterChip(symbol: "pin", title: "Ghim", count: store.pinned.count, isOn: filter == .pinned) { filter = .pinned }
                    FilterChip(symbol: unlocked ? "lock.open" : "lock", title: "Riêng tư", count: store.privateIDs.count,
                               isOn: filter == .locked) { filter = .locked }
                }
                if visible.isEmpty {
                    NotchEmptyRow(symbol: "note.text", text: store.notes.isEmpty ? "Chưa có ghi chú"
                                  : !query.isEmpty ? "Không có ghi chú nào khớp"
                                  : filter == .pinned ? "Chưa ghim ghi chú nào" : "Chưa có ghi chú riêng tư")
                }
                VStack(spacing: DS.Space.xxs) {
                    ForEach(visible) { note in
                        NoteRow(note: note, isSelected: note.id == picked?.id, isPinned: store.isPinned(note),
                                isPrivate: store.isPrivate(note), isLocked: isLocked(note),
                                onSelect: { pick(note) },
                                onPin: { store.togglePin(note) },
                                onPrivate: { togglePrivate(note) },
                                onDelete: { remove(note) })
                    }
                }
            }
        } detail: {
            if let picked, isLocked(picked) {
                lockedPanel
            } else if picked != nil {
                editor
            } else {
                NotchEmptyState(symbol: "note.text", text: "Ghi chú nhanh, lưu thành file .md trong Tài liệu › MyNotch Notes",
                                actionTitle: "Ghi chú mới") { create("") }
            }
        }
        .onAppear {
            store.reload()
            // An open note first; with only locked ones, the unlock panel.
            if picked == nil, let first = visible.first(where: { !isLocked($0) }) ?? visible.first { pick(first) }
        }
        .onDisappear {
            flush()
            unlocked = false
        }
        // Saves a moment after typing stops.
        .task(id: text) {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            write()
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Tìm ghi chú", text: $query).textFieldStyle(.plain)
        }
        .font(DS.Typography.body)
        .padding(.horizontal, DS.Space.s + 2)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.Palette.hover))
    }

    private var lockedPanel: some View {
        VStack(spacing: DS.Space.m) {
            Image(systemName: "lock").font(.system(size: DS.text(22), weight: .light)).foregroundStyle(.secondary)
            Text(store.privateIDs.count > 1 ? "\(store.privateIDs.count) ghi chú riêng tư đang khoá" : "Ghi chú riêng tư đang khoá")
                .font(DS.Typography.body).foregroundStyle(.secondary)
            Button { unlock() } label: {
                Label("Mở bằng vân tay", systemImage: "touchid")
                    .font(DS.Typography.bodyMedium)
                    .padding(.horizontal, DS.Space.m)
                    .frame(height: 30)
                    .background(Capsule().fill(DS.Palette.hover))
            }
            .buttonStyle(.plain)
            .clickableCursor()
            Text("Khoá lại khi đóng tai thỏ hoặc chuyển tab").font(DS.Typography.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            TextEditor(text: $text)
                .font(DS.Typography.body)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                .focused($editorFocused)
            let images = store.images(in: text)
            if !images.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: DS.Space.xs) {
                        ForEach(images, id: \.self) { url in
                            if let image = NSImage(contentsOf: url) {
                                Image(nsImage: image).resizable().scaledToFill()
                                    .frame(width: 64, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                                    .contentShape(Rectangle())
                                    .clickableCursor()
                                    .help(url.lastPathComponent)
                                    .onTapGesture { NSWorkspace.shared.open(url) }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            HStack(spacing: DS.Space.s) {
                Text(message ?? "Tự lưu · \(store.folder.lastPathComponent)/\(picked?.url.lastPathComponent ?? "")")
                    .font(DS.Typography.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: DS.Space.s)
                if unlocked, !store.privateIDs.isEmpty {
                    IconButton(symbol: "lock", help: "Khoá lại các ghi chú riêng tư") { unlocked = false }
                }
                IconButton(symbol: "photo.badge.plus", help: "Dán ảnh từ clipboard vào ghi chú (chụp bằng ⌃⇧⌘4)") { attachImage() }
                IconButton(symbol: "square.and.arrow.up", help: "Gửi sang app Notes (thư mục MyNotch), để xem trên iPhone · ⌘↩") {
                    write()
                    message = store.sendToAppleNotes(text) ?? "Đã gửi sang Notes"
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                IconButton(symbol: "doc.on.doc", help: "Chép cả ghi chú") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    message = "Đã chép"
                }
                IconButton(symbol: "folder", help: "Hiện file trong Finder") {
                    if let picked { NSWorkspace.shared.activateFileViewerSelecting([picked.url]) }
                }
                IconButton(symbol: "trash", help: "Xoá (chuyển vào Thùng rác)", tint: DS.Palette.danger) {
                    if let picked { remove(picked) }
                }
            }
        }
    }

    /// Saves the clipboard image and links it at the end of the note.
    private func attachImage() {
        guard let image = NSImage(pasteboard: .general) else {
            message = "Clipboard chưa có ảnh · Chụp bằng ⌃⇧⌘4 rồi bấm lại"
            return
        }
        do {
            let link = try store.attach(image)
            text += (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + link + "\n"
            write()
        } catch {
            message = "Không lưu được ảnh: \(error.localizedDescription)"
        }
    }

    /// Touch ID, or the Mac's password when there's no finger to read.
    private func unlock(then action: (() -> Void)? = nil) {
        Task {
            holdOpen(true)
            defer { holdOpen(false) }
            let context = LAContext()
            guard (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "mở ghi chú riêng tư")) == true
            else { return }
            unlocked = true
            action?()
        }
    }

    /// Making a note private is free; making it public again needs the finger first.
    private func togglePrivate(_ note: NotesStore.Note) {
        if isLocked(note) { unlock { store.togglePrivate(note) } } else { store.togglePrivate(note) }
    }

    /// Deletes it; if it was open, the next note opens.
    private func remove(_ note: NotesStore.Note) {
        guard !isLocked(note) else { return unlock { remove(note) } }
        store.delete(note)
        guard note.id == picked?.id else { return }
        picked = nil
        if let next = visible.first(where: { !isLocked($0) }) { load(next) } else { text = ""; saved = "" }
    }

    private func create(_ initial: String) {
        flush()
        do {
            let note = try store.create(initial)
            filter = .all
            load(note)
            editorFocused = true
        } catch {
            message = "Không tạo được ghi chú: \(error.localizedDescription)"
        }
    }

    private func pick(_ note: NotesStore.Note) {
        guard note.id != picked?.id else { return }
        flush()
        load(note)
    }

    private func load(_ note: NotesStore.Note) {
        picked = note
        text = store.text(of: note)
        saved = text
        message = nil
    }

    private func write() {
        guard let picked, text != saved else { return }
        do {
            try store.save(text, to: picked)
            saved = text
            message = nil
        } catch {
            message = "Chưa lưu được: \(error.localizedDescription)"
        }
    }

    /// Before leaving a note: save it, or drop it if it was left empty.
    private func flush() {
        guard let picked else { return }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            store.delete(picked)
            self.picked = nil
        } else {
            write()
        }
    }
}

/// "Tất cả 4", "Ghim 0", "Riêng tư 1": a capsule with its count.
private struct FilterChip: View {
    let symbol: String
    let title: String
    let count: Int
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: DS.text(10), weight: .semibold))
                Text(title).font(.system(size: DS.text(12), weight: isOn ? .semibold : .medium))
                Text("\(count)").font(.system(size: DS.text(11)).monospacedDigit()).foregroundStyle(.secondary)
            }
            .foregroundStyle(isOn ? Color.primary : Color.secondary)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(Color.primary.opacity(isOn ? 0.16 : 0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .clickableCursor()
    }
}

/// Title and age; on hover, pin / private / delete right in the row. A locked row is blurred.
private struct NoteRow: View {
    let note: NotesStore.Note
    let isSelected: Bool
    let isPinned: Bool
    let isPrivate: Bool
    let isLocked: Bool
    let onSelect: () -> Void
    let onPin: () -> Void
    let onPrivate: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: DS.Space.s) {
            if isPrivate {
                Image(systemName: isLocked ? "lock.fill" : "lock.open").font(.system(size: DS.text(10))).foregroundStyle(.secondary)
            }
            if isLocked {
                // The real title never reaches the screen.
                Text("Ghi chú riêng tư").font(DS.Typography.body).foregroundStyle(.tertiary).lineLimit(1)
            } else {
                Text(note.title).font(DS.Typography.body).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: DS.Space.xs)
            if isHovered {
                IconButton(symbol: isPinned ? "pin.slash" : "pin", help: isPinned ? "Bỏ ghim" : "Ghim lên đầu", action: onPin)
                IconButton(symbol: isPrivate ? "lock.open" : "lock", help: isPrivate ? "Bỏ riêng tư" : "Đặt riêng tư (khoá bằng vân tay)",
                           action: onPrivate)
                IconButton(symbol: "trash", help: "Xoá (chuyển vào Thùng rác)", tint: DS.Palette.danger, action: onDelete)
            } else {
                if isPinned { Image(systemName: "pin.fill").font(.system(size: DS.text(9))).foregroundStyle(.secondary) }
                Text(RelativeTime.ago(note.modified)).font(DS.Typography.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, DS.Space.s)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(isSelected ? DS.Palette.selected : isHovered ? DS.Palette.hover : .clear))
        .contentShape(Rectangle())
        .clickableCursor()
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button(isPinned ? "Bỏ ghim" : "Ghim lên đầu", action: onPin)
            Button(isPrivate ? "Bỏ riêng tư" : "Đặt riêng tư", action: onPrivate)
            Divider()
            Button("Xoá", role: .destructive, action: onDelete)
        }
    }
}
