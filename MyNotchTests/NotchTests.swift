import AppKit
import PDFKit
import Testing
@testable import MyNotch

struct MeetingLinkTests {
    @Test func prefersCallLinkOverOtherLinks() {
        let notes = "Agenda: https://docs.google.com/doc/1\nJoin: https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc%40thread.v2/0?context=x"
        let url = MeetingStore.joinURL(url: nil, location: "Phòng 3", notes: notes)
        #expect(url?.host == "teams.microsoft.com")
    }

    @Test func readsUrlFieldAndLocation() {
        #expect(MeetingStore.joinURL(url: URL(string: "https://meet.google.com/abc-defg-hij"), location: nil, notes: nil)?
            .absoluteString == "https://meet.google.com/abc-defg-hij")
        #expect(MeetingStore.joinURL(url: nil, location: "https://us02web.zoom.us/j/123", notes: nil)?.host == "us02web.zoom.us")
    }

    @Test func noCallLinkIsNil() {
        #expect(MeetingStore.joinURL(url: URL(string: "https://example.com"), location: "Office", notes: "notzoom.us.evil.com") == nil)
    }

    @Test func teamsLinkOpensTheApp() {
        let web = URL(string: "https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc%40thread.v2/0?context=x")!
        #expect(MeetingStore.teamsAppURL(web).absoluteString == "msteams:/l/meetup-join/19%3ameeting_abc%40thread.v2/0?context=x")
        let meet = URL(string: "https://meet.google.com/abc")!
        #expect(MeetingStore.teamsAppURL(meet) == meet)
    }
}

struct MeetingTimeTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    func meeting(startIn minutes: Double, length: Double = 30) -> MeetingStore.Meeting {
        let start = now.addingTimeInterval(minutes * 60)
        return .init(title: "Daily", start: start, end: start.addingTimeInterval(length * 60), joinURL: nil, calendarColor: nil)
    }

    @Test func labels() {
        #expect(MeetingTime.label(meeting(startIn: 4.2), now: now) == "còn 5 phút")
        #expect(MeetingTime.label(meeting(startIn: 120), now: now) == "còn 2 giờ")
        #expect(MeetingTime.label(meeting(startIn: 130), now: now) == "còn 2 giờ 10 phút")
        #expect(MeetingTime.label(meeting(startIn: -5), now: now) == "Đang họp")
    }

    @Test func wingOnlyWhenClose() {
        #expect(MeetingTime.wing(meeting(startIn: 10), now: now) == "10p")
        #expect(MeetingTime.wing(meeting(startIn: 16), now: now) == nil)
        #expect(MeetingTime.wing(meeting(startIn: -5), now: now) == "Họp")
    }
}

struct SpotifyParseTests {
    @Test func parsesPlayingTrack() throws {
        let info: [AnyHashable: Any] = ["Player State": "Playing", "Name": "Song", "Artist": "Band", "Album": "LP",
                                        "Duration": NSNumber(value: 215_000), "Playback Position": NSNumber(value: 12.5),
                                        "Track ID": "spotify:track:1"]
        let track = try #require(SpotifyStore.Track.parse(info, now: Date(timeIntervalSince1970: 0)))
        #expect(track.isPlaying && track.duration == 215 && track.title == "Song")
        #expect(track.position(at: Date(timeIntervalSince1970: 10)) == 22.5)
        #expect(track.position(at: Date(timeIntervalSince1970: 1000)) == 215)
    }

    @Test func pausedDoesNotAdvanceAndStoppedIsNil() throws {
        let paused = try #require(SpotifyStore.Track.parse(["Player State": "Paused", "Name": "S", "Playback Position": NSNumber(value: 3)],
                                                           now: Date(timeIntervalSince1970: 0)))
        #expect(paused.position(at: Date(timeIntervalSince1970: 100)) == 3)
        #expect(SpotifyStore.Track.parse(["Player State": "Stopped", "Name": "S"]) == nil)
    }
}

