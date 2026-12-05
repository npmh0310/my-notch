import Defaults
import SwiftUI

/// Type a few letters, Enter: a new iTerm tab in that project. ⌘1–9 opens the first nine
/// without typing, ⌘P pins the selected one. Clicking a project shows its details.
struct ProjectsView: View {
    let store: ProjectsStore
    /// For the servers running from a project, shown in its details.
    let ports: PortsStore
    var onOpen: () -> Void = {}

    @State private var query = ""
    /// The highlighted row: arrow keys move it, a click picks it, its details show on the right.
    @State private var selection = 0
    @FocusState private var searchFocused: Bool
    @State private var creating = false
    @State private var newName = ""
    @State private var newGroup = ""
    @State private var createError: String?
    @Default(.pinnedProjects) private var pinned
    @Default(.hiddenProjects) private var hidden

    var body: some View {
        NotchSplit {
            list
        } detail: {
            if let project = selectedProject {
                NotchDetail {
                    ProjectDetailView(store: store, project: project, ports: ports(in: project),
                                      onOpened: onOpen, onBack: {})
                        .id(project.id)
                }
                .modifier(ProjectFileDrop(path: project.path))
            } else {
                NotchEmptyState(symbol: "folder", text: "Chọn một project để xem git, server đang chạy và cách mở.")
            }
        }
    }

    private var selectedProject: Project? {
        let rows = visible
        return rows.indices.contains(selection) ? rows[selection] : nil
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: DS.Space.s) {
                searchField
                IconButton(symbol: creating ? "xmark" : "plus", help: creating ? "Huỷ" : "Tạo project mới", tint: .primary) {
                    creating.toggle()
                    createError = nil
                    if creating, newGroup.isEmpty { newGroup = groups.contains("personal") ? "personal" : groups.first ?? "" }
                }
            }
            if creating { createForm }
            content
        }
        .onChange(of: query) { selection = 0 }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(subtitle, text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit { open(at: selection) }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(phases: .down) { press in
                    // ⌘digits switch the notch's tabs; only ⌘P (pin) is handled here.
                    guard press.modifiers == .command else { return .ignored }
                    if press.characters == "p", visible.indices.contains(selection) {
                        store.togglePin(visible[selection])
                        return .handled
                    }
                    return .ignored
                }
        }
        .font(DS.Typography.body)
        .padding(.horizontal, DS.Space.s + 2)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.Palette.hover))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .strokeBorder(searchFocused ? Color.primary.opacity(0.22) : .clear, lineWidth: 1)
        )
    }

    @ViewBuilder private var content: some View {
        if !store.hasLoaded {
            EmptyState(symbol: "folder", title: "Scanning…")
        } else if store.projects.isEmpty {
            EmptyState(symbol: "folder.badge.questionmark", title: "No projects",
                       message: "Folders in ~/workspace/<group>/ show up here.")
        } else if visible.isEmpty {
            EmptyState(symbol: "magnifyingglass", title: "No matches")
        } else {
            rows
        }
    }

    private var rows: some View {
        let rows = visible
        // shortcut: arrow keys don't scroll the list column to the highlighted row; add a ScrollViewReader around NotchSplit's list if lists grow past one screen.
        return VStack(alignment: .leading, spacing: DS.Space.xxs) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, project in
                if query.isEmpty, let title = sectionTitle(at: index, in: rows) {
                    GroupLabel(title: title)
                        .padding(.top, index == 0 ? 0 : DS.Space.s)
                }
                ProjectRow(project: project,
                           isSelected: index == selection, isPinned: pinned.contains(project.id),
                           isHidden: hidden.contains(project.id),
                           onOpen: { open(at: index) }, onShow: { selection = index },
                           onPin: { store.togglePin(project) }, onHide: { store.toggleHidden(project) })
                    .id(project.id)
                    .modifier(ProjectFileDrop(path: project.path))
            }
        }
    }

    // MARK: - Create

    private var groups: [String] { Set(store.projects.map(\.group)).sorted() }

    private var createForm: some View {
        let slug = ProjectsStore.slug(newName)
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                TextField("Tên project", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(create)
                Picker("", selection: $newGroup) {
                    ForEach(groups, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Nhóm trong ~/workspace")
            }
            HStack(spacing: DS.Space.s) {
                Text(slug.isEmpty ? "~/workspace/\(newGroup)/…" : "~/workspace/\(newGroup)/\(slug)")
                    .font(DS.Typography.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: DS.Space.xs)
                Button("Tạo", action: create).controlSize(.small).disabled(slug.isEmpty)
            }
            if let createError {
                Text(createError).font(DS.Typography.caption).foregroundStyle(DS.Palette.warning)
            }
        }
        .padding(DS.Space.m)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.Palette.hover))
    }

    private func create() {
        let name = newName
        let group = newGroup
        Task {
            do {
                let path = try await store.create(name: name, group: group)
                creating = false
                newName = ""
                createError = nil
                query = ""
                selection = visible.firstIndex { $0.path == path } ?? 0
            } catch {
                createError = error.localizedDescription
            }
        }
    }

    // MARK: - Data

    /// Hidden projects only show up when searched for, so they can be shown again.
    private var visible: [Project] {
        let ordered = ProjectRanking.sorted(store.projects, pinned: pinned)
        guard !query.isEmpty else { return ordered.filter { !hidden.contains($0.id) } }
        return ProjectRanking.search(ordered, query: query)
    }

    private var subtitle: String {
        let count = store.projects.count { !hidden.contains($0.id) }
        let hiddenCount = store.projects.count - count
        return "Tìm trong \(count) project" + (hiddenCount > 0 ? " · \(hiddenCount) ẩn" : "")
    }

    /// "Pinned", "Recent", then the group of each remaining project.
    private func sectionTitle(at index: Int, in rows: [Project]) -> String? {
        func title(_ project: Project) -> String {
            if pinned.contains(project.id) { return "Pinned" }
            if let date = project.lastActivity, date > .now - 14 * 86400 { return "Recent" }
            return "Older"
        }
        let current = title(rows[index])
        return index == 0 || title(rows[index - 1]) != current ? current : nil
    }

    /// Servers whose project is this folder or lives inside it.
    private func ports(in project: Project) -> [ListeningPort] {
        ports.ports.filter { port in
            guard port.category == .project else { return false }
            guard let root = port.project?.packagePath ?? port.workingDirectory else { return false }
            return root == project.path || root.hasPrefix(project.path + "/")
        }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        selection = min(max(selection + step, 0), max(visible.count - 1, 0))
        return .handled
    }

    private func open(at index: Int) {
        let rows = visible
        guard rows.indices.contains(index) else { return }
        store.open(rows[index])
        query = ""
        onOpen()
    }
}

