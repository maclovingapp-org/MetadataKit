import Foundation
import Testing
@testable import MetadataKitCore

/// Backups and undo on real files, without ExifTool: file-system dates, renames and restored copies.
@Suite("Backups and undo", .serialized)
struct BackupStoreTests {
    let dir: URL
    let store: BackupStore

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mk-backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = BackupStore(root: dir.appendingPathComponent("History"))
    }

    func makeFile(_ name: String, contents: String = "original") throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    @Test func nothingChangesWhenTheBackupFolderCannotBeMade() async throws {
        let url = try makeFile("photo.jpg")
        let renamed = try makeFile("rename-me.jpg")
        // A file sits where the History folder has to go.
        try Data().write(to: store.root)
        let taken = MetaDate(year: 2024, month: 3, day: 14, hour: 10, minute: 0, second: 0)
        func media(_ url: URL) -> MediaFile {
            MediaFile(url: url, kind: .photo, dates: [.dateTaken: taken], fileCreated: Date(timeIntervalSince1970: 0),
                      fileModified: Date(timeIntervalSince1970: 0))
        }
        let files = [url: media(url), renamed: media(renamed)]
        let before = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        let options = WriteOptions(fields: [.dateTaken, .fileModified], zoneIdentifier: "UTC")
        var plan = ChangePlanner.plan(Array(files.values), action: .shift(DateShift(hours: 1)), options: options)
        let index = try #require(plan.firstIndex { $0.url == renamed })
        plan[index].newName = "renamed.jpg"
        let session = ExifToolSession(exiftoolURL: dir.appendingPathComponent("no-exiftool-needed"))
        let report = await MetadataWriter(session: session, store: store)
            .apply(plan, files: files, action: .shift(DateShift(hours: 1)), options: options)
        #expect(report.failures.count == 2)
        #expect(report.failures.allSatisfy { $0.reason.hasPrefix("Nothing was changed") })
        #expect(report.changed.isEmpty && report.renamed.isEmpty && report.batch == nil)
        #expect(FileManager.default.fileExists(atPath: renamed.path))
        #expect(try Data(contentsOf: url) == Data("original".utf8))
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date == before)
    }

    @Test func aDamagedFileIsPutBackFromItsBackup() throws {
        let url = try makeFile("damaged.jpg")
        let batch = ChangeBatch(title: "Test")
        _ = try store.prepare(batch)
        let name = try store.backUp(url, into: batch.id, index: 0)
        try Data("orig".utf8).write(to: url)
        try store.restoreIfChanged(url, from: name, in: batch.id)
        #expect(try Data(contentsOf: url) == Data("original".utf8))
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(!names.contains { $0.hasPrefix(".metadatakit-restore") })
    }

    @Test func restoresContentsNameAndDates() throws {
        let url = try makeFile("a.jpg")
        let originalCreated = Date(timeIntervalSince1970: 1_000_000_000)
        var values = URLResourceValues()
        values.creationDate = originalCreated
        var target = url
        try target.setResourceValues(values)

        var batch = ChangeBatch(title: "Test")
        _ = try store.prepare(batch)
        var entry = BackupEntry(originalPath: url.path, currentPath: url.path)
        entry.backupFile = try store.backUp(url, into: batch.id, index: 0)
        entry.originalCreated = originalCreated
        batch.entries = [entry]
        try store.save(batch)

        try Data("changed".utf8).write(to: url)
        let report = store.undo(batch)
        #expect(report.failures.isEmpty)
        #expect(try String(contentsOf: url, encoding: .utf8) == "original")
        #expect(try url.resourceValues(forKeys: [.creationDateKey]).creationDate == originalCreated)
        #expect(store.batch(id: batch.id)?.isUndone == true)
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func undoesRenames() throws {
        let url = try makeFile("old.jpg")
        let renamed = dir.appendingPathComponent("new.jpg")
        try FileManager.default.moveItem(at: url, to: renamed)
        var batch = ChangeBatch(title: "Rename")
        batch.entries = [BackupEntry(originalPath: url.path, currentPath: renamed.path)]
        try store.save(batch)
        let report = store.undo(batch)
        #expect(report.failures.isEmpty)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: renamed.path))
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func refusesToOverwriteAFileThatTookTheOldName() throws {
        let url = try makeFile("old.jpg")
        let renamed = dir.appendingPathComponent("new.jpg")
        try FileManager.default.moveItem(at: url, to: renamed)
        _ = try makeFile("old.jpg", contents: "someone else")
        let batch = ChangeBatch(title: "Rename", entries: [BackupEntry(originalPath: url.path, currentPath: renamed.path)])
        let report = store.undo(batch)
        #expect(report.failures.count == 1)
        #expect(try String(contentsOf: url, encoding: .utf8) == "someone else")
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func listsAndPrunesBatches() throws {
        let old = ChangeBatch(date: Date(timeIntervalSinceNow: -40 * 86_400), title: "Old")
        let recent = ChangeBatch(title: "Recent")
        try store.save(old)
        try store.save(recent)
        #expect(store.batches().map(\.title) == ["Recent", "Old"])
        #expect(store.prune(olderThan: 30) == 1)
        #expect(store.batches().map(\.title) == ["Recent"])
        try store.deleteAll()
        #expect(store.batches().isEmpty)
        try? FileManager.default.removeItem(at: dir)
    }
}

@Suite("Scanning")
struct ScannerTests {
    @Test func scansFoldersWithAndWithoutSubfolders() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("mk-scan-\(UUID().uuidString)")
        try fm.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        for name in ["b.jpg", "a.HEIC", "notes.txt", "a.xmp", ".hidden.jpg", "sub/c.mov", "sub/d.CR3"] {
            try Data().write(to: dir.appendingPathComponent(name))
        }
        let top = FileScanner.scan([dir], recursive: false).map(\.lastPathComponent)
        #expect(top == ["a.HEIC", "b.jpg"])
        let all = FileScanner.scan([dir], recursive: true).map(\.lastPathComponent)
        #expect(Set(all) == ["a.HEIC", "b.jpg", "c.mov", "d.CR3"])
        #expect(FileScanner.containsFolder([dir]))
        #expect(!FileScanner.containsFolder([dir.appendingPathComponent("b.jpg")]))
        // A file given twice is listed once.
        #expect(FileScanner.scan([dir.appendingPathComponent("b.jpg"), dir], recursive: false).count == 2)
    }
}