struct YouTubeParseTests {
    @Test func parsesTabsAndPicksThePlayingOne() throws {
        let paused = #"{"id":"abc","title":"Paused one","artist":"Ch","art":"","duration":200,"position":5,"paused":true}"#
        let playing = #"{"id":"xyz","title":"Live","artist":"","art":"https://i.ytimg.com/a.jpg","duration":0,"position":9,"paused":false}"#
        let tabs = YouTubeStore.parse("1\t11\t\(paused)\n2\t22\t\(playing)\n3\t33\tnot json\n", now: Date(timeIntervalSince1970: 0))
        #expect(tabs.count == 2)
        #expect(tabs[0].artworkURL?.absoluteString == "https://i.ytimg.com/vi/abc/hqdefault.jpg")
        let pick = try #require(YouTubeStore.pick(tabs))
        #expect(pick.window == 2 && pick.tab == 22 && pick.track.isPlaying && pick.track.title == "Live")
        #expect(YouTubeStore.pick(Array(tabs.prefix(1)))?.track.title == "Paused one")
    }

    @Test func readsOsascriptErrorNumber() {
        #expect(YouTubeStore.errorNumber("0:12: execution error: Not authorized to send Apple events to Google Chrome. (-1743)\n") == -1743)
        #expect(YouTubeStore.errorNumber("no number here") == nil)
    }

    @Test func youTubeShowsWhenPlayingOrSpotifyIsEmpty() {
        let track = { (playing: Bool) in
            SpotifyStore.Track(id: "", title: "t", artist: "", album: "", duration: 1, isPlaying: playing, position: 0, positionDate: .now)
        }
        #expect(MediaView.showsYouTube(spotify: track(true), youtube: track(true)))
        #expect(!MediaView.showsYouTube(spotify: track(false), youtube: track(false)))
        #expect(MediaView.showsYouTube(spotify: nil, youtube: track(false)))
        #expect(!MediaView.showsYouTube(spotify: track(true), youtube: nil))
    }
}

struct NotchGeometryTests {
    @Test func hoveringEitherWingOpensTheNotch() {
        let rect = NotchGeometry.hoverRect(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                          notchSize: CGSize(width: 185, height: 32), visibleWidth: 349)
        #expect(rect.contains(CGPoint(x: 600, y: 966)))
        #expect(rect.contains(CGPoint(x: 912, y: 966)))
        #expect(!rect.contains(CGPoint(x: 580, y: 966)))
        #expect(!rect.contains(CGPoint(x: 932, y: 966)))
        #expect(!rect.contains(CGPoint(x: 756, y: 940)))
    }

    @Test func hoverRegionKeepsTheCameraWidthAndUsesTheSelectedScreen() {
        let rect = NotchGeometry.hoverRect(screenFrame: CGRect(x: -1920, y: 100, width: 1920, height: 1080),
                                          notchSize: CGSize(width: 200, height: 25), visibleWidth: 100)
        #expect(rect == CGRect(x: -1060, y: 1153, width: 200, height: 27))
    }

    @Test func notchWidthIsTheGapBetweenMenuBarAreas() {
        // 14" MacBook Pro: 1512 pt wide, 32 pt tall housing.
        let size = NotchGeometry.notchSize(screenWidth: 1512, safeTop: 32, leftArea: 664, rightArea: 663, menuBarHeight: 32)
        #expect(size == CGSize(width: 185, height: 32))
    }

    @Test func screenWithoutNotchGetsAPill() {
        let size = NotchGeometry.notchSize(screenWidth: 2560, safeTop: 0, leftArea: nil, rightArea: nil, menuBarHeight: 25)
        #expect(size == CGSize(width: 200, height: 25))
    }
}

struct ProjectSlugTests {
    @Test func makesAPlainFolderName() {
        #expect(ProjectsStore.slug("My App 2") == "my-app-2")
        #expect(ProjectsStore.slug("  Dự án Đẹp!  ") == "du-an-dep")
        #expect(ProjectsStore.slug("api_v2.service") == "api_v2.service")
    }

