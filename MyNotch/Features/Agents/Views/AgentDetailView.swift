import AppKit
import SwiftUI

extension AgentSession.State {
    var title: String {
        switch self {
        case .idle: "Đang rảnh"
        case .working: "Đang chạy"
        case .waiting: "Chờ bạn duyệt"
        case .done: "Xong"
        case .error: "Lỗi"
        }
    }

    var color: Color {
        switch self {
        case .idle: DS.Palette.idle
        case .working: DS.Palette.accent
        case .waiting: DS.Palette.warning
        case .done: DS.Palette.success
        case .error: DS.Palette.danger
        }
    }
}

/// One agent: what it was asked, what it is doing now, where.
struct AgentDetailView: View {
    let session: AgentSession

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            SectionHeader(title: session.title, subtitle: Launcher.abbreviate(session.cwd))
            StatusCard(color: session.state.color, title: session.state.title, summary: session.detail ?? "", fix: nil)
            VStack(alignment: .leading, spacing: 0) {
                if let prompt = session.prompt { InfoRow(label: "Yêu cầu", value: prompt, lineLimit: 4) }
                InfoRow(label: "Agent", value: session.agent + (session.orca ? " · Orca" : " · terminal"), copyable: false)
                InfoRow(label: "Cập nhật", value: RelativeTime.ago(session.updatedAt), copyable: false)
            }
            HStack(spacing: DS.Space.s) {
                if session.orca, let orca = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.stablyai.orca") {
                    ActionButton(title: "Mở Orca", symbol: "macwindow") { NSWorkspace.shared.open(orca) }
                }
                ActionButton(title: Launcher.editorName, symbol: "chevron.left.forwardslash.chevron.right") {
                    Launcher.openInEditor(session.cwd)
                }
                ActionButton(title: "Finder", symbol: "folder") { Launcher.revealInFinder(session.cwd) }
            }
        }
    }
}
