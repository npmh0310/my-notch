import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// "Kệ file": drop files here (or on the closed notch), drag them out to any app.
/// Downloads in progress sit on top.
struct ShelfView: View {
    let store: ShelfStore
    let downloads: DownloadsWatcher

    private enum Source { case shelf, downloads }

    @State private var source: Source = .shelf
    @State private var filter: ShelfStore.Kind = .all
    @State private var isTargeted = false
    @State private var error: String?
    /// ~/Downloads, read when shown and when a download finishes.
    @State private var downloaded: [ShelfStore.Item] = []
    /// ⌘-clicked files, in the order picked (PDFs are merged in this order).
    @State private var selected: [String] = []
    /// Bumped after a rename, to read Downloads again.
    @State private var changes = 0

    private var selectedItems: [ShelfStore.Item] {
        selected.compactMap { id in shown.first { $0.id == id } }
    }

    private var shown: [ShelfStore.Item] {
        let items = source == .shelf ? store.items : downloaded
        return filter == .all ? items : items.filter { $0.kind == filter }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: DS.Space.s) {
                segmented([(Source.shelf, "Kệ"), (Source.downloads, "Tải về")], selection: $source)
                filters
                Spacer(minLength: DS.Space.s)
                if source == .shelf, !store.items.isEmpty {
                    Button("Dọn kệ") { store.clear() }
                        .buttonStyle(.plain).clickableCursor().font(DS.Typography.caption).foregroundStyle(.secondary)
                        .help("Bỏ hết khỏi kệ; file vẫn ở chỗ cũ")
                }
            }
            if !selected.isEmpty { selectionBar }
            if !downloads.active.isEmpty { downloadRows }
            if let error {
                Text(error).font(DS.Typography.caption).foregroundStyle(DS.Palette.warning)
            }
            if shown.isEmpty {
                NotchEmptyState(symbol: source == .shelf ? "tray.and.arrow.down" : "arrow.down.circle",
                                text: source == .downloads ? (downloaded.isEmpty ? "Thư mục Tải về đang trống" : "Không có file loại này")
                                    : store.items.isEmpty ? "Kéo file thả vào đây hoặc lên tai thỏ để giữ tạm. Kéo ra là dùng được ngay."
                                    : "Không có file loại này")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: DS.Space.s)], spacing: DS.Space.s) {
                        ForEach(shown) { item in
                            ShelfCard(item: item, store: store, isOnShelf: source == .shelf,
                                      isSelected: selected.contains(item.id),
                                      onToggle: { toggle(item) },
                                      onChange: { changes += 1; selected = [] }) { error = $0 }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .notchCard()
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: NotchLayout.cardRadius, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            Self.loadURLs(providers) { store.add($0) }
            return true
        }
        .onAppear { store.prune() }
        .onChange(of: source) { selected = [] }
        .onChange(of: filter) { selected = [] }
        .task(id: TaskKey(source: source, finished: downloads.active.count, changes: changes)) {
            guard source == .downloads else { return }
            downloaded = await Task.detached { ShelfStore.recentDownloads() }.value
        }
    }

    /// Re-read Downloads when switching to it, and whenever a download ends.
    private struct TaskKey: Hashable {
        let source: Source
        let finished: Int
        let changes: Int
    }

    private func toggle(_ item: ShelfStore.Item) {
        if let i = selected.firstIndex(of: item.id) { selected.remove(at: i) } else { selected.append(item.id) }
    }

    /// What to do with several files at once.
    private var selectionBar: some View {
        let items = selectedItems
        return HStack(spacing: DS.Space.s) {
            Text("Đã chọn \(items.count)").font(DS.Typography.bodyMedium)
            Spacer(minLength: DS.Space.s)
            barButton("Chép", symbol: "doc.on.doc", help: "Chép các file: dán vào Finder, Slack, Mail…") {
                ShelfStore.copyFiles(items.map(\.url))
                error = nil
            }
            if items.count > 1, items.allSatisfy({ $0.kind == .pdf }) {
                barButton("Gộp PDF", symbol: "doc.on.doc.fill", help: "Gộp theo thứ tự đã chọn") {
                    do { try store.merge(items); selected = []; error = nil } catch { self.error = error.localizedDescription }
                }
            }
            if source == .shelf {
                barButton("Bỏ khỏi kệ", symbol: "xmark", help: "File vẫn ở chỗ cũ") {
                    items.forEach(store.remove)
                    selected = []
                }
            }
            barButton("Bỏ chọn", symbol: nil, help: "") { selected = [] }
        }
        .padding(.horizontal, DS.Space.s)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.12)))
    }

    private func barButton(_ title: String, symbol: String?, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
            }
            .font(DS.Typography.caption.weight(.medium))
            .padding(.horizontal, DS.Space.s)
            .frame(height: 24)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .help(help)
    }

    private var filters: some View {
        segmented(ShelfStore.Kind.allCases.filter { $0 != .other }.map { ($0, $0.title) }, selection: $filter)
    }

    /// Small soft track of text buttons, the picked one lit.
    private func segmented<Value: Hashable>(_ options: [(Value, String)], selection: Binding<Value>) -> some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                Button { selection.wrappedValue = value } label: {
                    Text(title)
                        .font(.system(size: DS.text(12), weight: selection.wrappedValue == value ? .semibold : .regular))
                        .foregroundStyle(selection.wrappedValue == value ? Color.primary : Color.secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(selection.wrappedValue == value ? Color.primary.opacity(0.14) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .clickableCursor()
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private var downloadRows: some View {
        VStack(spacing: DS.Space.xs) {
            ForEach(downloads.active) { download in
                HStack(spacing: DS.Space.s) {
                    Image(systemName: "arrow.down.circle").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(download.name).font(DS.Typography.bodyMedium).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: DS.Space.s)
                            Text([download.speed.map(DownloadsWatcher.speedText), "\(Int(download.fraction * 100))%"]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: DS.text(11)).monospacedDigit()).foregroundStyle(.secondary)
                        }
                        UsageBar(value: download.fraction, tint: .accentColor, height: 4)
                    }
                }
                .padding(DS.Space.s)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.Palette.hover))
            }
        }
    }

    /// File URLs out of drop providers, delivered on the main actor.
    static func loadURLs(_ providers: [NSItemProvider], then add: @escaping @MainActor ([URL]) -> Void) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { add([url]) } }
            }
        }
    }
}

