import Foundation

/// Reads dates, camera details and location from files with ExifTool, plus the file system's own dates.
public struct MetadataReader: Sendable {
    public let session: ExifToolSession

    public init(session: ExifToolSession) {
        self.session = session
    }

    /// The ExifTool tags requested for every file (family-0 group names, as -G0 prints them).
    static let tags: [String] = [
        "EXIF:DateTimeOriginal", "EXIF:CreateDate", "EXIF:ModifyDate",
        "EXIF:OffsetTime", "EXIF:OffsetTimeOriginal", "EXIF:OffsetTimeDigitized",
        "EXIF:SubSecTime", "EXIF:SubSecTimeOriginal", "EXIF:SubSecTimeDigitized",
        "XMP:DateTimeOriginal", "XMP:CreateDate", "XMP:ModifyDate", "XMP:DateCreated",
        "IPTC:DateCreated", "IPTC:TimeCreated",
        "QuickTime:CreationDate", "QuickTime:CreateDate", "QuickTime:ModifyDate",
        "Make", "Model", "LensModel", "Software", "ImageWidth", "ImageHeight", "Duration", "MIMEType",
        "Composite:GPSLatitude", "Composite:GPSLongitude", "Composite:GPSAltitude", "XMP:GPSLatitude",
    ]

    static let tagSet = Set(tags)

    static func arguments(for urls: [URL]) -> [String] {
        var args = ["-json", "-G0", "-n", "-api", "QuickTimeUTC=1", "-api", "LargeFileSupport=1"]
        args += tags.map { "-" + $0 }
        args += urls.map(\.path)
        return args
    }

    /// Reads `urls` in chunks; files ExifTool can't read come back with `readError` set.
    public func read(_ urls: [URL], chunkSize: Int = 64,
                     progress: (@Sendable (Int) -> Void)? = nil) async throws -> [MediaFile] {
        let chunks = stride(from: 0, to: urls.count, by: chunkSize).map { Array(urls[$0..<min($0 + chunkSize, urls.count)]) }
        // ExifTool works on one file at a time, so long lists are shared between a few of them.
        let extra = min(chunks.count / 2, MetadataReader.mostHelpers)
        let sessions = [session] + (0..<extra).map { _ in ExifToolSession(exiftoolURL: session.exiftoolURL) }
        defer { sessions.dropFirst().forEach { $0.shutDown() } }
        return try await withThrowingTaskGroup(of: (worker: Int, chunk: Int, files: [MediaFile]).self) { group in
            var results = [[MediaFile]](repeating: [], count: chunks.count)
            var next = 0, done = 0
            func start(_ worker: Int) {
                guard next < chunks.count else { return }
                let index = next, session = sessions[worker]
                next += 1
                group.addTask { (worker, index, try await MetadataReader.readChunk(chunks[index], session: session)) }
            }
            for worker in sessions.indices { start(worker) }
            while let finished = try await group.next() {
                results[finished.chunk] = finished.files
                done += finished.files.count
                progress?(done)
                start(finished.worker)
            }
            return results.flatMap { $0 }
        }
    }

    /// ExifTools started next to the shared one while a long list is read.
    static let mostHelpers = max(0, min(3, ProcessInfo.processInfo.activeProcessorCount / 2 - 1))

    private static func readChunk(_ urls: [URL], session: ExifToolSession) async throws -> [MediaFile] {
        try Task.checkCancellation()
        do {
            let output = try await session.execute(arguments(for: urls), timeout: max(60, Double(urls.count) * 10))
            return parse(json: output.stdout, stderr: output.stderr, requested: urls)
        } catch let error as ExifToolError {
            guard case .notFound = error else {
                if case .perlMissing = error { throw error }
                if case .launchFailed = error { throw error }
                // One file ExifTool hangs or stops on shouldn't take the others with it: find it by halving.
                if urls.count == 1 { return [unreadable(urls[0], error.localizedDescription)] }
                let half = urls.count / 2
                return try await readChunk(Array(urls[..<half]), session: session) + readChunk(Array(urls[half...]), session: session)
            }
            throw error
        }
    }