/// The same file target on a project row and its detail pane.
private struct ProjectFileDrop: ViewModifier {
    let path: String
    @State private var isTargeted = false
    @State private var error: String?
    @State private var copied = false

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: DS.Radius.control)
                        .strokeBorder(DS.Palette.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if copied {
                    Text("Đã chép file")
                        .font(DS.Typography.caption)
                        .padding(DS.Space.s)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.control))
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
                Task {
                    do {
                        try await Task.detached {
                            for url in urls { try ProjectsStore.copyFile(url, into: path) }
                        }.value
                        copied = true
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                return true
            } isTargeted: { isTargeted = $0 }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
            .alert("Không chép được file", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("Đóng", role: .cancel) { error = nil }
            } message: {
                Text(error ?? "")
            }
    }
}

private struct ProjectRow: View {
    let project: Project
    let isSelected: Bool
    let isPinned: Bool
    let isHidden: Bool
    /// Opens a terminal: the hover button.
    let onOpen: () -> Void
    /// Shows the details: a click on the row.
    let onShow: () -> Void
    let onPin: () -> Void
    let onHide: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: DS.Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: DS.Space.xs) {
                    Text(project.name).font(DS.Typography.bodyMedium).lineLimit(1)
                    if isPinned { Image(systemName: "pin.fill").font(.system(size: DS.text(9))).foregroundStyle(.secondary) }
                }
                Text(subtitle).font(DS.Typography.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            if isHovered {
                if !isHidden {
                    IconButton(symbol: isPinned ? "pin.slash" : "pin", help: isPinned ? "Unpin" : "Pin to top", action: onPin)
                }
                IconButton(symbol: isHidden ? "eye" : "eye.slash",
                           help: isHidden ? "Show in the list again" : "Hide from the list (still found by search)",
                           action: onHide)
                IconButton(symbol: "terminal", help: "Open in a new iTerm tab", action: onOpen)
            }
        }
        .padding(.horizontal, DS.Space.s)
        .frame(minHeight: 48)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? DS.Palette.selected : isHovered ? DS.Palette.hover : .clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) { Launcher.revealInFinder(project.path) }
        .onTapGesture(perform: onShow)
        .clickableCursor()
        .help("\(project.path) · Nháy đúp để mở Finder")
    }

    /// "madison · 2m ago", "start-up/tium-power · 3d ago".
    private var subtitle: String {
        let place = [project.group, project.parent].compactMap { $0 }.joined(separator: "/") + (isHidden ? " · hidden" : "")
        guard let date = project.lastActivity else { return place }
        return "\(place) · \(RelativeTime.ago(date))"
    }
}
