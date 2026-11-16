import Defaults
import SwiftUI

struct PortsView: View {
    let store: PortsStore
    var lastRefreshed: Date?

    @State private var query = ""
    @State private var selectedID: ListeningPort.ID?
    @Default(.showAllPorts) private var showAll
    @Default(.collapsedPortGroups) private var collapsed
    @State private var pickedRecents: Set<RecentPort.ID> = []

    var body: some View {
        NotchSplit {
            list
        } detail: {
            if let picked {
                NotchDetail { PortDetailView(store: store, portID: picked) { self.selectedID = nil } }
            } else {
                NotchEmptyState(symbol: "network", text: "Chọn một port để xem project, tiến trình và các thao tác.")
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            // The tab names the list and ↻ refreshes it, so no title block here.
            SearchField(text: $query, prompt: "Tìm trong \(shownCount) port")

            content
        }
    }

    @ViewBuilder private var content: some View {
        if let error = store.errorMessage, store.ports.isEmpty {
            EmptyState(symbol: "exclamationmark.triangle", title: "Couldn't read ports", message: error)
        } else if !store.hasLoaded {
            EmptyState(symbol: "network", title: "Scanning…")
        } else if visible.isEmpty, recents.isEmpty {
            EmptyState(symbol: "network.slash",
                       title: query.isEmpty ? "Nothing is listening" : "No matches",
                       message: query.isEmpty ? "Start a dev server and it shows up here." : nil)
        } else if !visible.isEmpty {
            rows
        }

        if query.isEmpty, hiddenCount > 0 || showAll {
            HStack {
                Text(showAll ? "Đang hiện tất cả port" : "\(hiddenCount) port khác đang ẩn")
                Spacer()
                Button(showAll ? "Ẩn" : "Hiện") { showAll.toggle() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .clickableCursor()
            }
            .font(DS.Typography.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, DS.Space.s)
            .padding(.top, DS.Space.xs)
        }

        if store.hasLoaded, !recents.isEmpty {
            recentRows.padding(.top, DS.Space.m)
        }
    }

    /// The list column scrolls (NotchSplit), so rows never get their own scroll area.
    @ViewBuilder private var rows: some View {
        let groups = grouped
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            ForEach(groups, id: \.title) { group in
                groupHeader(group.title, count: group.ports.count)
                    .frame(height: 24)
                    .padding(.top, group.title == groups.first?.title ? 0 : DS.Space.m)
                if isExpanded(group.title) {
                    ForEach(group.ports) { port in
                        PortRow(port: port, isSelected: picked == port.id,
                                onSelect: { selectedID = port.id }, onStop: { await store.kill(port) })
                    }
                }
            }
        }
    }

    /// Project servers that ran recently but are stopped: one click starts them again.
    @ViewBuilder private var recentRows: some View {
        let list = VStack(alignment: .leading, spacing: DS.Space.xxs) {
            ForEach(recents) { recent in
                RecentPortRow(recent: recent, isPicked: pickedRecents.contains(recent.id)) {
                    if pickedRecents.remove(recent.id) == nil { pickedRecents.insert(recent.id) }
                } onStart: {
                    store.start([recent])
                }
            }
        }
        let picked = recents.filter { pickedRecents.contains($0.id) }

        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            HStack {
                GroupLabel(title: "Vừa dừng", count: recents.count)
                Spacer()
                if !picked.isEmpty {
                    Button("Chạy \(picked.count)", systemImage: "play.fill") {
                        store.start(picked)
                        pickedRecents = []
                    }
                    .buttonStyle(.plain)
                    .clickableCursor()
                    .font(DS.Typography.badge)
                    .foregroundStyle(DS.Palette.accent)
                    .help("Chạy các server đã chọn trong một tab iTerm")
                    .padding(.trailing, DS.Space.s)
                }
            }
            list
        }
    }