    private static func unreadable(_ url: URL, _ reason: String) -> MediaFile {
        var file = MediaFile(url: url, kind: MediaKind(pathExtension: url.pathExtension) ?? .photo)
        file.readError = reason
        readFileSystemDates(into: &file)
        return file
    }

    /// Blocking form for the command-line tool.
    public func readSync(_ urls: [URL], chunkSize: Int = 64) throws -> [MediaFile] {
        var result: [MediaFile] = []
        var index = 0
        while index < urls.count {
            let chunk = Array(urls[index..<min(index + chunkSize, urls.count)])
            let output = try session.executeSync(MetadataReader.arguments(for: chunk))
            result += MetadataReader.parse(json: output.stdout, stderr: output.stderr, requested: chunk)
            index += chunk.count
        }
        return result
    }

    // MARK: - Parsing

    static func parse(json: String, stderr: String, requested: [URL]) -> [MediaFile] {
        let objects = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] ?? []
        var byPath: [String: [String: Any]] = [:]
        for object in objects {
            if let source = object["SourceFile"] as? String {
                byPath[URL(fileURLWithPath: source).standardizedFileURL.path] = object
            }
        }
        return requested.map { url in
            let kind = MediaKind(pathExtension: url.pathExtension) ?? .photo
            var file = MediaFile(url: url, kind: kind)
            if let object = byPath[url.standardizedFileURL.path] {
                apply(object, to: &file)
            } else {
                let message = stderr.split(separator: "\n").first { $0.contains(url.lastPathComponent) }
                file.readError = message.map(String.init) ?? "ExifTool couldn't read this file."
            }
            readFileSystemDates(into: &file)
            file.sidecar = MediaFile.findSidecar(for: url)
            return file
        }
    }

    static func readFileSystemDates(into file: inout MediaFile) {
        let values = try? file.url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey])
        file.fileCreated = values?.creationDate
        file.fileModified = values?.contentModificationDate
        file.fileSize = values?.fileSize.map(Int64.init)
    }

    static func string(_ object: [String: Any], _ key: String) -> String? {
        switch object[key] {
        case let s as String: s.isEmpty ? nil : s
        case let n as NSNumber: n.stringValue
        default: nil
        }
    }

    /// First value whose key ends with ":name" (the group differs between photos and videos).
    static func anyGroup(_ object: [String: Any], _ name: String) -> String? {
        for (key, _) in object where key.hasSuffix(":" + name) {
            if let value = string(object, key) { return value }
        }
        return nil
    }

    static func double(_ object: [String: Any], _ key: String) -> Double? {
        switch object[key] {
        case let n as NSNumber: n.doubleValue
        case let s as String: Double(s)
        default: nil
        }
    }

    /// An EXIF date plus its separate offset and sub-second tags.
    static func exifDate(_ object: [String: Any], _ key: String, offset: String, subsec: String) -> MetaDate? {
        guard let raw = string(object, key), var date = MetaDate(exifString: raw) else { return nil }
        if date.offsetSeconds == nil, let o = string(object, offset) { date.offsetSeconds = MetaDate.parseOffset(o) }
        if date.subsecond == nil, let s = string(object, subsec) {
            let digits = s.filter(\.isNumber)
            date.subsecond = digits.isEmpty ? nil : digits
        }
        return date
    }

    static func plainDate(_ object: [String: Any], _ key: String) -> MetaDate? {
        string(object, key).flatMap(MetaDate.init(exifString:))
    }

    static func apply(_ object: [String: Any], to file: inout MediaFile) {
        if let error = string(object, "ExifTool:Error") { file.readError = error }
        file.presentTags = Set(object.keys.filter { tagSet.contains($0) })
        if object.keys.contains(where: { $0.hasPrefix("XMP:GPS") }) { file.presentTags.insert("XMP:GPSLatitude") }

        var taken: [DateSource] = []
        var digitized: [DateSource] = []
        var modified: [DateSource] = []

        if let d = exifDate(object, "EXIF:DateTimeOriginal", offset: "EXIF:OffsetTimeOriginal", subsec: "EXIF:SubSecTimeOriginal") {
            taken.append(DateSource(tag: "EXIF DateTimeOriginal", value: d))
        }
        if let d = plainDate(object, "XMP:DateTimeOriginal") { taken.append(DateSource(tag: "XMP DateTimeOriginal", value: d)) }
        if let d = plainDate(object, "XMP:DateCreated") { taken.append(DateSource(tag: "XMP DateCreated", value: d)) }
        if let day = string(object, "IPTC:DateCreated"), let time = string(object, "IPTC:TimeCreated"),
           let d = MetaDate(exifString: String(day.prefix(10)) + " " + time) {
            taken.append(DateSource(tag: "IPTC DateCreated", value: d))
        }
        if let d = plainDate(object, "QuickTime:CreationDate") { taken.append(DateSource(tag: "QuickTime CreationDate", value: d)) }

        if let d = exifDate(object, "EXIF:CreateDate", offset: "EXIF:OffsetTimeDigitized", subsec: "EXIF:SubSecTimeDigitized") {
            digitized.append(DateSource(tag: "EXIF CreateDate", value: d))
        }
        if let d = plainDate(object, "XMP:CreateDate") { digitized.append(DateSource(tag: "XMP CreateDate", value: d)) }
        if let d = plainDate(object, "QuickTime:CreateDate") {
            digitized.append(DateSource(tag: "QuickTime CreateDate", value: d))
            // A video without a CreationDate tag records its capture time here.
            if file.kind == .video && taken.isEmpty { taken.append(DateSource(tag: "QuickTime CreateDate", value: d)) }
        }

        if let d = exifDate(object, "EXIF:ModifyDate", offset: "EXIF:OffsetTime", subsec: "EXIF:SubSecTime") {
            modified.append(DateSource(tag: "EXIF ModifyDate", value: d))
        }
        if let d = plainDate(object, "XMP:ModifyDate") { modified.append(DateSource(tag: "XMP ModifyDate", value: d)) }
        if let d = plainDate(object, "QuickTime:ModifyDate") { modified.append(DateSource(tag: "QuickTime ModifyDate", value: d)) }

        // An IPTC date without a time is still a useful fallback for Date Taken, but it can't take part in
        // disagreement checks (its time would read as midnight).
        var best: [DateField: MetaDate] = [:]
        best[.dateTaken] = taken.first?.value
            ?? string(object, "IPTC:DateCreated").flatMap { MetaDate(exifString: String($0.prefix(10))) }
        best[.dateDigitized] = digitized.first?.value
        best[.dateModified] = modified.first?.value
        file.dates = best.compactMapValues { $0 }
        file.sources = [.dateTaken: taken, .dateDigitized: digitized, .dateModified: modified].filter { !$0.value.isEmpty }

        var details = MediaDetails()
        details.make = anyGroup(object, "Make")?.trimmingCharacters(in: .whitespaces)
        details.model = anyGroup(object, "Model")?.trimmingCharacters(in: .whitespaces)
        details.lens = anyGroup(object, "LensModel")
        details.software = anyGroup(object, "Software")
        details.width = anyGroup(object, "ImageWidth").flatMap { Int(Double($0) ?? 0) }.flatMap { $0 > 0 ? $0 : nil }
        details.height = anyGroup(object, "ImageHeight").flatMap { Int(Double($0) ?? 0) }.flatMap { $0 > 0 ? $0 : nil }
        details.duration = anyGroup(object, "Duration").flatMap(Double.init)
        details.mimeType = anyGroup(object, "MIMEType")
        file.details = details

        if let lat = double(object, "Composite:GPSLatitude"), let lon = double(object, "Composite:GPSLongitude") {
            let coordinate = GPSCoordinate(latitude: lat, longitude: lon, altitude: double(object, "Composite:GPSAltitude"))
            file.gps = coordinate.isValid && !(lat == 0 && lon == 0) ? coordinate : nil
        }
    }
}