    @Test func neverEscapesTheGroupFolder() {
        #expect(ProjectsStore.slug("../../etc") == "etc")
        #expect(ProjectsStore.slug("a/b") == "a-b")
        #expect(ProjectsStore.slug("a..b") == "a-b")
        #expect(ProjectsStore.slug("///") == "")
    }
}

struct FlowLayoutTests {
    @Test func wrapsWhenTheRowIsFull() {
        let sizes = Array(repeating: CGSize(width: 60, height: 26), count: 5)
        let frames = FlowLayout.frames(for: sizes, width: 200, spacing: 6)
        #expect(frames.map(\.minY) == [0, 0, 0, 32, 32])
        #expect(frames.allSatisfy { $0.maxX <= 200 })
    }

    @Test func anItemWiderThanTheRowStillGetsItsOwnRow() {
        let frames = FlowLayout.frames(for: [CGSize(width: 50, height: 20), CGSize(width: 300, height: 20)],
                                       width: 200, spacing: 6)
        #expect(frames[1].origin == CGPoint(x: 0, y: 26))
    }
}

struct ShelfTests {
    @Test func uniqueNamesNeverOverwrite() {
        let taken: Set<String> = ["/d/photo.jpg", "/d/photo 2.jpg"]
        let url = ShelfStore.uniqueURL("photo", ext: "jpg", in: URL(fileURLWithPath: "/d")) { taken.contains($0) }
        #expect(url.path == "/d/photo 3.jpg")
    }

    @Test func kindsFromExtensions() {
        #expect(ShelfStore.Kind(URL(fileURLWithPath: "/x/a.PNG")) == .image)
        #expect(ShelfStore.Kind(URL(fileURLWithPath: "/x/a.mov")) == .video)
        #expect(ShelfStore.Kind(URL(fileURLWithPath: "/x/a.pdf")) == .pdf)
        #expect(ShelfStore.Kind(URL(fileURLWithPath: "/x/dir/", isDirectory: true)) == .folder)
        #expect(ShelfStore.Kind(URL(fileURLWithPath: "/x/a.zip")) == .other)
    }

    @Test func downloadsLoseTheBrowsersTemporaryExtension() {
        #expect(DownloadsWatcher.finalURL(URL(fileURLWithPath: "/D/app.dmg.crdownload")).lastPathComponent == "app.dmg")
        #expect(DownloadsWatcher.finalURL(URL(fileURLWithPath: "/D/song.mp3.download")).lastPathComponent == "song.mp3")
        #expect(DownloadsWatcher.finalURL(URL(fileURLWithPath: "/D/report.pdf")).lastPathComponent == "report.pdf")
    }
}

struct ClipTextTests {
    @Test func kinds() {
        #expect(ClipText.kind(of: "https://github.com/x/y") == .link)
        #expect(ClipText.kind(of: "#FF8800") == .color)
        #expect(ClipText.kind(of: "rgb(255, 136, 0)") == .color)
        #expect(ClipText.kind(of: "func a() {\n    return 1;\n}") == .code)
        #expect(ClipText.kind(of: "{\"a\": 1}") == .code)
        #expect(ClipText.kind(of: "Họp lúc 9 giờ nhé") == .text)
        #expect(ClipText.kind(of: "see https://a.com now") == .text)
    }

    @Test func colorFormats() throws {
        let color = try #require(ClipText.color("#f80"))
        #expect(ClipText.colorFormats(color) == ["#FF8800", "rgb(255, 136, 0)"])
        #expect(ClipText.color("#12345") == nil)
    }

    @Test func search() {
        #expect(ClipboardStore.matches(("Dự án mới", .text, "Notes"), query: "du an"))
        #expect(ClipboardStore.matches(("https://a.com", .link, "Google Chrome"), query: "@link"))
        #expect(ClipboardStore.matches(("x", .text, "Google Chrome"), query: "@chrome"))
        #expect(!ClipboardStore.matches(("x", .text, "Notes"), query: "@image"))
    }
}

