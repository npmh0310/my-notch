import AppKit
import Defaults
import Observation

extension Defaults.Keys {
    /// File names of pinned and private notes. ("notesHidden" is what private notes were first called.)
    static let notesPinned = Key<[String]>("notesPinned", default: [])
    static let notesPrivate = Key<[String]>("notesHidden", default: [])
}

/// Quick notes: one Markdown file each in ~/Documents/MyNotch Notes, so any editor (VS Code,
/// Obsidian) reads them too. A note can be sent on to Apple Notes to have it on the phone.
@Observable
final class NotesStore {
    struct Note: Identifiable, Hashable {
        let url: URL
        var title: String
        /// The whole text, for search; notes are small.
        var text: String
        var modified: Date
        /// The file name: unique in the folder, and stable when the path is spelled
        /// differently (/var vs /private/var).
        var id: String { url.lastPathComponent }
    }

    let folder: URL
    private(set) var notes: [Note] = []
    private(set) var pinned = Set(Defaults[.notesPinned])
    /// Locked behind Touch ID in the list: blurred, left out of search.
    private(set) var privateIDs = Set(Defaults[.notesPrivate])

    init(folder: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MyNotch Notes", isDirectory: true)) {
        self.folder = folder
    }

    /// Newest edited first. Cheap enough to run every time the tab shows.
    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                 options: [.skipsHiddenFiles])) ?? []
        notes = urls.filter { $0.pathExtension == "md" }
            .map { url in
                let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                return Note(url: url, title: Self.title(of: text), text: text,
                            modified: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
            }
        sort()
    }

    /// Pinned first, then newest edited.
    private func sort() {
        notes.sort { a, b in
            let (pa, pb) = (pinned.contains(a.id), pinned.contains(b.id))
            return pa != pb ? pa : a.modified > b.modified
        }
    }

    func isPinned(_ note: Note) -> Bool { pinned.contains(note.id) }
    func isPrivate(_ note: Note) -> Bool { privateIDs.contains(note.id) }

    func togglePin(_ note: Note) {
        if pinned.remove(note.id) == nil { pinned.insert(note.id) }
        Defaults[.notesPinned] = Array(pinned)
        sort()
    }

    func togglePrivate(_ note: Note) {
        if privateIDs.remove(note.id) == nil { privateIDs.insert(note.id) }
        Defaults[.notesPrivate] = Array(privateIDs)
    }

    /// Title or text contains the query, ignoring case and accents ("hop" finds "Họp").
    nonisolated static func matches(_ note: Note, query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return note.text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    func text(of note: Note) -> String {
        (try? String(contentsOf: note.url, encoding: .utf8)) ?? ""
    }

    /// A new file named by the time, so names never clash and sort by creation.
    @discardableResult
    func create(_ text: String = "") throws -> Note {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let url = ShelfStore.uniqueURL(formatter.string(from: Date()), ext: "md", in: folder)
        try text.write(to: url, atomically: true, encoding: .utf8)
        reload()
        return notes.first { $0.id == url.lastPathComponent } ?? Note(url: url, title: Self.title(of: text), text: text, modified: Date())
    }

    func save(_ text: String, to note: Note) throws {
        try text.write(to: note.url, atomically: true, encoding: .utf8)
        if let i = notes.firstIndex(where: { $0.id == note.id }) {
            notes[i].title = Self.title(of: text)
            notes[i].text = text
            notes[i].modified = Date()
            sort()
        }
    }

    // MARK: - Images

    /// Saves the image as PNG in assets/ beside the notes and returns the Markdown that shows it,
    /// so VS Code / Obsidian render it too. No spaces in the name: Markdown links break on them.
    func attach(_ image: NSImage) throws -> String {
        guard let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            throw EditorError.message("Không mã hoá được ảnh thành PNG.")
        }
        let assets = folder.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let url = ShelfStore.uniqueURL(formatter.string(from: Date()), ext: "png", in: assets)
        try png.write(to: url, options: .atomic)
        return "![](assets/\(url.lastPathComponent))"
    }

    /// Image files a note links to with ![…](assets/…), in order, that still exist.
    func images(in text: String) -> [URL] {
        Self.imagePaths(in: text).map { folder.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    nonisolated static func imagePaths(in text: String) -> [String] {
        text.matches(of: /!\[[^\]]*\]\((assets\/[^)\s]+)\)/).map { String($0.output.1) }
    }

    /// To the Trash, so a wrong click can be undone in Finder.
    func delete(_ note: Note) {
        try? FileManager.default.trashItem(at: note.url, resultingItemURL: nil)
        notes.removeAll { $0.id == note.id }
        if pinned.remove(note.id) != nil { Defaults[.notesPinned] = Array(pinned) }
        if privateIDs.remove(note.id) != nil { Defaults[.notesPrivate] = Array(privateIDs) }
    }

    /// The first line with text, without Markdown heading marks.
    nonisolated static func title(of text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        let title = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? "Ghi chú trống" : String(title.prefix(80))
    }

    // MARK: - Apple Notes

    /// Adds the note to a "MyNotch" folder in Notes (made if missing). Returns an error message, or nil.
    func sendToAppleNotes(_ text: String) -> String? {
        let script = """
        tell application "Notes"
            set acc to default account
            if not (exists folder "MyNotch" of acc) then make new folder at acc with properties {name:"MyNotch"}
            make new note at folder "MyNotch" of acc with properties {body:\(TerminalLauncher.appleScriptString(Self.appleNotesBody(text)))}
        end tell
        """
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        guard let error else { return nil }
        // -1743: not allowed to control Notes.
        if (error[NSAppleScript.errorNumber] as? Int) == -1743 {
            return "Cho phép MyNotch điều khiển Notes trong Cài đặt hệ thống → Quyền riêng tư → Tự động hoá"
        }
        return (error[NSAppleScript.errorMessage] as? String) ?? "Không gửi được sang Notes"
    }

    /// Notes takes HTML; its first line becomes the title there.
    nonisolated static func appleNotesBody(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "<div>\($0.isEmpty ? "<br>" : String($0))</div>" }
            .joined()
    }
}
