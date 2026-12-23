import Foundation

/// What kind of file this is, which decides which metadata tags hold its dates.
public enum MediaKind: String, Codable, Sendable, CaseIterable {
    case photo
    case raw
    case video

    public var title: String {
        switch self {
        case .photo: "Photo"
        case .raw: "RAW"
        case .video: "Video"
        }
    }

    public var symbol: String {
        switch self {
        case .photo: "photo"
        case .raw: "camera.aperture"
        case .video: "video"
        }
    }

    public static let photoExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "heic", "heif", "hif", "png", "tif", "tiff", "webp", "avif", "jxl", "gif",
    ]
    public static let rawExtensions: Set<String> = [
        "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "srw",
        "3fr", "fff", "iiq", "erf", "mef", "mos", "mrw", "x3f", "rwl", "gpr",
    ]
    public static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "3gp", "3g2", "avi", "mts", "m2ts", "insv"]

    /// Formats ExifTool can read but not write. They're listed so people see their dates, and flagged read-only.
    public static let readOnlyExtensions: Set<String> = ["avi", "mts", "m2ts", "gif"]

    public init?(pathExtension ext: String) {
        let e = ext.lowercased()
        if MediaKind.photoExtensions.contains(e) { self = .photo }
        else if MediaKind.rawExtensions.contains(e) { self = .raw }
        else if MediaKind.videoExtensions.contains(e) { self = .video }
        else { return nil }
    }

    public static func isSupported(_ url: URL) -> Bool { MediaKind(pathExtension: url.pathExtension) != nil }
}

/// The five dates Metadata Kit reads and writes. The first three live inside the file; the last two are the
/// file system's, the ones Finder shows.
public enum DateField: String, Codable, Sendable, CaseIterable, Identifiable {
    case dateTaken
    case dateDigitized
    case dateModified
    case fileCreated
    case fileModified

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dateTaken: "Date Taken"
        case .dateDigitized: "Date Digitized"
        case .dateModified: "Date Modified"
        case .fileCreated: "File Created"
        case .fileModified: "File Modified"
        }
    }

    /// Short name for the command line: taken, digitized, modified, created, file-modified.
    public var cliName: String {
        switch self {
        case .dateTaken: "taken"
        case .dateDigitized: "digitized"
        case .dateModified: "modified"
        case .fileCreated: "created"
        case .fileModified: "file-modified"
        }
    }

    public init?(cliName: String) {
        guard let field = DateField.allCases.first(where: { $0.cliName == cliName.lowercased() }) else { return nil }
        self = field
    }

    public var detail: String {
        switch self {
        case .dateTaken: "When the photo or video was captured. Photos, Lightroom and Google Photos sort by it."
        case .dateDigitized: "When the image was stored digitally. Usually the same as Date Taken."
        case .dateModified: "When the image was last edited, as recorded inside the file."
        case .fileCreated: "The Created date Finder shows."
        case .fileModified: "The Modified date Finder shows."
        }
    }

    public var isFileSystem: Bool { self == .fileCreated || self == .fileModified }
    public static let embedded: [DateField] = [.dateTaken, .dateDigitized, .dateModified]
}

/// One place a date was read from, for the inspector's "where this came from" list.
public struct DateSource: Hashable, Codable, Sendable, Identifiable {
    public var tag: String
    public var value: MetaDate
    public var id: String { tag }

    public init(tag: String, value: MetaDate) {
        self.tag = tag
        self.value = value
    }
}

public struct GPSCoordinate: Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double?

    public init(latitude: Double, longitude: Double, altitude: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }

    public var isValid: Bool { (-90...90).contains(latitude) && (-180...180).contains(longitude) }

    /// "37.77490, -122.41940"
    public var text: String { String(format: "%.5f, %.5f", latitude, longitude) }

    /// Accepts "37.7749, -122.4194", "37.7749 -122.4194" and "37.7749° N, 122.4194° W".
    public init?(parsing raw: String) {
        let upper = raw.uppercased()
        var numbers: [Double] = []
        var hemis: [Character] = []
        var current = ""
        func flush() {
            if let value = Double(current) { numbers.append(value) }
            current = ""
        }
        for ch in upper {
            if ch.isNumber || ch == "." || (ch == "-" && current.isEmpty) {
                current.append(ch)
            } else {
                flush()
                if "NSEW".contains(ch) { hemis.append(ch) }
            }
        }
        flush()
        guard numbers.count >= 2 else { return nil }
        var lat = numbers[0]
        var lon = numbers[1]
        if hemis.count >= 2 {
            if hemis[0] == "S" { lat = -abs(lat) }
            if hemis[1] == "W" { lon = -abs(lon) }
        }
        self.init(latitude: lat, longitude: lon)
        guard isValid else { return nil }
    }
}