    /// Group label that folds its rows; folding is remembered across launches.
    private func groupHeader(_ title: String, count: Int) -> some View {
        Button {
            if collapsed.contains(title) { collapsed.removeAll { $0 == title } } else { collapsed.append(title) }
        } label: {
            HStack(spacing: 0) {
                GroupLabel(title: title, count: count)
                Image(systemName: "chevron.right")
                    .font(.system(size: DS.text(9), weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded(title) ? 90 : 0))
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .disabled(!query.isEmpty)
        .accessibilityLabel("\(title), \(isExpanded(title) ? "expanded" : "collapsed")")
    }

    /// Searching shows every match, folded groups included.
    private func isExpanded(_ title: String) -> Bool {
        !query.isEmpty || !collapsed.contains(title)
    }

    // MARK: - Filtering

    /// The clicked port, else the first one shown, so the details side is never blank.
    private var picked: ListeningPort.ID? {
        if let selectedID, visible.contains(where: { $0.id == selectedID }) { return selectedID }
        return grouped.first { isExpanded($0.title) }?.ports.first?.id
    }

    private var recents: [RecentPort] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let stopped = store.stopped
        // shortcut: hard-coded project list, move to a setting if more get added.
        guard !q.isEmpty else { return stopped.filter { $0.name.lowercased() != "boidat" } }
        return stopped.filter { recent in
            [String(recent.port), recent.name, recent.subpath, recent.framework]
                .compactMap { $0?.lowercased() }
                .contains { $0.contains(q) }
        }
    }

    private var visible: [ListeningPort] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else {
            return showAll ? store.ports : store.ports.filter { $0.category == .project }
        }
        // Searching looks at everything, hidden ports included.
        return store.ports.filter { port in
            [String(port.port), port.processName, port.project?.name, port.project?.subpath,
             port.project?.branch, port.project?.framework]
                .compactMap { $0?.lowercased() }
                .contains { $0.contains(q) }
        }
    }

    private var shownCount: Int {
        showAll ? store.ports.count : store.ports.count - hiddenCount
    }

    private var hiddenCount: Int {
        store.ports.count { $0.category != .project }
    }

    private var grouped: [(title: String, ports: [ListeningPort])] {
        let titles: [ListeningPort.Category: String] = [.project: "Projects", .service: "Services", .other: "Apps & system"]
        return Dictionary(grouping: visible, by: \.category)
            .sorted { $0.key < $1.key }
            .map { (titles[$0.key]!, $0.value) }
    }
}

private struct PortRow: View {
    let port: ListeningPort
    var isSelected = false
    let onSelect: () -> Void
    let onStop: () async -> Void

    @State private var confirmingStop = false

    var body: some View {
        ListRow(title: port.displayName, subtitle: subtitle,
                badge: port.isExposed ? StatusBadge(text: "LAN", tint: DS.Palette.warning) : nil,
                isSelected: isSelected) {
            Text(verbatim: ":\(port.port)")
                .font(DS.Typography.mono)
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
        } actions: {
            // Databases don't speak HTTP.
            if port.category != .service {
                IconButton(symbol: "safari", help: "Open \(port.url.absoluteString)") {
                    Launcher.openURL(port.url)
                }
            }
            if port.isOwnedByCurrentUser {
                stopButton
            }
        }
        .clickableCursor()
        .onTapGesture(perform: onSelect)
        .onHover { if !$0 { confirmingStop = false } }
    }

    /// Two clicks to stop: the first arms it, the second sends SIGTERM.
    @ViewBuilder private var stopButton: some View {
        if confirmingStop {
            Button {
                confirmingStop = false
                Task { await onStop() }
            } label: {
                Text("Stop?")
                    .font(DS.Typography.badge)
                    .foregroundStyle(.white)
                    .padding(.horizontal, DS.Space.s)
                    .frame(height: 22)
                    .background(Capsule().fill(DS.Palette.danger))
            }
            .buttonStyle(.plain)
            .clickableCursor()
            .help("Click again to stop \(port.processName) (PID \(port.pid))")
            .task {
                // Disarm if the second click doesn't come.
                try? await Task.sleep(for: .seconds(3))
                confirmingStop = false
            }
        } else {
            IconButton(symbol: "stop.circle", help: "Stop \(port.processName)", tint: DS.Palette.danger) {
                confirmingStop = true
            }
        }
    }

    /// "apps/web · Next.js · main" for projects, "node · 3493" otherwise.
    private var subtitle: String {
        guard let project = port.project else {
            return "\(port.processName) · \(port.pid)"
        }
        // The branch is in the details; here it only pushed the folder out of view.
        return [project.subpath, project.framework ?? port.processName]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

private struct RecentPortRow: View {
    let recent: RecentPort
    let isPicked: Bool
    let onToggle: () -> Void
    let onStart: () -> Void

    var body: some View {
        ListRow(title: recent.name, subtitle: subtitle,
                badge: isPicked ? StatusBadge(text: "Đã chọn", tint: DS.Palette.accent) : nil,
                isSelected: isPicked) {
            Text(verbatim: ":\(recent.port)")
                .font(DS.Typography.mono)
                .foregroundStyle(.tertiary)
                .frame(width: 62, alignment: .leading)
        } actions: {
            IconButton(symbol: "play.fill", help: "Run `\(recent.command)` in iTerm",
                       tint: DS.Palette.accent, action: onStart)
        }
        .clickableCursor()
        .onTapGesture(perform: onToggle)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    /// "apps/web · Next.js · 2h 5m ago".
    private var subtitle: String {
        [recent.subpath, recent.framework, RelativeTime.ago(recent.lastSeen)]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}
