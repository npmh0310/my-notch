import AppKit
import Observation

/// The buttons on the Now Playing card, for Spotify or a YouTube tab.
protocol MediaControls: AnyObject {
    func playPause()
    func next()
    func previous()
    func seek(to seconds: TimeInterval)
}

/// YouTube (and YouTube Music) playing in Chrome or Brave. Browsers don't tell other apps what
/// plays, so while one runs this asks every few seconds over AppleScript, running a little
/// JavaScript in the YouTube tabs. That needs View › Developer › Allow JavaScript from Apple
/// Events switched on in the browser; `problem` says so until it is.
@Observable
final class YouTubeStore: MediaControls {
    nonisolated static let browsers = ["com.google.Chrome": "Chrome", "com.brave.Browser": "Brave"]

    /// One YouTube tab, as the list script reports it.
    nonisolated struct Tab {
        let window: Int
        let tab: Int
        let track: SpotifyStore.Track
        let artworkURL: URL?
    }

    private(set) var track: SpotifyStore.Track?
    private(set) var artwork: NSImage?
    /// Why YouTube can't be read, for the card; nil when fine.
    private(set) var problem: String?

    @ObservationIgnored private var current: (browser: String, window: Int, tab: Int)?
    @ObservationIgnored private var artworkURL: URL?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var isRefreshing = false

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer?.tolerance = 1
        refresh()
    }

    func refresh() {
        guard !isRefreshing else { return }
        let scripts = Self.browsers.sorted(by: { $0.key < $1.key })
            .filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.key).isEmpty }
            .map { (id: $0.key, name: $0.value, script: Self.listScript(browser: $0.key)) }
        isRefreshing = true
        Task { [weak self] in
            var results: [(id: String, name: String, result: ScriptResult)] = []
            for script in scripts { results.append((script.id, script.name, await Self.run(script.script))) }
            self?.apply(results)
        }
    }

    private func apply(_ results: [(id: String, name: String, result: ScriptResult)]) {
        isRefreshing = false
        var best: (browser: String, tab: Tab)?
        var problem: String?
        for (id, name, result) in results {
            if result.output == nil, result.errorNumber != nil || result.errorMessage != nil {
                problem = Self.describe(result, browser: name)
                continue
            }
            if let tab = Self.pick(Self.parse(result.output ?? "")), best == nil || (tab.track.isPlaying && best?.tab.track.isPlaying != true) {
                best = (id, tab)
            }
        }
        if problem != self.problem { self.problem = problem }
        current = best.map { ($0.browser, $0.tab.window, $0.tab.tab) }
        let new = best?.tab.track
        if new != track { track = new }
        loadArtwork(best?.tab.artworkURL)
    }

    // MARK: - Buttons

    func playPause() { command("var v = document.querySelector('video'); v.paused ? v.play() : v.pause()") }
    func next() { command("document.querySelector('.ytp-next-button, ytmusic-player-bar .next-button')?.click()") }
    func previous() { command("document.querySelector('video').currentTime = 0") }
    func seek(to seconds: TimeInterval) { command("document.querySelector('video').currentTime = \(Int(seconds))") }

    private func command(_ js: String) {
        guard let current else { return }
        let script = """
        with timeout of 2 seconds
            tell application id "\(current.browser)" to execute (tab id \(current.tab) of window id \(current.window)) javascript \(TerminalLauncher.appleScriptString(js))
        end timeout
        """
        Task { [weak self] in
            _ = await Self.run(script)
            self?.refresh()
        }
    }

    // MARK: - Reading the tabs

    /// Reads the page's own media-session info (what macOS shows too), else the tab title.
    nonisolated static let readJS = """
    (function () {
      var v = document.querySelector('video');
      if (!v || !v.currentSrc) return '';
      var m = navigator.mediaSession && navigator.mediaSession.metadata;
      var art = m && m.artwork && m.artwork.length ? m.artwork[m.artwork.length - 1].src : '';
      return JSON.stringify({
        id: new URLSearchParams(location.search).get('v') || location.pathname,
        title: (m && m.title) || document.title.replace(/ - YouTube( Music)?$/, ''),
        artist: (m && m.artist) || '',
        art: art,
        duration: isFinite(v.duration) ? v.duration : 0,
        position: v.currentTime || 0,
        paused: v.paused
      });
    })()
    """

    /// One line per YouTube tab with a video: window id, tab id, the JSON above, tab-separated.
    static func listScript(browser: String) -> String {
        """
        with timeout of 2 seconds
            tell application id "\(browser)"
                set out to ""
                repeat with w in windows
                    set wid to id of w
                    set urls to URL of tabs of w
                    set ids to id of tabs of w
                    repeat with i from 1 to count of urls
                        set u to item i of urls
                        if u contains "youtube.com/watch" or u contains "youtube.com/shorts/" then
                            set r to execute (tab id (item i of ids) of w) javascript \(TerminalLauncher.appleScriptString(readJS))
                            if r is not missing value and r is not "" then
                                set out to out & wid & (character id 9) & (item i of ids) & (character id 9) & r & linefeed
                            end if
                        end if
                    end repeat
                end repeat
                return out
            end tell
        end timeout
        """
    }

    nonisolated private struct Info: Decodable {
        let id: String
        let title: String
        let artist: String
        let art: String
        let duration: Double
        let position: Double
        let paused: Bool
    }

    nonisolated static func parse(_ output: String, now: Date = Date()) -> [Tab] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard parts.count == 3, let window = Int(parts[0]), let tab = Int(parts[1]),
                  let info = try? JSONDecoder().decode(Info.self, from: Data(parts[2].utf8)), !info.title.isEmpty else { return nil }
            let track = SpotifyStore.Track(id: info.id, title: info.title, artist: info.artist, album: "", duration: info.duration,
                                           isPlaying: !info.paused, position: info.position, positionDate: now)
            let art = URL(string: info.art) ?? URL(string: "https://i.ytimg.com/vi/\(info.id)/hqdefault.jpg")
            return Tab(window: window, tab: tab, track: track, artworkURL: art)
        }
    }

    /// The playing tab, else the first with a video.
    nonisolated static func pick(_ tabs: [Tab]) -> Tab? {
        tabs.first { $0.track.isPlaying } ?? tabs.first
    }

    private static func describe(_ result: ScriptResult, browser: String) -> String {
        // -1743: not allowed to send Apple events to the browser.
        if result.errorNumber == -1743 {
            return "Cho phép MyNotch điều khiển \(browser) (Cài đặt → Quyền riêng tư → Tự động hoá) để hiện YouTube"
        }
        if (result.errorMessage ?? "").contains("JavaScript") {
            return "Bật \(browser) › View › Developer › Allow JavaScript from Apple Events để hiện YouTube"
        }
        return "Không đọc được YouTube trong \(browser)"
    }

    private func loadArtwork(_ url: URL?) {
        guard url != artworkURL else { return }
        artworkURL = url
        artwork = nil
        guard let url else { return }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url), let image = NSImage(data: data) else { return }
            guard let self, self.artworkURL == url else { return }
            self.artwork = image
        }
    }

    nonisolated struct ScriptResult: Sendable {
        let output: String?
        let errorNumber: Int?
        let errorMessage: String?
    }

    /// osascript, not NSAppleScript: NSAppleScript off the main thread crashed (SIGSEGV in AESendMessage),
    /// and on the main thread it would freeze the notch while the browser or its permission prompt waits.
    nonisolated private static func run(_ source: String) async -> ScriptResult {
        guard let result = try? await ShellRunner.run("/usr/bin/osascript", arguments: ["-e", source], timeout: .seconds(120)) else {
            return ScriptResult(output: nil, errorNumber: nil, errorMessage: "osascript không chạy được")
        }
        if result.succeeded { return ScriptResult(output: result.stdout, errorNumber: nil, errorMessage: nil) }
        return ScriptResult(output: nil, errorNumber: errorNumber(result.stderr), errorMessage: result.stderr)
    }

    /// osascript ends its error line with the number: "… execution error: Not authorized … (-1743)".
    nonisolated static func errorNumber(_ stderr: String) -> Int? {
        let line = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasSuffix(")"), let open = line.lastIndex(of: "(") else { return nil }
        return Int(line[line.index(after: open)..<line.index(before: line.endIndex)])
    }
}