/// Camera and image facts shown in the inspector.
public struct MediaDetails: Hashable, Codable, Sendable {
    public var make: String?
    public var model: String?
    public var lens: String?
    public var width: Int?
    public var height: Int?
    public var duration: Double?
    public var mimeType: String?
    public var software: String?

    public init() {}

    public var camera: String? {
        switch (make, model) {
        case let (make?, model?):
            model.lowercased().hasPrefix(make.lowercased().split(separator: " ").first.map(String.init) ?? "")
                ? model : "\(make) \(model)"
        case let (nil, model?): model
        case let (make?, nil): make
        default: nil
        }
    }
}

/// A photo or video and everything Metadata Kit knows about its dates.
public struct MediaFile: Identifiable, Hashable, Sendable {
    public var url: URL
    public var kind: MediaKind
    /// The best value for each embedded field, after ExifTool's priority (EXIF first, then XMP, IPTC, QuickTime).
    public var dates: [DateField: MetaDate]
    /// Every place each embedded field was found, so disagreements can be shown.
    public var sources: [DateField: [DateSource]]
    public var fileCreated: Date?
    public var fileModified: Date?
    public var gps: GPSCoordinate?
    public var details: MediaDetails
    /// An XMP sidecar next to the file (photo.xmp or photo.CR2.xmp), if there is one.
    public var sidecar: URL?
    public var fileSize: Int64?
    /// Set when ExifTool couldn't read the file.
    public var readError: String?
    /// The date and location tags present in the file ("EXIF:DateTimeOriginal", "XMP:CreateDate", …), so writing
    /// updates XMP and IPTC copies that exist without adding new ones.
    public var presentTags: Set<String> = []

    public var id: URL { url }
    public var name: String { url.lastPathComponent }
    public var isWritable: Bool { !MediaKind.readOnlyExtensions.contains(url.pathExtension.lowercased()) }

    public init(url: URL, kind: MediaKind, dates: [DateField: MetaDate] = [:], sources: [DateField: [DateSource]] = [:],
                fileCreated: Date? = nil, fileModified: Date? = nil, gps: GPSCoordinate? = nil,
                details: MediaDetails = MediaDetails(), sidecar: URL? = nil, fileSize: Int64? = nil, readError: String? = nil) {
        self.url = url
        self.kind = kind
        self.dates = dates
        self.sources = sources
        self.fileCreated = fileCreated
        self.fileModified = fileModified
        self.gps = gps
        self.details = details
        self.sidecar = sidecar
        self.fileSize = fileSize
        self.readError = readError
    }

    /// The value of any field; file system dates are shown in `zone`.
    public func value(of field: DateField, zone: TimeZone = .current) -> MetaDate? {
        switch field {
        case .fileCreated: fileCreated.map { MetaDate(instant: $0, zone: zone) }
        case .fileModified: fileModified.map { MetaDate(instant: $0, zone: zone) }
        default: dates[field]
        }
    }

    /// Embedded sources of the same field that disagree by more than a second. When both carry an offset they
    /// are compared as moments (a UTC QuickTime date and a local one can match); otherwise by wall clock.
    public func conflictingFields() -> [DateField] {
        DateField.embedded.filter { field in
            guard let list = sources[field], let first = list.first else { return false }
            return list.contains { MediaFile.differ($0.value, first.value) }
        }
    }

    static func differ(_ a: MetaDate, _ b: MetaDate) -> Bool {
        if a.offsetSeconds != nil && b.offsetSeconds != nil {
            return abs(a.instant().timeIntervalSince(b.instant())) > 1
        }
        return abs(a.wallClockSeconds(since: b)) > 1
    }

    public var isMissingDateTaken: Bool { dates[.dateTaken] == nil }

    /// Whether the file needs a look: no capture date, or sources that disagree.
    public var needsAttention: Bool { readError == nil && (isMissingDateTaken || !conflictingFields().isEmpty) }

    /// Finds an XMP sidecar for `url`, trying "name.xmp", "name.XMP" and "name.ext.xmp".
    public static func findSidecar(for url: URL) -> URL? {
        let fm = FileManager.default
        let base = url.deletingPathExtension()
        let candidates = [
            base.appendingPathExtension("xmp"), base.appendingPathExtension("XMP"),
            url.appendingPathExtension("xmp"), url.appendingPathExtension("XMP"),
        ]
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }
}
