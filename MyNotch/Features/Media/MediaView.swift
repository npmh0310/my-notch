import SwiftUI

/// "Nhạc & việc": what's playing (Spotify or YouTube) on the left, the to-do list on the right.
/// Both cards fill the fixed tab body (NotchLayout).
struct MediaView: View {
    let spotify: SpotifyStore
    let youtube: YouTubeStore
    let todos: TodoStore

    var body: some View {
        Self.layout(nowPlaying: nowPlaying, todos: TodoCard(store: todos))
    }

    private var nowPlaying: NowPlayingCard {
        if Self.showsYouTube(spotify: spotify.track, youtube: youtube.track) {
            return NowPlayingCard(source: "YouTube", controls: youtube, store: spotify, status: .playing, track: youtube.track,
                                  artwork: youtube.artwork, automationDenied: false, wideArtwork: true)
        }
        return NowPlayingCard(source: "Spotify", controls: spotify, store: spotify, status: spotify.status, track: spotify.track,
                              artwork: spotify.artwork, automationDenied: spotify.automationDenied, notice: youtube.problem)
    }

    /// YouTube while it plays, or when it has a video and Spotify has nothing; else Spotify.
    static func showsYouTube(spotify: SpotifyStore.Track?, youtube: SpotifyStore.Track?) -> Bool {
        guard let youtube else { return false }
        return youtube.isPlaying || spotify == nil
    }

    static func layout(nowPlaying: NowPlayingCard, todos: TodoCard) -> some View {
        HStack(spacing: NotchLayout.gap) {
            nowPlaying.notchCard().frame(width: 290)
            todos.notchCard()
        }
    }
}

/// Values in, so every state can be rendered without Spotify (see LayoutSnapshotTests).
struct NowPlayingCard: View {
    /// "Spotify" or "YouTube", top right.
    let source: String
    let controls: any MediaControls
    /// For the empty states and the permission button, which are about Spotify.
    let store: SpotifyStore
    let status: SpotifyStore.Status
    let track: SpotifyStore.Track?
    let artwork: NSImage?
    let automationDenied: Bool
    /// Why YouTube isn't shown (a browser permission), when it can't be read.
    var notice: String?
    /// YouTube thumbnails are 16:9 and fill the cover; square album art sits inside it.
    var wideArtwork = false

    /// The artwork's average colour, washed over the top of the card. Worked out once per image.
    @State private var tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            NotchCardTitle(title: "Đang phát") { Text(source) }
            if let notice { NotchEmptyRow(symbol: "exclamationmark.triangle", text: notice) }
            if let track {
                Cover(image: artwork, wide: wideArtwork, tint: tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.system(size: DS.text(15), weight: .semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if !track.artist.isEmpty {
                        Text(track.artist).font(.system(size: DS.text(13))).foregroundStyle(NotchLayout.Ink.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if automationDenied {
                    NotchEmptyRow(symbol: "hand.raised", text: "Cho phép điều khiển Spotify để dùng các nút.",
                                  actionTitle: "Mở Cài đặt") { store.openAutomationSettings() }
                } else {
                    ProgressRow(track: track) { controls.seek(to: $0) }
                    HStack(spacing: DS.Space.xl) {
                        control("backward.fill", "Bài trước", size: 15) { controls.previous() }
                        PlayButton(isPlaying: track.isPlaying) { controls.playPause() }
                            .help(track.isPlaying ? "Tạm dừng" : "Phát")
                            .accessibilityLabel(track.isPlaying ? "Tạm dừng" : "Phát")
                        control("forward.fill", "Bài sau", size: 15) { controls.next() }
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                switch status {
                case .notInstalled:
                    NotchEmptyState(symbol: "music.note", text: "Chưa cài Spotify")
                case .notRunning:
                    NotchEmptyState(symbol: "music.note", text: "Spotify chưa mở", actionTitle: "Mở Spotify") { store.openSpotify() }
                case .idle, .playing:
                    NotchEmptyState(symbol: "music.note", text: "Spotify chưa phát bài nào")
                }
            }
        }
        // Drawn under the card's padding, out to its rounded edge.
        .background {
            if track != nil, let tint {
                RoundedRectangle(cornerRadius: NotchLayout.cardRadius, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.35), .clear], startPoint: .top, endPoint: .center))
                    .padding(-DS.Space.l)
            }
        }
        .task(id: artwork.map(ObjectIdentifier.init)) { tint = artwork.flatMap(Self.averageColor) }
    }

    /// Draws the image into one pixel: its average colour, a little brightened so dark covers still show.
    static func averageColor(_ image: NSImage) -> Color? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = data.assumingMemoryBound(to: UInt8.self)
        let color = NSColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        return Color(nsColor: color.usingColorSpace(.deviceRGB).map {
            NSColor(hue: $0.hueComponent, saturation: min($0.saturationComponent * 1.2, 1), brightness: max($0.brightnessComponent, 0.55), alpha: 1)
        } ?? color)
    }

    private func control(_ symbol: String, _ label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        ControlButton(symbol: symbol, size: size, action: action).help(label).accessibilityLabel(label)
    }
}

