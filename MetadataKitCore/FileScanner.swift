import Foundation

/// Turns dropped files and folders into the list of supported photos and videos.
public enum FileScanner {
    /// Supported files among `urls`; folders are searched, with subfolders when `recursive`. Hidden files,
    /// packages (such as a Photos library) and XMP sidecars are skipped. Order: as given, folder contents by name.
    public static func scan(_ urls: [URL], recursive: Bool) -> [URL] {
        let fm = FileManager.default
        var seen = Set<String>()
        var result: [URL] = []
        func add(_ url: URL) {
            let key = url.standardizedFileURL.path
            guard MediaKind.isSupported(url), !seen.contains(key) else { return }
            seen.insert(key)
            result.append(url.standardizedFileURL)
        }
        for url in urls {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            guard isDirectory.boolValue else { add(url); continue }
            if (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true { continue }
            var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
            if !recursive { options.insert(.skipsSubdirectoryDescendants) }
            guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                                 options: options) else { continue }
            var found: [URL] = []
            for case let file as URL in enumerator {
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { found.append(file) }
            }
            found.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            found.forEach(add)
        }
        return result
    }

    /// Whether any of `urls` is a folder (the app asks about subfolders only then).
    public static func containsFolder(_ urls: [URL]) -> Bool {
        urls.contains { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }
}

/// A saved change people use often, such as "Camera clock +1 hour".
public struct Preset: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var action: ChangeAction
    public var fields: Set<DateField>

    public init(id: UUID = UUID(), name: String, action: ChangeAction, fields: Set<DateField>) {
        self.id = id
        self.name = name
        self.action = action
        self.fields = fields
    }
}

/// Presets saved in the shared defaults, so the command-line tool can use them too.
public enum PresetStore {
    public static let key = "presets"
    public static let suiteName = "com.macloving.metadatakit"

    public static var defaults: UserDefaults { UserDefaults(suiteName: suiteName) ?? .standard }

    public static func load(from defaults: UserDefaults = PresetStore.defaults) -> [Preset] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Preset].self, from: data)) ?? []
    }

    public static func save(_ presets: [Preset], to defaults: UserDefaults = PresetStore.defaults) {
        if let data = try? JSONEncoder().encode(presets) { defaults.set(data, forKey: key) }
    }
}
