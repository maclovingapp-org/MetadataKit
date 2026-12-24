import Foundation

/// Builds file names from a pattern such as "{yyyy}-{MM}-{dd} {HH}.{mm}.{ss}". The extension is always kept.
///
/// Tokens: {yyyy} {yy} {MM} {MMM} {dd} {HH} {mm} {ss} for the date, {name} for the current name without its
/// extension, {camera} for the camera model, and {#} for a counter ({###} pads it to three digits).
public enum RenamePattern {
    public static let defaultPattern = "{yyyy}-{MM}-{dd} {HH}.{mm}.{ss}"

    public struct Token: Identifiable, Sendable {
        public var token: String
        public var title: String
        public var id: String { token }
    }

    public static let tokens: [Token] = [
        Token(token: "{yyyy}", title: "Year"),
        Token(token: "{MM}", title: "Month"),
        Token(token: "{MMM}", title: "Month Name"),
        Token(token: "{dd}", title: "Day"),
        Token(token: "{HH}", title: "Hour"),
        Token(token: "{mm}", title: "Minute"),
        Token(token: "{ss}", title: "Second"),
        Token(token: "{name}", title: "Original Name"),
        Token(token: "{camera}", title: "Camera"),
        Token(token: "{###}", title: "Counter"),
    ]

    /// The base name (no extension) for one file. `index` is zero-based.
    public static func render(_ pattern: String, date: MetaDate?, originalName: String, camera: String?, index: Int) -> String {
        let base = (originalName as NSString).deletingPathExtension
        var result = ""
        var i = pattern.startIndex
        while i < pattern.endIndex {
            if pattern[i] == "{", let close = pattern[i...].firstIndex(of: "}") {
                let token = String(pattern[pattern.index(after: i)..<close])
                result += value(for: token, date: date, base: base, camera: camera, index: index) ?? "{\(token)}"
                i = pattern.index(after: close)
            } else {
                result.append(pattern[i])
                i = pattern.index(after: i)
            }
        }
        return sanitize(result)
    }

    /// Whether the pattern needs a date (so files without one can't be renamed with it).
    public static func usesDate(_ pattern: String) -> Bool {
        ["{yyyy}", "{yy}", "{MM}", "{MMM}", "{dd}", "{HH}", "{mm}", "{ss}"].contains { pattern.contains($0) }
    }

    private static func value(for token: String, date: MetaDate?, base: String, camera: String?, index: Int) -> String? {
        if !token.isEmpty, token.allSatisfy({ $0 == "#" }) {
            return String(format: "%0\(token.count)d", index + 1)
        }
        switch token {
        case "name": return base
        case "camera": return camera ?? "Unknown Camera"
        default: break
        }
        guard let date else { return nil }
        switch token {
        case "yyyy": return String(format: "%04d", date.year)
        case "yy": return String(format: "%02d", date.year % 100)
        case "MM": return String(format: "%02d", date.month)
        case "MMM":
            let symbols = monthNames
            return symbols.indices.contains(date.month - 1) ? symbols[date.month - 1] : String(date.month)
        case "dd": return String(format: "%02d", date.day)
        case "HH": return String(format: "%02d", date.hour)
        case "mm": return String(format: "%02d", date.minute)
        case "ss": return String(format: "%02d", date.second)
        default: return nil
        }
    }

    private static let monthNames = DateFormatter().shortMonthSymbols ?? []

    /// Removes characters Finder or the file system won't accept.
    static func sanitize(_ name: String) -> String {
        var cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        cleaned = String(cleaned.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init))
        // Names can have 255 bytes; this leaves room for a number and the extension.
        while cleaned.utf8.count > 200 { cleaned.removeLast() }
        return cleaned.isEmpty ? "Untitled" : cleaned
    }

    /// "name.ext", "name (2).ext", … the first one not in `taken` (compared case-insensitively, as APFS does).
    public static func uniqueName(base: String, ext: String, taken: Set<String>) -> String {
        func make(_ suffix: String) -> String { ext.isEmpty ? base + suffix : "\(base)\(suffix).\(ext)" }
        var candidate = make("")
        var n = 2
        while taken.contains(candidate.lowercased()) {
            candidate = make(" (\(n))")
            n += 1
        }
        return candidate
    }
}