/// The artwork in a 16:9 box across the card. Wide (YouTube) fills it, cropping the 4:3
/// letterbox bars; square album art sits in the middle on its own colour.
private struct Cover: View {
    let image: NSImage?
    let wide: Bool
    let tint: Color?

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill((tint ?? NotchLayout.Ink.selected).opacity(0.25))
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image {
                    if wide {
                        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    } else {
                        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                            .padding(DS.Space.s)
                    }
                } else {
                    Image(systemName: "music.note").font(.system(size: DS.text(22))).foregroundStyle(NotchLayout.Ink.muted)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Play / pause: a solid white disc, the one button that matters most.
private struct PlayButton: View {
    let isPlaying: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: DS.text(18)))
                .foregroundStyle(.black)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.white))
                .scaleEffect(isHovered ? 1.06 : 1)
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
    }
}

/// A transport button: a soft circle shows on hover and while pressed.
private struct ControlButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: DS.text(size)))
                .frame(width: 40, height: 40)
                .background(Circle().fill(isHovered ? NotchLayout.Ink.hover : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .clickableCursor()
        .onHover { isHovered = $0 }
    }
}

/// Elapsed / bar / total. Click or drag the bar to seek.
private struct ProgressRow: View {
    let track: SpotifyStore.Track
    let seek: (TimeInterval) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let position = track.position(at: context.date)
            VStack(spacing: DS.Space.xs) {
                GeometryReader { proxy in
                    let fraction = track.duration > 0 ? position / track.duration : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(NotchLayout.Ink.selected)
                        Capsule().fill(Color.white).frame(width: proxy.size.width * fraction)
                    }
                    .frame(height: 4)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .clickableCursor()
                    .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                        let x = min(max(value.location.x / max(proxy.size.width, 1), 0), 1)
                        seek(x * track.duration)
                    })
                }
                .frame(height: 12)
                HStack {
                    Text(Self.time(position))
                    Spacer()
                    Text(Self.time(track.duration))
                }
                .font(.system(size: DS.text(11)).monospacedDigit())
                .foregroundStyle(NotchLayout.Ink.faint)
            }
        }
    }

    static func time(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(NotchLayout.Ink.selected)
                    .overlay(Image(systemName: "music.note").foregroundStyle(NotchLayout.Ink.muted))
            }
        }
        .frame(width: size, height: size)
        // Nested radii step down from the card's 16.
        .clipShape(RoundedRectangle(cornerRadius: min(10, size / 4), style: .continuous))
    }
}

/// Việc cần làm: type and ↩ to add, click the circle to tick off, ✕ on hover to delete.
struct TodoCard: View {
    let store: TodoStore
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            NotchCardTitle(title: "Việc cần làm") {
                if store.doneCount > 0 {
                    Button("Xoá \(store.doneCount) việc xong") { store.clearDone() }.buttonStyle(.plain).clickableCursor()
                } else if !store.items.isEmpty {
                    Text("\(store.items.count) việc")
                }
            }
            TextField("Thêm việc, ↩ để lưu", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: DS.text(13)))
                .padding(.horizontal, DS.Space.s + 2)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(NotchLayout.Ink.hover))
                .onSubmit {
                    store.add(draft)
                    draft = ""
                }
            if store.items.isEmpty {
                NotchEmptyState(symbol: "checklist", text: "Chưa có việc nào")
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(store.sorted) { todo in
                            TodoRow(todo: todo) { store.toggle(todo) } delete: { store.delete(todo) }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }
}

private struct TodoRow: View {
    let todo: Todo
    let toggle: () -> Void
    let delete: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: DS.Space.s) {
            Button(action: toggle) {
                Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: DS.text(15)))
                    .foregroundStyle(todo.isDone ? Color.accentColor : NotchLayout.Ink.muted)
            }
            .buttonStyle(.plain)
            .clickableCursor()
            .accessibilityLabel(todo.isDone ? "Bỏ đánh dấu xong" : "Đánh dấu xong")
            Text(todo.text)
                .font(.system(size: DS.text(13)))
                .strikethrough(todo.isDone)
                .foregroundStyle(todo.isDone ? NotchLayout.Ink.faint : .primary)
                .lineLimit(2)
            Spacer(minLength: DS.Space.xs)
            if isHovered { IconButton(symbol: "xmark", help: "Xoá việc này", tint: DS.Palette.danger, action: delete) }
        }
        .padding(.horizontal, DS.Space.s)
        .frame(minHeight: 34)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isHovered ? NotchLayout.Ink.hover : .clear))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

enum MeetingTime {
    /// "Đang họp", "còn 5 phút", "còn 2 giờ 10 phút".
    static func label(_ meeting: MeetingStore.Meeting, now: Date) -> String {
        if meeting.start <= now { return "Đang họp" }
        let minutes = Int((meeting.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "còn \(minutes) phút" }
        let rest = minutes % 60
        return rest == 0 ? "còn \(minutes / 60) giờ" : "còn \(minutes / 60) giờ \(rest) phút"
    }

    /// Short text for the notch wing, only when the meeting is close: "5p", "Họp".
    static func wing(_ meeting: MeetingStore.Meeting, now: Date, within: TimeInterval = 15 * 60) -> String? {
        if meeting.start <= now { return meeting.end > now ? "Họp" : nil }
        let left = meeting.start.timeIntervalSince(now)
        guard left <= within else { return nil }
        return "\(Int((left / 60).rounded(.up)))p"
    }
}
