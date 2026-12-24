import Foundation

/// The outcome of applying a batch.
public struct WriteReport: Sendable {
    public var batch: ChangeBatch?
    /// Files that changed, at their new location.
    public var changed: [URL] = []
    /// Old URL → new URL, for renamed files.
    public var renamed: [URL: URL] = [:]
    public var failures: [(url: URL, reason: String)] = []
    public var warnings: [(url: URL, message: String)] = []
}

/// Applies planned changes: backs up originals, writes metadata with ExifTool, sets Finder dates, renames.
public struct MetadataWriter: Sendable {
    public let session: ExifToolSession
    public let store: BackupStore

    public init(session: ExifToolSession, store: BackupStore) {
        self.session = session
        self.store = store
    }

    public func apply(_ changes: [PlannedChange], files: [URL: MediaFile], action: ChangeAction, options: WriteOptions,
                      origin: String = "app", progress: (@Sendable (Int, Int) -> Void)? = nil) async -> WriteReport {
        let work = changes.filter { $0.problem == nil && !$0.isEmpty }
        var report = WriteReport()
        var batch = ChangeBatch(title: action.summary, origin: origin)
        var journal: BackupStore.Journal?
        if options.keepBackups {
            do {
                _ = try store.prepare(batch)
                journal = try store.startJournal(batch)
            } catch {
                // Backups are on, so a file that can't be backed up is never changed.
                let reason = "Nothing was changed, because the backup folder couldn't be created: \(error.localizedDescription)"
                report.failures = work.map { ($0.url, reason) }
                return report
            }
        }
        let canBackUp = options.keepBackups
        // Keeps macOS from slowing down or ending the app while files are half done.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .suddenTerminationDisabled], reason: "Changing files")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        var entries: [BackupEntry] = []
        var renames: [(PlannedChange, MediaFile)] = []

        for (index, change) in work.enumerated() {
            progress?(index, work.count)
            guard let file = files[change.url] else { continue }
            if change.newName != nil {
                renames.append((change, file))
                continue
            }
            do {
                let entry = try await applyContent(change, file: file, options: options, batchID: batch.id,
                                                   index: index, journal: journal, report: &report)
                if canBackUp || entry.backupFile == nil && !needsContentWrite(change) {
                    entries.append(entry)
                }
                report.changed.append(file.url)
            } catch {
                report.failures.append((file.url, error.localizedDescription))
            }
        }

        if !renames.isEmpty {
            let renameEntries = performRenames(renames, journal: journal, report: &report)
            entries += renameEntries
        }
        progress?(work.count, work.count)

        batch.entries = entries
        batch.failedCount = report.failures.count
        if !report.changed.isEmpty || !report.renamed.isEmpty {
            do {
                try store.save(batch)
                report.batch = batch
                journal = nil
            } catch {
                let url = report.changed.first ?? report.renamed.values.first ?? store.root
                report.warnings.append((url, "This change couldn't be added to History, so it can't be undone there. The originals are in \(store.folder(for: batch.id).path)."))
            }
        } else {
            try? store.delete(batch)
        }
        return report
    }

    func needsContentWrite(_ change: PlannedChange) -> Bool {
        change.location != nil || change.dates.keys.contains { !$0.isFileSystem }
    }

    // MARK: - Contents and Finder dates

