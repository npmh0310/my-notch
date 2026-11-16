import AppKit

/// What a copied piece of text is (link, colour, code…) and its accent-free search form. Pure functions, tested.
nonisolated enum ClipText {
    enum Kind: String, CaseIterable {
        case text, link, color, code, image

        var title: String {
            switch self {
            case .text: "Chữ"
            case .link: "Link"
            case .color: "Màu"
            case .code: "Code"
            case .image: "Ảnh"
            }
        }

        var symbol: String {
            switch self {
            case .text: "text.alignleft"
            case .link: "link"
            case .color: "paintpalette"
            case .code: "chevron.left.forwardslash.chevron.right"
            case .image: "photo"
            }
        }
    }

    static func kind(of text: String) -> Kind {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if color(trimmed) != nil { return .color }
        if !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed),
           ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil { return .link }
        if looksLikeCode(trimmed) { return .code }
        return .text
    }

    /// Several lines with braces, semicolons, arrows or indentation; or a JSON document.
    static func looksLikeCode(_ text: String) -> Bool {
        if prettyJSON(text) != nil { return true }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count >= 2 else { return false }
        let markers = ["{", "}", ";", "=>", "->", "()", "func ", "const ", "let ", "def ", "import ", "</", "return "]
        let hits = markers.filter { text.contains($0) }.count
        let indented = lines.filter { $0.hasPrefix("  ") || $0.hasPrefix("\t") }.count
        return hits >= 2 || (hits >= 1 && indented >= 1)
    }

    // MARK: - Colour

    /// "#ff8800", "#f80", "#ff8800cc", "rgb(255, 136, 0)": the colour, else nil.
    static func color(_ text: String) -> NSColor? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("#") {
            var hex = String(value.dropFirst())
            guard [3, 6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit) else { return nil }
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard let number = UInt64(hex, radix: 16) else { return nil }
            let hasAlpha = hex.count == 8
            let r = Double((number >> (hasAlpha ? 24 : 16)) & 0xff) / 255
            let g = Double((number >> (hasAlpha ? 16 : 8)) & 0xff) / 255
            let b = Double((number >> (hasAlpha ? 8 : 0)) & 0xff) / 255
            let a = hasAlpha ? Double(number & 0xff) / 255 : 1
            return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
        }
        if value.hasPrefix("rgb"), let open = value.firstIndex(of: "("), value.hasSuffix(")") {
            let parts = value[value.index(after: open)..<value.index(before: value.endIndex)]
                .split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count >= 3, parts.allSatisfy({ $0 != nil }) else { return nil }
            let numbers = parts.compactMap { $0 }
            guard numbers.prefix(3).allSatisfy({ (0...255).contains($0) }) else { return nil }
            return NSColor(srgbRed: numbers[0] / 255, green: numbers[1] / 255, blue: numbers[2] / 255,
                           alpha: numbers.count > 3 ? numbers[3] : 1)
        }
        return nil
    }

    /// "#FF8800" · "rgb(255, 136, 0)".
    static func colorFormats(_ color: NSColor) -> [String] {
        guard let c = color.usingColorSpace(.sRGB) else { return [] }
        let r = Int((c.redComponent * 255).rounded()), g = Int((c.greenComponent * 255).rounded()), b = Int((c.blueComponent * 255).rounded())
        return [String(format: "#%02X%02X%02X", r, g, b), "rgb(\(r), \(g), \(b))"]
    }

    /// The text as a JSON document, pretty-printed; nil when it isn't one. Used to spot code.
    static func prettyJSON(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.first == "{" || trimmed.first == "[", let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(decoding: pretty, as: UTF8.self)
    }

    // MARK: - Search

    static func removeDiacritics(_ text: String) -> String {
        text.folding(options: .diacriticInsensitive, locale: Locale(identifier: "vi"))
            .replacingOccurrences(of: "đ", with: "d").replacingOccurrences(of: "Đ", with: "D")
    }

    /// Accent- and case-insensitive form for searching ("Dự án" matches "du an").
    static func searchKey(_ text: String) -> String { removeDiacritics(text).lowercased() }
}