struct ClipboardImageTests {
    @Test func thumbnailIsSmallAndKeepsTheRealSize() throws {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3000, pixelsHigh: 2000, bitsPerSample: 8,
                                                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let (thumbnail, size) = try #require(ClipboardStore.thumbnail(of: png))
        #expect(size == CGSize(width: 3000, height: 2000))
        var rect = CGRect.zero
        let pixels = try #require(thumbnail.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        #expect(max(pixels.width, pixels.height) <= 480)
    }
}

struct RecentDownloadsTests {
    @Test func newestFirstAndSkipsUnfinished() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (index, name) in ["old.pdf", "new.png", "half.zip.crdownload"].enumerated() {
            let url = folder.appendingPathComponent(name)
            try Data().write(to: url)
            try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: Double(1_000 + index))],
                                                  ofItemAtPath: url.path)
        }
        let names = ShelfStore.recentDownloads(in: folder).map(\.name)
        #expect(names.first == "new.png" || names.first == "old.pdf")
        #expect(Set(names) == ["old.pdf", "new.png"])
    }
}

struct NotesStoreTests {
    @Test func titleIsFirstLineWithoutHeadingMarks() {
        #expect(NotesStore.title(of: "\n  ## Họp sáng  \nchi tiết") == "Họp sáng")
        #expect(NotesStore.title(of: "  \n") == "Ghi chú trống")
    }

    @Test func attachedImageIsLinkedAndFound() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = NotesStore(folder: folder)
        let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        let link = try store.attach(image)
        #expect(!link.contains(" "))
        #expect(store.images(in: "a\n\(link)\n![x](assets/gone.png)").count == 1)
        #expect(NotesStore.imagePaths(in: "![](assets/a.png) ![b](https://x/y.png)") == ["assets/a.png"])
    }

    @Test func appleNotesBodyEscapesAndKeepsLines() {
        #expect(NotesStore.appleNotesBody("a<b\n\nc") == "<div>a&lt;b</div><div><br></div><div>c</div>")
    }

    @Test func createSaveDeleteKeepsNewestFirst() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = NotesStore(folder: folder)
        let first = try store.create("một")
        let second = try store.create("hai")
        #expect(first.id != second.id)
        try store.save("# một sửa", to: first)
        #expect(store.notes.map(\.title) == ["một sửa", "hai"])
        #expect(store.text(of: first) == "# một sửa")
        store.delete(second)
        store.reload()
        #expect(store.notes.map(\.id) == [first.id])
    }
}

struct NotesOrganiseTests {
    @Test func searchIgnoresCaseAndAccents() {
        let note = NotesStore.Note(url: URL(fileURLWithPath: "/n/a.md"), title: "Họp", text: "Họp sáng thứ Hai", modified: .now)
        #expect(NotesStore.matches(note, query: "hop SANG"))
        #expect(NotesStore.matches(note, query: "  "))
        #expect(!NotesStore.matches(note, query: "chiều"))
    }

    @Test func pinnedComeFirstAndDeleteForgetsMarks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = NotesStore(folder: folder)
        let old = try store.create("cũ")
        _ = try store.create("mới")
        try store.save("cũ sửa", to: old)
        try store.save("mới sửa", to: store.notes.first { $0.title == "mới" }!)
        store.togglePin(old)
        #expect(store.notes.first?.id == old.id)
        store.togglePrivate(old)
        #expect(store.isPrivate(old))
        store.delete(old)
        #expect(!store.pinned.contains(old.id) && !store.privateIDs.contains(old.id))
    }
}

struct NewToolsTests {
    @Test func timerFormat() {
        #expect(TimerTool.format(65) == "1:05")
        #expect(TimerTool.format(3723) == "1:02:03")
        #expect(TimerTool.format(5.37, hundredths: true) == "0:05.37")
    }

