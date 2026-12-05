import SwiftUI

/// The one frame every tab shares, so switching tabs never moves or resizes anything:
///
///     ▓▓▓ camera ▓▓▓                  ← empty row, as tall as the housing
///     [rail] [ body: fixed size ]     ← tabs as an icon rail on the left, ↻ and ⚙︎ at its foot
///
/// Dark app-screen rules: #000 ground, surfaces one tone step up with no shadow,
/// selection by brightness rather than colour, two greys for text.
enum NotchLayout {
    static let width: CGFloat = 760
    /// Height of the rail and the tab body.
    static let bodyHeight: CGFloat = 420
    static let railWidth: CGFloat = 44
    static let padding = DS.Space.l
    static let gap = DS.Space.m
    static let radius: CGFloat = 22
    /// The concave corners where the notch meets the menu bar, like the real housing.
    static let ear: CGFloat = 10
    static let collapsedEar: CGFloat = 6
    static let cardRadius: CGFloat = 16

    /// What a tab gets beside the rail.
    static var bodyWidth: CGFloat { width - 2 * padding - railWidth - gap }

    /// The window never resizes: it is as big as the open notch, and the shape animates inside it.
    /// (Resizing the window on every open made the content land one frame late and jump.)
    static func windowSize(notch: CGSize) -> CGSize {
        CGSize(width: width + 2 * ear, height: notch.height + bodyHeight + padding + 8)
    }

    /// Spring for opening, closing and peeking.
    static let motion = Animation.spring(response: 0.36, dampingFraction: 0.86)

    /// Bottom corners: the real housing is ~10pt round, an open panel 22.
    static func radius(collapsedHeight: CGFloat, isOpen: Bool) -> CGFloat {
        isOpen ? radius : collapsedHeight / 3
    }

    enum Ink {
        static let surface = Color.white.opacity(0.07)
        static let selected = Color.white.opacity(0.14)
        static let hover = Color.white.opacity(0.07)
        /// Secondary text, ~#b4b4b4 on black.
        static let muted = Color.white.opacity(0.70)
        /// Meta text, ~#949494 on black.
        static let faint = Color.white.opacity(0.58)
    }
}

/// The tabs as a column of icons; the name and shortcut show on hover. The current tab's
/// commands and ⚙︎ sit at the foot.
struct NotchRail<Footer: View>: View {
    @Binding var selection: NotchTab
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(spacing: DS.Space.xxs) {
            ForEach(Array(NotchTab.bar.enumerated()), id: \.element) { index, tab in
                if tab == NotchTab.firstDevTab {
                    Capsule().fill(Color.white.opacity(0.12)).frame(width: 18, height: 1).padding(.vertical, 3)
                }
                RailButton(tab: tab, shortcut: index + 1, isSelected: selection == tab) { selection = tab }
            }
            Spacer(minLength: DS.Space.s)
            footer
        }
        .padding(.vertical, DS.Space.xs + 2)
        .frame(width: NotchLayout.railWidth, height: NotchLayout.bodyHeight)
        .background(RoundedRectangle(cornerRadius: NotchLayout.cardRadius, style: .continuous).fill(NotchLayout.Ink.surface))
    }
}

private struct RailButton: View {
    let tab: NotchTab
    let shortcut: Int
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: tab.symbol)
                .font(.system(size: DS.text(14), weight: .medium))
                .foregroundStyle(isSelected ? Color.white : isHovered ? Color.white.opacity(0.85) : NotchLayout.Ink.muted)
                // 10 tabs + divider + ↻ + ⚙︎ must fit in bodyHeight (420) with room to spare,
                // or the column overflows and shifts when a tab with ↻ is picked.
                .frame(width: 34, height: 28)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? NotchLayout.Ink.selected : isHovered ? NotchLayout.Ink.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .help("\(tab.title) · ⌘\(shortcut % 10)")
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension View {
    /// One block of content on the black ground: a tone step up, no border, no shadow.
    func notchCard(padding: CGFloat = DS.Space.l) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: NotchLayout.cardRadius, style: .continuous)
                .fill(NotchLayout.Ink.surface))
    }
}

/// A card's title row: what the block is, and an optional note on the right.
struct NotchCardTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: DS.text(13), weight: .semibold))
            Spacer(minLength: DS.Space.s)
            trailing.font(.system(size: DS.text(12))).foregroundStyle(NotchLayout.Ink.faint)
        }
    }
}

extension NotchCardTitle where Trailing == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// Every "nothing here" state: an icon, a line of text, an optional button.
struct NotchEmptyRow: View {
    let symbol: String
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Label(text, systemImage: symbol)
                .font(.system(size: DS.text(13)))
                .foregroundStyle(NotchLayout.Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action).controlSize(.small).clickableCursor()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A whole card or canvas with nothing in it: the message sits in the middle, not in a corner.
struct NotchEmptyState: View {
    let symbol: String
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: DS.Space.s) {
            Image(systemName: symbol).font(.system(size: DS.text(22), weight: .regular)).foregroundStyle(NotchLayout.Ink.faint)
            Text(text).font(.system(size: DS.text(13))).foregroundStyle(NotchLayout.Ink.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action).controlSize(.small).padding(.top, DS.Space.xxs).clickableCursor()
            }
        }
        .padding(.horizontal, DS.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// List on the left, the selected item's details on the right, each in its own card.
/// The list keeps about the 320pt width the Dev views were designed for; the details take the rest.
struct NotchSplit<List: View, Detail: View>: View {
    var listWidth: CGFloat = 310
    @ViewBuilder let list: List
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack(spacing: NotchLayout.gap) {
            ScrollView {
                list.frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.never)
            .defaultScrollAnchor(.top)
            .notchCard()
            .frame(width: listWidth)
            // A hard width: content that is too wide wraps or truncates instead of widening the notch.
            detail.notchCard().frame(width: NotchLayout.bodyWidth - listWidth - NotchLayout.gap)
        }
    }
}

/// The detail side of a NotchSplit: scrolls when long, an empty state in the middle when nothing is picked.
struct NotchDetail<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView { content.frame(maxWidth: .infinity, alignment: .topLeading) }
            .scrollIndicators(.never)
            .defaultScrollAnchor(.top)
    }
}

/// The notch outline: concave "ears" at the top flare into the menu bar, rounded corners at the bottom.
/// Content sits `topRadius` in from each side, between the ears.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let t = topRadius, b = min(bottomRadius, (r.width - 2 * topRadius) / 2, r.height - topRadius)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY + t), control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: r.maxY), control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.maxY - b), control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - t, y: r.minY))
        p.closeSubpath()
        return p
    }
}