    private func applyContent(_ change: PlannedChange, file: MediaFile, options: WriteOptions, batchID: UUID, index: Int,
                              journal: BackupStore.Journal?, report: inout WriteReport) async throws -> BackupEntry {
        let url = file.url
        let before = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        var entry = BackupEntry(originalPath: url.path, currentPath: url.path)
        entry.originalCreated = before?.creationDate
        entry.originalModified = before?.contentModificationDate

        if needsContentWrite(change) {
            let sidecar = options.updateSidecars ? file.sidecar : nil
            if journal != nil {
                entry.backupFile = try store.backUp(url, into: batchID, index: index)
                if let sidecar {
                    entry.sidecarOriginalPath = sidecar.path
                    entry.sidecarCurrentPath = sidecar.path
                    entry.sidecarBackupFile = try store.backUp(sidecar, into: batchID, index: index)
                }
                try journal?.add(entry)
            }
            let output: ExifToolOutput
            do {
                output = try await session.execute(MetadataWriter.arguments(for: change, file: file, options: options))
                if let failure = MetadataWriter.failure(in: output) {
                    throw WriteError(message: failure)
                }
            } catch {
                // ExifTool writes into the file itself, so a write that stops part-way can damage it.
                if let name = entry.backupFile {
                    do {
                        try store.restoreIfChanged(url, from: name, in: batchID)
                    } catch let restoreError {
                        throw WriteError(message: "\(error.localizedDescription) The original couldn't be put back (\(restoreError.localizedDescription)); it is at \(store.backupURL(name, in: batchID).path).")
                    }
                }
                throw error
            }
            for warning in output.warnings where !warning.contains("[minor]") {
                report.warnings.append((url, MetadataWriter.clean(warning)))
            }
            if let sidecar {
                let args = MetadataWriter.sidecarArguments(for: change, sidecar: sidecar)
                if args.count > MetadataWriter.commonWriteArguments.count + 1 {
                    // The photo itself has changed by now, so a problem here must not hide that from History.
                    var problem: String?
                    do { problem = MetadataWriter.failure(in: try await session.execute(args)) } catch { problem = error.localizedDescription }
                    if let problem {
                        if let name = entry.sidecarBackupFile { try? store.restoreIfChanged(sidecar, from: name, in: batchID) }
                        report.warnings.append((url, "Sidecar not updated: \(problem)"))
                    }
                }
            }
        } else {
            try journal?.add(entry)
        }

        // Finder dates: the planned value, or the original one again (writing can touch them).
        var values = URLResourceValues()
        values.creationDate = change.dates[.fileCreated].map { $0.instant(fallbackZone: options.zone) } ?? entry.originalCreated
        values.contentModificationDate = change.dates[.fileModified].map { $0.instant(fallbackZone: options.zone) }
            ?? entry.originalModified
        var target = url
        do { try target.setResourceValues(values) } catch {
            guard needsContentWrite(change) else { throw error }
            report.warnings.append((url, "Finder dates not set: \(error.localizedDescription)"))
        }
        return entry
    }

    struct WriteError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    static func clean(_ line: String) -> String {
        var text = line
        for prefix in ["Error: ", "Warning: "] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        if let range = text.range(of: " - /", options: .backwards) { text = String(text[..<range.lowerBound]) }
        return text
    }

    /// The reason a write failed, or nil when ExifTool updated (or had nothing to change in) the file.
    static func failure(in output: ExifToolOutput) -> String? {
        let updated = output.stdout.contains("1 image files updated") || output.stdout.contains("1 image files unchanged")
        if updated { return nil }
        if let error = output.errors.first { return clean(error) }
        return "ExifTool didn't update the file."
    }

    // MARK: - ExifTool arguments

    static let commonWriteArguments = ["-overwrite_original_in_place", "-P", "-m", "-api", "QuickTimeUTC=1"]

    /// Coordinates are also kept as the destination, and as the places where the photo was made and what it shows.
    static let removeXMPLocation = ["-XMP:GPS*=", "-XMP:Location*GPS*="]

