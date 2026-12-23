import Foundation

/// The order files are numbered in for a sequence.
public enum SequenceOrder: String, Codable, Sendable, CaseIterable, Identifiable {
    /// The order the files are listed in (the table's current sort).
    case listed
    case name
    case dateTaken

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .listed: "As Listed"
        case .name: "By Name"
        case .dateTaken: "By Current Date Taken"
        }
    }
}

/// What to use for the time when a file name holds only a date.
public enum MissingTimeRule: String, Codable, Sendable, CaseIterable, Identifiable {
    case keepExisting
    case midnight
    case noon

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .keepExisting: "Keep the Current Time"
        case .midnight: "Midnight"
        case .noon: "Noon"
        }
    }
}

public enum TimeZoneChange: Codable, Hashable, Sendable {
    /// Record this offset and keep the clock time ("these were taken at 10:15 in Tokyo").
    case setOffset(Int)
    /// Keep the moment and show it in this offset (10:15 at +01:00 becomes 18:15 at +09:00).
    case convert(Int)
    /// Remove the offset tags.
    case remove
    /// Like `setOffset`, with each file's offset worked out from a time zone at that file's date (so summer and
    /// winter photos get the right one).
    case setZone(String)
    /// Like `convert`, with the target offset from a time zone at each file's moment.
    case convertZone(String)
}

public enum LocationChange: Codable, Hashable, Sendable {
    case set(GPSCoordinate)
    case remove
}

public struct RenameSettings: Codable, Hashable, Sendable {
    public var pattern: String
    /// Which date the pattern's date tokens use.
    public var dateField: DateField

    public init(pattern: String = RenamePattern.defaultPattern, dateField: DateField = .dateTaken) {
        self.pattern = pattern
        self.dateField = dateField
    }
}

/// One kind of change, applied to every file in a batch.
public enum ChangeAction: Codable, Hashable, Sendable {
    /// Set one date and time. A nil offset keeps each file's own offset.
    case setDate(MetaDate)
    case shift(DateShift)
    /// Start at `start` and space files `intervalSeconds` apart.
    case sequence(start: MetaDate, intervalSeconds: Int, order: SequenceOrder)
    case fromFilename(missingTime: MissingTimeRule)
    /// Copy one field's value into the selected fields.
    case copyField(from: DateField)
    case timeZone(TimeZoneChange)
    case location(LocationChange)
    case rename(RenameSettings)

    /// Whether the action works on the selected date fields (the rest have their own target).
    public var usesDateFields: Bool {
        switch self {
        case .location, .rename: false
        default: true
        }
    }

    /// A short description for history and confirmations, e.g. "Shift +3 hours".
    public var summary: String {
        switch self {
        case let .setDate(date): "Set to \(DateText.medium(date))"
        case let .shift(shift): "Shift \(shift.summary)"
        case let .sequence(start, interval, _): "Sequence from \(DateText.medium(start)), \(DateText.interval(interval)) apart"
        case .fromFilename: "Dates from file names"
        case let .copyField(from): "Copy \(from.title)"
        case let .timeZone(change):
            switch change {
            case let .setOffset(o): "Set time zone \(DateText.offset(o))"
            case let .convert(o): "Convert to \(DateText.offset(o))"
            case .remove: "Remove time zone"
            case let .setZone(id): "Set time zone \(DateText.zoneName(id))"
            case let .convertZone(id): "Convert to \(DateText.zoneName(id))"
            }
        case let .location(change):
            switch change {
            case let .set(c): "Set location \(c.text)"
            case .remove: "Remove location"
            }
        case let .rename(settings): "Rename as \(settings.pattern)"
        }
    }
}

/// How a batch is written.
public struct WriteOptions: Codable, Hashable, Sendable {
    /// The fields date actions change.
    public var fields: Set<DateField>
    /// Also update XMP and IPTC dates that are already in the file.
    public var updateXMPAndIPTC: Bool
    /// Add XMP dates to files that don't have them yet.
    public var addMissingXMP: Bool
    /// Also update .xmp sidecar files next to the originals.
    public var updateSidecars: Bool
    /// Keep a copy of every original so the batch can be undone.
    public var keepBackups: Bool
    /// Time zone used for dates without an offset when they become Finder dates, and vice versa.
    public var zoneIdentifier: String

    public init(fields: Set<DateField> = Set(DateField.allCases), updateXMPAndIPTC: Bool = true, addMissingXMP: Bool = false,
                updateSidecars: Bool = true, keepBackups: Bool = true, zoneIdentifier: String = TimeZone.current.identifier) {
        self.fields = fields
        self.updateXMPAndIPTC = updateXMPAndIPTC
        self.addMissingXMP = addMissingXMP
        self.updateSidecars = updateSidecars
        self.keepBackups = keepBackups
        self.zoneIdentifier = zoneIdentifier
    }

    public var zone: TimeZone { TimeZone(identifier: zoneIdentifier) ?? .current }
}

/// Date formatting shared by the app and the command line. Dates are shown exactly as stored (wall clock),
/// never converted to the Mac's time zone.
public enum DateText {
    private static func formatter(_ dateStyle: DateFormatter.Style, _ timeStyle: DateFormatter.Style) -> DateFormatter {
        let f = DateFormatter()
        f.dateStyle = dateStyle
        f.timeStyle = timeStyle
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }

    private static let mediumFormatter = formatter(.medium, .medium)
    private static let shortFormatter = formatter(.medium, .short)
    private static let lock = NSLock()

    /// "14 Mar 2024 at 10:15:00"
    public static func medium(_ date: MetaDate) -> String {
        lock.lock(); defer { lock.unlock() }
        return mediumFormatter.string(from: date.displayDate)
    }

    /// "14 Mar 2024 at 10:15"
    public static func short(_ date: MetaDate) -> String {
        lock.lock(); defer { lock.unlock() }
        return shortFormatter.string(from: date.displayDate)
    }

    /// "UTC+02:00"
    public static func offset(_ seconds: Int) -> String { "UTC" + MetaDate.offsetString(seconds) }

    /// "Paris" for "Europe/Paris".
    public static func zoneName(_ identifier: String) -> String {
        identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? identifier
    }

    /// "1 minute", "90 seconds", "2 hours"
    public static func interval(_ seconds: Int) -> String {
        if seconds % 86_400 == 0 { return plural(seconds / 86_400, "day") }
        if seconds % 3600 == 0 { return plural(seconds / 3600, "hour") }
        if seconds % 60 == 0 { return plural(seconds / 60, "minute") }
        return plural(seconds, "second")
    }

    private static func plural(_ n: Int, _ unit: String) -> String { "\(n) \(unit)\(n == 1 ? "" : "s")" }
}
