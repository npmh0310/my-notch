import AppKit
import Observation

/// What Spotify is playing. Spotify announces every change with a distributed
/// notification, so nothing polls; AppleScript fills in the artwork and runs the buttons.
/// AppleScript is only sent while Spotify runs, so MyNotch never launches it.
@Observable
final class SpotifyStore: MediaControls {
    struct Track: Equatable {
        var id: String
        var title: String
        var artist: String
        var album: String
        var duration: TimeInterval
        var isPlaying: Bool
        /// Position at `positionDate`; the view advances it while playing.
        var position: TimeInterval
        var positionDate: Date

        func position(at date: Date) -> TimeInterval {
            guard isPlaying else { return position }
            return min(duration, position + date.timeIntervalSince(positionDate))
        }

        /// From Spotify's `com.spotify.client.PlaybackStateChanged` userInfo. Nil when stopped.
        nonisolated static func parse(_ info: [AnyHashable: Any], now: Date = Date()) -> Track? {
            guard let state = info["Player State"] as? String, state != "Stopped",
                  let title = info["Name"] as? String, !title.isEmpty else { return nil }
            let durationMs = (info["Duration"] as? NSNumber)?.doubleValue ?? 0
            return Track(id: info["Track ID"] as? String ?? title,
                         title: title,
                         artist: info["Artist"] as? String ?? "",
                         album: info["Album"] as? String ?? "",
                         duration: durationMs / 1000,
                         isPlaying: state == "Playing",
                         position: (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0,
                         positionDate: now)
        }
    }

    nonisolated static let bundleID = "com.spotify.client"

    /// What the card shows when nothing is playing.
    enum Status: Equatable { case notInstalled, notRunning, idle, playing }

    private(set) var track: Track?
    private(set) var artwork: NSImage?
    /// The user said no to "MyNotch wants to control Spotify": track info still arrives,
    /// but the buttons and artwork need that permission.
    private(set) var automationDenied = false

    var status: Status {
        if track != nil { return .playing }
        if !isRunning {
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) == nil ? .notInstalled : .notRunning
        }
        return .idle
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
    @ObservationIgnored private var artworkTrackID: String?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
    }

    func start() {
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
        ) { [weak self] note in
            let track = Track.parse(note.userInfo ?? [:])
            MainActor.assumeIsolated { self?.update(track) }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == Self.bundleID else { return }
            MainActor.assumeIsolated { self?.update(nil) }
        })
        refresh()
    }

    /// Asks Spotify directly: on launch, and when the notch opens (the position drifts).
    func refresh() {
        guard isRunning else { return update(nil) }
        let script = """
        tell application id "com.spotify.client"
            set t to current track
            return {player state as string, name of t, artist of t, album of t, duration of t, player position, id of t}
        end tell
        """
        guard let result = run(script), result.numberOfItems == 7 else { return }
        let text = { (index: Int) in result.atIndex(index)?.stringValue ?? "" }
        let number = { (index: Int) in result.atIndex(index)?.doubleValue ?? 0 }
        let info: [String: Any] = [
            "Player State": text(1).capitalized,
            "Name": text(2), "Artist": text(3), "Album": text(4),
            "Duration": NSNumber(value: number(5)), // milliseconds, like the notification
            "Playback Position": NSNumber(value: number(6)),
            "Track ID": text(7),
        ]
        update(Track.parse(info))
    }

    func playPause() { command("playpause") }
    func next() { command("next track") }
    func previous() { command("previous track") }

    func seek(to seconds: TimeInterval) {
        command("set player position to \(Int(seconds))")
    }

    func openSpotify() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func command(_ verb: String) {
        guard isRunning else { return }
        _ = run("tell application id \"com.spotify.client\" to \(verb)")
        refresh()
    }

    private func update(_ new: Track?) {
        if new != track { track = new }
        guard let new else {
            artwork = nil
            artworkTrackID = nil
            return
        }
        if new.id != artworkTrackID { loadArtwork(for: new.id) }
    }

    private func loadArtwork(for id: String) {
        artworkTrackID = id
        artwork = nil
        guard let text = run("tell application id \"com.spotify.client\" to return artwork url of current track")?.stringValue,
              let url = URL(string: text) else { return }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data) else { return }
            guard let self, self.artworkTrackID == id else { return }
            self.artwork = image
        }
    }

    private func run(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("MyNotch Spotify: %@", error.description) }
        // -1743: not allowed to send Apple events to Spotify.
        let denied = (error?[NSAppleScript.errorNumber] as? Int) == -1743
        if denied != automationDenied { automationDenied = denied }
        return result
    }
}