    /// The ExifTool arguments for one file's change.
    public static func arguments(for change: PlannedChange, file: MediaFile, options: WriteOptions) -> [String] {
        var args = commonWriteArguments
        let has = file.presentTags
        func xmp(_ readTag: String) -> Bool { options.updateXMPAndIPTC && (has.contains(readTag) || options.addMissingXMP) }

        if file.kind == .video {
            if let d = change.dates[.dateTaken] {
                args += ["-Keys:CreationDate=\(d.exifStringWithOffset)"]
                args += quickTimeCreate(d)
                if xmp("XMP:DateTimeOriginal") { args.append("-XMP-exif:DateTimeOriginal=\(d.exifStringWithOffset)") }
            } else if let d = change.dates[.dateDigitized] {
                args += quickTimeCreate(d)
            }
            if let d = change.dates[.dateModified] {
                let v = d.exifStringWithOffset
                args += ["-QuickTime:ModifyDate=\(v)", "-QuickTime:TrackModifyDate=\(v)", "-QuickTime:MediaModifyDate=\(v)"]
                if xmp("XMP:ModifyDate") { args.append("-XMP-xmp:ModifyDate=\(v)") }
            }
        } else {
            if let d = change.dates[.dateTaken] {
                args += exifDate("DateTimeOriginal", offset: "OffsetTimeOriginal", subsec: "SubSecTimeOriginal", d)
                if xmp("XMP:DateTimeOriginal") { args.append("-XMP-exif:DateTimeOriginal=\(d.exifStringWithOffset)") }
                if xmp("XMP:DateCreated") { args.append("-XMP-photoshop:DateCreated=\(d.exifStringWithOffset)") }
                if options.updateXMPAndIPTC && has.contains("IPTC:DateCreated") {
                    args += ["-IPTC:DateCreated=\(d.iptcDate)", "-IPTC:TimeCreated=\(d.iptcTime)"]
                }
            }
            if let d = change.dates[.dateDigitized] {
                args += exifDate("CreateDate", offset: "OffsetTimeDigitized", subsec: "SubSecTimeDigitized", d)
                if xmp("XMP:CreateDate") { args.append("-XMP-xmp:CreateDate=\(d.exifStringWithOffset)") }
            }
            if let d = change.dates[.dateModified] {
                args += exifDate("ModifyDate", offset: "OffsetTime", subsec: "SubSecTime", d)
                if xmp("XMP:ModifyDate") { args.append("-XMP-xmp:ModifyDate=\(d.exifStringWithOffset)") }
            }
        }

        switch change.location {
        case let .set(c)?:
            if file.kind == .video {
                args.append("-Keys:GPSCoordinates=\(c.latitude), \(c.longitude)")
            } else {
                args += [
                    "-EXIF:GPSLatitude=\(abs(c.latitude))", "-EXIF:GPSLatitudeRef=\(c.latitude < 0 ? "S" : "N")",
                    "-EXIF:GPSLongitude=\(abs(c.longitude))", "-EXIF:GPSLongitudeRef=\(c.longitude < 0 ? "W" : "E")",
                ]
                if options.updateXMPAndIPTC && has.contains("XMP:GPSLatitude") {
                    args += ["-XMP-exif:GPSLatitude=\(c.latitude)", "-XMP-exif:GPSLongitude=\(c.longitude)"]
                }
            }
        case .remove?:
            if file.kind == .video {
                args += ["-QuickTime:GPS*=", "-QuickTime:Location*="] + removeXMPLocation
            } else {
                args += ["-GPS:all="] + removeXMPLocation
            }
        case nil:
            break
        }
        args.append(file.url.path)
        return args
    }

    static func exifDate(_ tag: String, offset: String, subsec: String, _ d: MetaDate) -> [String] {
        [
            "-EXIF:\(tag)=\(d.exifString)",
            "-EXIF:\(offset)=\(d.offsetSeconds.map(MetaDate.offsetString) ?? "")",
            "-EXIF:\(subsec)=\(d.subsecond ?? "")",
        ]
    }

    static func quickTimeCreate(_ d: MetaDate) -> [String] {
        let v = d.exifStringWithOffset
        return ["-QuickTime:CreateDate=\(v)", "-QuickTime:TrackCreateDate=\(v)", "-QuickTime:MediaCreateDate=\(v)"]
    }

