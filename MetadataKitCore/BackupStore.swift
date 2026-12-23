import Foundation

/// How to put one file back the way it was before a batch.
public struct BackupEntry: Codable, Hashable, Sendable {
    /// Where the file was before the batch.
    public var originalPath: String
    /// Where it is after the batch (differs after a rename).
    public var currentPath: String
    /// The copy of the original inside the batch folder, if the file's contents changed.
    public var backupFile: String?
    public var sidecarOriginalPath: String?
    public var sidecarCurrentPath: String?
    public var sidecarBackupFile: String?
    public var originalCreated: Date?
    public var originalModified: Date?

    public init(originalPath: String, currentPath: String) {
        self.originalPath = originalPath
        self.currentPath = currentPath
    }
}

/// One applied batch, as History lists it.
public struct ChangeBatch: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var date: Date
    public var title: String
    public var entries: [BackupEntry]
    public var failedCount: Int
    public var undoneAt: Date?
    /// "app" or "cli".
    public var origin: String

    public init(id: UUID = UUID(), date: Date = Date(), title: String, entries: [BackupEntry] = [], failedCount: Int = 0,
                origin: String = "app") {
        self.id = id
        self.date = date
        self.title = title
        self.entries = entries
        self.failedCount = failedCount
        self.origin = origin
    }

    public var fileCount: Int { entries.count }
    public var isUndone: Bool { undoneAt != nil }
    public var canUndo: Bool { !isUndone && !entries.isEmpty }
}

public struct UndoReport: Sendable {
    public var restored: [URL] = []
    public var failures: [(path: String, reason: String)] = []
}

/// Keeps originals and the History list in ~/Library/Application Support/Metadata Kit/History.
/// The app and the command-line tool share it.
public final class BackupStore: @unchecked Sendable {
    public let root: URL
    private let fm = FileManager.default
    private let lock = NSLock()

    public static var defaultRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("Metadata Kit/History", isDirectory: true)
    }

    public init(root: URL = BackupStore.defaultRoot) {
        self.root = root
    }

    func folder(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func manifest(for id: UUID) -> URL { folder(for: id).appendingPathComponent("batch.json") }

    /// Creates the batch folder and returns where to put copies.
    public func prepare(_ batch: ChangeBatch) throws -> URL {
        let dir = folder(for: batch.id).appendingPathComponent("files", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Copies `url` into the batch (APFS clones it when both are on the same volume) and returns the copy's
    /// name inside the batch folder.
    public func backUp(_ url: URL, into batchID: UUID, index: Int) throws -> String {
        let name = "\(index)-\(url.lastPathComponent)"
        let destination = folder(for: batchID).appendingPathComponent("files/\(name)")
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.copyItem(at: url, to: destination)
        return name
    }

    func backupURL(_ name: String, in batchID: UUID) -> URL { folder(for: batchID).appendingPathComponent("files/\(name)") }

    /// Puts the backed-up contents back if a failed write left `url` different.
    func restoreIfChanged(_ url: URL, from name: String, in batchID: UUID) throws {
        let backup = backupURL(name, in: batchID)
        guard !fm.contentsEqual(atPath: url.path, andPath: backup.path) else { return }
        try restore(path: url.path, current: url.path, backup: backup)
    }

    public func save(_ batch: ChangeBatch) throws {
        lock.lock(); defer { lock.unlock() }
        try fm.createDirectory(at: folder(for: batch.id), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(batch).write(to: manifest(for: batch.id), options: .atomic)
    }

    /// Every batch, newest first.
    public func batches() -> [ChangeBatch] {
        lock.lock(); defer { lock.unlock() }
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("batch.json")) else { return nil }
            return try? decoder.decode(ChangeBatch.self, from: data)
        }.sorted { $0.date > $1.date }
    }

    public func batch(id: UUID) -> ChangeBatch? { batches().first { $0.id == id } }

    /// Puts every file of `batch` back as it was before the batch: contents, name and Finder dates.
    @discardableResult
    public func undo(_ batch: ChangeBatch) -> UndoReport {
        var report = UndoReport()
        let filesDir = folder(for: batch.id).appendingPathComponent("files", isDirectory: true)
        for entry in batch.entries {
            do {
                try restore(path: entry.originalPath, current: entry.currentPath,
                            backup: entry.backupFile.map { filesDir.appendingPathComponent($0) })
                if let original = entry.sidecarOriginalPath, let current = entry.sidecarCurrentPath {
                    try restore(path: original, current: current,
                                backup: entry.sidecarBackupFile.map { filesDir.appendingPathComponent($0) })
                }
                var values = URLResourceValues()
                values.creationDate = entry.originalCreated
                values.contentModificationDate = entry.originalModified
                var url = URL(fileURLWithPath: entry.originalPath)
                try url.setResourceValues(values)
                report.restored.append(url)
            } catch {
                report.failures.append((entry.originalPath, error.localizedDescription))
            }
        }
        var updated = batch
        updated.undoneAt = Date()
        try? save(updated)
        return report
    }

    private func restore(path: String, current: String, backup: URL?) throws {
        let originalURL = URL(fileURLWithPath: path)
        let currentURL = URL(fileURLWithPath: current)
        if let backup {
            guard fm.fileExists(atPath: backup.path) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "The backup copy is missing."])
            }
            // Copy next to the destination first, then swap it in, so a failed copy never loses the file.
            let staging = originalURL.deletingLastPathComponent()
                .appendingPathComponent(".metadatakit-restore-\(UUID().uuidString)-\(originalURL.lastPathComponent)")
            try fm.copyItem(at: backup, to: staging)
            if fm.fileExists(atPath: originalURL.path) {
                _ = try fm.replaceItemAt(originalURL, withItemAt: staging)
            } else {
                try fm.moveItem(at: staging, to: originalURL)
            }
            if current != path, fm.fileExists(atPath: currentURL.path) { try fm.removeItem(at: currentURL) }
        } else if current != path {
            guard !fm.fileExists(atPath: originalURL.path) else {
                throw CocoaError(.fileWriteFileExists, userInfo: [
                    NSLocalizedDescriptionKey: "Another file now has the original name \(originalURL.lastPathComponent).",
                ])
            }
            try fm.moveItem(at: currentURL, to: originalURL)
        }
    }

    /// Deletes batches older than `days` (and their copies).
    @discardableResult
    public func prune(olderThan days: Int, now: Date = Date()) -> Int {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        var removed = 0
        for batch in batches() where batch.date < cutoff {
            if (try? fm.removeItem(at: folder(for: batch.id))) != nil { removed += 1 }
        }
        return removed
    }

    public func delete(_ batch: ChangeBatch) throws {
        try fm.removeItem(at: folder(for: batch.id))
    }

    public func deleteAll() throws {
        if fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) }
    }

    /// Bytes used by every backup copy.
    public func totalSize() -> Int64 {
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
    }
}
