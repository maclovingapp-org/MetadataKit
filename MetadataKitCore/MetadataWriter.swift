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
        if options.keepBackups {
            do {
                _ = try store.prepare(batch)
            } catch {
                // Backups are on, so a file that can't be backed up is never changed.
                let reason = "Nothing was changed, because the backup folder couldn't be created: \(error.localizedDescription)"
                report.failures = work.map { ($0.url, reason) }
                return report
            }
        }
        let canBackUp = options.keepBackups
        var entries: [BackupEntry] = []
        var renames: [(entryIndex: Int?, change: PlannedChange, file: MediaFile)] = []

        for (index, change) in work.enumerated() {
            progress?(index, work.count)
            guard let file = files[change.url] else { continue }
            if change.newName != nil {
                renames.append((nil, change, file))
                continue
            }
            do {
                let entry = try await applyContent(change, file: file, options: options, batchID: batch.id,
                                                   index: index, backUp: canBackUp, report: &report)
                if canBackUp || entry.backupFile == nil && !needsContentWrite(change) {
                    entries.append(entry)
                }
                report.changed.append(file.url)
            } catch {
                report.failures.append((file.url, error.localizedDescription))
            }
        }

        if !renames.isEmpty {
            let renameEntries = performRenames(renames.map { ($0.change, $0.file) }, options: options, report: &report)
            entries += renameEntries
        }
        progress?(work.count, work.count)

        batch.entries = entries
        batch.failedCount = report.failures.count
        if !report.changed.isEmpty || !report.renamed.isEmpty {
            do {
                try store.save(batch)
                report.batch = batch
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
                              backUp: Bool, report: inout WriteReport) async throws -> BackupEntry {
        let url = file.url
        let before = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        var entry = BackupEntry(originalPath: url.path, currentPath: url.path)
        entry.originalCreated = before?.creationDate
        entry.originalModified = before?.contentModificationDate

        if needsContentWrite(change) {
            let sidecar = options.updateSidecars ? file.sidecar : nil
            if backUp {
                entry.backupFile = try store.backUp(url, into: batchID, index: index)
                if let sidecar {
                    entry.sidecarOriginalPath = sidecar.path
                    entry.sidecarCurrentPath = sidecar.path
                    entry.sidecarBackupFile = try store.backUp(sidecar, into: batchID, index: index)
                }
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
                    let sidecarOutput = try await session.execute(args)
                    if let failure = MetadataWriter.failure(in: sidecarOutput) {
                        report.warnings.append((url, "Sidecar not updated: \(failure)"))
                    }
                }
            }
        }

        // Finder dates: the planned value, or the original one again (writing can touch them).
        var values = URLResourceValues()
        values.creationDate = change.dates[.fileCreated].map { $0.instant(fallbackZone: options.zone) } ?? entry.originalCreated
        values.contentModificationDate = change.dates[.fileModified].map { $0.instant(fallbackZone: options.zone) }
            ?? entry.originalModified
        var target = url
        try target.setResourceValues(values)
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
                args += ["-Keys:GPSCoordinates=", "-UserData:GPSCoordinates=", "-ItemList:GPSCoordinates="]
            } else {
                args += ["-GPS:all=", "-XMP-exif:GPSLatitude=", "-XMP-exif:GPSLongitude=", "-XMP-exif:GPSAltitude="]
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
        case .remove?: args += ["-XMP-exif:GPSLatitude=", "-XMP-exif:GPSLongitude=", "-XMP-exif:GPSAltitude="]
        case nil: break
        }
        args.append(sidecar.path)
        return args
    }

    // MARK: - Renames

    /// Renames in two steps (everything to a temporary name, then to its final name) so files in the same
    /// batch can trade names.
    private func performRenames(_ items: [(PlannedChange, MediaFile)], options: WriteOptions,
                                report: inout WriteReport) -> [BackupEntry] {
        let fm = FileManager.default
        struct Pending { var file: MediaFile; var temp: URL; var final: URL; var sidecar: URL?; var sidecarFinal: URL? }
        var pending: [Pending] = []
        for (change, file) in items {
            guard let newName = change.newName else { continue }
            let folder = file.url.deletingLastPathComponent()
            let temp = folder.appendingPathComponent(".metadatakit-\(UUID().uuidString)-\(file.name)")
            do {
                try fm.moveItem(at: file.url, to: temp)
                var sidecarFinal: URL?
                if let sidecar = file.sidecar, fm.fileExists(atPath: sidecar.path) {
                    let newBase = (newName as NSString).deletingPathExtension
                    // "IMG.CR2.xmp" keeps the RAW extension in the sidecar name; "IMG.xmp" doesn't.
                    let keepsExtension = sidecar.deletingPathExtension().lastPathComponent == file.name
                    let sidecarName = keepsExtension ? "\(newName).\(sidecar.pathExtension)" : "\(newBase).\(sidecar.pathExtension)"
                    sidecarFinal = folder.appendingPathComponent(sidecarName)
                }
                pending.append(Pending(file: file, temp: temp, final: folder.appendingPathComponent(newName),
                                       sidecar: file.sidecar, sidecarFinal: sidecarFinal))
            } catch {
                report.failures.append((file.url, error.localizedDescription))
            }
        }
        var entries: [BackupEntry] = []
        for item in pending {
            let before = try? item.temp.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            var destination = item.final
            if fm.fileExists(atPath: destination.path) {
                // Someone else took the name meanwhile: fall back to a numbered one.
                let taken = ChangePlanner.namesInFolder(destination.deletingLastPathComponent())
                let name = RenamePattern.uniqueName(base: destination.deletingPathExtension().lastPathComponent,
                                                    ext: destination.pathExtension, taken: taken)
                destination = destination.deletingLastPathComponent().appendingPathComponent(name)
            }
            do {
                try fm.moveItem(at: item.temp, to: destination)
            } catch {
                try? fm.moveItem(at: item.temp, to: item.file.url)
                report.failures.append((item.file.url, error.localizedDescription))
                continue
            }
            var entry = BackupEntry(originalPath: item.file.url.path, currentPath: destination.path)
            entry.originalCreated = before?.creationDate
            entry.originalModified = before?.contentModificationDate
            if let sidecar = item.sidecar, let sidecarFinal = item.sidecarFinal,
               !fm.fileExists(atPath: sidecarFinal.path), (try? fm.moveItem(at: sidecar, to: sidecarFinal)) != nil {
                entry.sidecarOriginalPath = sidecar.path
                entry.sidecarCurrentPath = sidecarFinal.path
            }
            entries.append(entry)
            report.renamed[item.file.url] = destination
            report.changed.append(destination)
        }
        return entries
    }
}