    /// Arguments for the XMP sidecar of a RAW file.
    public static func sidecarArguments(for change: PlannedChange, sidecar: URL) -> [String] {
        var args = commonWriteArguments
        if let d = change.dates[.dateTaken] {
            args += ["-XMP-exif:DateTimeOriginal=\(d.exifStringWithOffset)", "-XMP-photoshop:DateCreated=\(d.exifStringWithOffset)"]
        }
        if let d = change.dates[.dateDigitized] { args.append("-XMP-xmp:CreateDate=\(d.exifStringWithOffset)") }
        if let d = change.dates[.dateModified] { args.append("-XMP-xmp:ModifyDate=\(d.exifStringWithOffset)") }
        switch change.location {
        case let .set(c)?: args += ["-XMP-exif:GPSLatitude=\(c.latitude)", "-XMP-exif:GPSLongitude=\(c.longitude)"]
        case .remove?: args += removeXMPLocation
        case nil: break
        }
        args.append(sidecar.path)
        return args
    }

    // MARK: - Renames

    /// Renames everything together, so files in the same batch can trade names. Sidecars go with their files.
    private func performRenames(_ items: [(PlannedChange, MediaFile)], journal: BackupStore.Journal?,
                                report: inout WriteReport) -> [BackupEntry] {
        let fm = FileManager.default
        var moves: [FileMover.Move] = [], entries: [BackupEntry] = []
        var sidecarMoves: [Int: Int] = [:], movedSidecars = Set<String>()
        for (change, file) in items {
            guard let newName = change.newName else { continue }
            let folder = file.url.deletingLastPathComponent()
            let before = try? file.url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            var entry = BackupEntry(originalPath: file.url.path, currentPath: folder.appendingPathComponent(newName).path)
            entry.originalCreated = before?.creationDate
            entry.originalModified = before?.contentModificationDate
            if let sidecar = file.sidecar, fm.fileExists(atPath: sidecar.path), movedSidecars.insert(sidecar.path.lowercased()).inserted {
                // "IMG.CR2.xmp" keeps the RAW extension in the sidecar name; "IMG.xmp" doesn't.
                let keepsExtension = sidecar.deletingPathExtension().lastPathComponent == file.name
                let base = keepsExtension ? newName : (newName as NSString).deletingPathExtension
                entry.sidecarOriginalPath = sidecar.path
                entry.sidecarCurrentPath = folder.appendingPathComponent("\(base).\(sidecar.pathExtension)").path
            }
            do { try journal?.add(entry) } catch {
                report.failures.append((file.url, error.localizedDescription))
                continue
            }
            entries.append(entry)
        }
        for entry in entries { moves.append(.init(from: URL(fileURLWithPath: entry.originalPath), to: URL(fileURLWithPath: entry.currentPath), numbered: true)) }
        for (index, entry) in entries.enumerated() {
            guard let from = entry.sidecarOriginalPath, let to = entry.sidecarCurrentPath, from != to else { continue }
            sidecarMoves[index] = moves.count
            moves.append(.init(from: URL(fileURLWithPath: from), to: URL(fileURLWithPath: to)))
        }
        let results = FileMover.perform(moves)
        return entries.enumerated().compactMap { index, entry in
            var entry = entry
            let url = URL(fileURLWithPath: entry.originalPath)
            if let position = sidecarMoves[index] {
                switch results[position] {
                case let .success(moved): entry.sidecarCurrentPath = moved.path
                case let .failure(error):
                    entry.sidecarCurrentPath = entry.sidecarOriginalPath
                    report.warnings.append((url, "Sidecar not renamed: \(error.localizedDescription)"))
                }
            }
            switch results[index] {
            case let .success(destination):
                entry.currentPath = destination.path
                report.renamed[url] = destination
                report.changed.append(destination)
                return entry
            case let .failure(error):
                report.failures.append((url, error.localizedDescription))
                // Only the sidecar moved: keep that in History, so it can go back.
                entry.currentPath = entry.originalPath
                return entry.sidecarCurrentPath != entry.sidecarOriginalPath ? entry : nil
            }
        }
    }
}