/// A thumbnail and the name; drag it out to use the file, right-click for actions.
private struct ShelfCard: View {
    let item: ShelfStore.Item
    let store: ShelfStore
    /// False for files listed from Downloads: they can be added to the shelf, not removed from it.
    let isOnShelf: Bool
    let isSelected: Bool
    /// ⌘-click.
    let onToggle: () -> Void
    /// The file was renamed.
    let onChange: () -> Void
    let report: (String?) -> Void

    @State private var thumbnail: NSImage?
    @State private var isHovered = false
    @State private var newName: String?
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: DS.Space.xs) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable().aspectRatio(contentMode: .fit)
                }
            }
            .frame(height: 64)
            if newName != nil {
                TextField("Tên file", text: Binding(get: { newName ?? "" }, set: { newName = $0 }))
                    .textFieldStyle(.plain)
                    .font(.system(size: DS.text(11)))
                    .multilineTextAlignment(.center)
                    .focused($nameFocused)
                    .onSubmit(commitRename)
                    .onExitCommand { newName = nil }
                    .onAppear { nameFocused = true }
                    .padding(.horizontal, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.1)))
            } else {
                Text(item.name)
                    .font(.system(size: DS.text(11)))
                    .lineLimit(2).truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(DS.Space.s)
        .frame(height: 112)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isHovered || isSelected ? DS.Palette.selected : DS.Palette.hover))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isHovered, isOnShelf {
                IconButton(symbol: "xmark", help: "Bỏ khỏi kệ (file vẫn ở chỗ cũ)") { store.remove(item) }
                    .padding(2)
            }
        }
        .contentShape(Rectangle())
        .clickableCursor()
        .onHover { isHovered = $0 }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .highPriorityGesture(TapGesture().modifiers(.command).onEnded(onToggle))
        .help("\(Launcher.abbreviate(item.url.path))\nKéo ra để dùng · bấm đúp để mở · ⌘ + bấm để chọn nhiều")
        .contextMenu { menu }
        .task(id: item.id) { thumbnail = await Self.thumbnail(for: item.url) }
    }

    @ViewBuilder private var menu: some View {
        Button("Mở") { NSWorkspace.shared.open(item.url) }
        Button("Hiện trong Finder") { Launcher.revealInFinder(item.url.path) }
        Button("Copy đường dẫn") { Launcher.copy(item.url.path) }
        Button("Đổi tên…") { newName = item.name }
        if item.kind == .image {
            Divider()
            Button("Đổi sang JPG") { run { try store.convert(item, to: .jpeg) } }
            Button("Đổi sang PNG") { run { try store.convert(item, to: .png) } }
            Button("Đổi sang HEIC") { run { try store.convert(item, to: .heic) } }
            Button("Nén ảnh (JPG 70%)") { run { try store.convert(item, to: .jpeg, quality: 0.7) } }
            Button("Thu nhỏ còn 1920 px") { run { try store.convert(item, to: .jpeg, maxPixels: 1920) } }
            Button("Xoá nền ảnh") {
                Task {
                    do { try await store.removeBackground(item); report(nil) } catch { report(error.localizedDescription) }
                }
            }
        }
        Divider()
        Button("Nén ZIP") {
            Task {
                do { try await store.zip(item); report(nil) } catch { report(error.localizedDescription) }
            }
        }
        Divider()
        if isOnShelf {
            Button("Bỏ khỏi kệ") { store.remove(item) }
        } else {
            Button("Thêm lên kệ") { store.add([item.url]) }
        }
    }

    private func commitRename() {
        guard let name = newName else { return }
        newName = nil
        do {
            try store.rename(item, to: name)
            report(nil)
            onChange()
        } catch {
            report(error.localizedDescription)
        }
    }

    private func run(_ action: () throws -> Void) {
        do { try action(); report(nil) } catch { report(error.localizedDescription) }
    }

    static func thumbnail(for url: URL) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 128, height: 128),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
}