    @Test func powerAlerts() {
        typealias P = SystemAlerts.Power
        #expect(SystemAlerts.alert(from: P(onCharger: false, percent: 50), to: P(onCharger: true, percent: 50))?.badge == "Cắm sạc")
        #expect(SystemAlerts.alert(from: P(onCharger: true, percent: 50), to: P(onCharger: false, percent: 50))?.text == "Đã rút sạc · 50%")
        #expect(SystemAlerts.alert(from: P(onCharger: false, percent: 21), to: P(onCharger: false, percent: 20))?.text == "Pin còn 20%")
        #expect(SystemAlerts.alert(from: P(onCharger: false, percent: 11), to: P(onCharger: false, percent: 10))?.symbol == "battery.0")
        #expect(SystemAlerts.alert(from: P(onCharger: false, percent: 20), to: P(onCharger: false, percent: 19)) == nil)
        #expect(SystemAlerts.alert(from: P(onCharger: true, percent: 21), to: P(onCharger: true, percent: 20)) == nil)
    }

}

struct ShelfFileActionsTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func renameMovesTheFileAndRefusesClashes() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.txt"), b = dir.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: a)
        try Data("b".utf8).write(to: b)
        let store = ShelfStore()
        let renamed = try store.rename(.init(url: a), to: "c.txt")
        #expect(FileManager.default.fileExists(atPath: renamed.path) && !FileManager.default.fileExists(atPath: a.path))
        #expect(throws: (any Error).self) { try store.rename(.init(url: renamed), to: "b.txt") }
        #expect(throws: (any Error).self) { try store.rename(.init(url: renamed), to: "x/y") }
    }

    @Test func mergeKeepsEveryPageInOrder() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        func pdf(_ name: String, pages: Int) throws -> URL {
            let document = PDFDocument()
            for i in 0..<pages { document.insert(PDFPage(image: NSImage(size: NSSize(width: 10 + i, height: 10), flipped: false) { _ in true })!, at: i) }
            let url = dir.appendingPathComponent(name)
            #expect(document.write(to: url))
            return url
        }
        let target = dir.appendingPathComponent("out.pdf")
        try ShelfStore.mergePDFs([try pdf("one.pdf", pages: 2), try pdf("two.pdf", pages: 3)], into: target)
        #expect(PDFDocument(url: target)?.pageCount == 5)
    }
}

struct AntigravityUsageTests {
    @Test func findsHubServerInProcessList() {
        let ps = "/usr/bin/login\n/x/agy --hub --hub-port=53123 --app_data_dir=antigravity --csrf_token=abc-123 --foo\n"
        #expect(AntigravityUsageClient.server(in: ps)?.port == 53123)
        #expect(AntigravityUsageClient.server(in: ps)?.token == "abc-123")
        #expect(AntigravityUsageClient.server(in: "/x/agy --print hi") == nil)
    }

    @Test func parsesModelQuotas() throws {
        let json = """
        {"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[
          {"label":"Gemini 3.8 Flash","quotaInfo":{"remainingFraction":0.75,"resetTime":"2026-11-17T12:00:00Z"}},
          {"label":"Claude Opus 4.6","quotaInfo":{"resetTime":"2026-11-17T12:00:00.123Z"}},
          {"label":"Gemini 3.8 Flash","quotaInfo":{"remainingFraction":0.1}},
          {"label":"No quota"}]}},
         "planInfo":{"planName":"Pro"}}
        """
        let snapshot = try AntigravityUsageClient.parse(Data(json.utf8))
        #expect(snapshot.plan == "Pro")
        #expect(snapshot.windows.map(\.title) == ["Gemini 3.8 Flash", "Claude Opus 4.6"])
        #expect(abs(snapshot.windows[0].used - 0.25) < 1e-9)
        #expect(snapshot.windows[1].used == 1)
        #expect(snapshot.windows.allSatisfy { $0.resetsAt != nil })
    }
}
