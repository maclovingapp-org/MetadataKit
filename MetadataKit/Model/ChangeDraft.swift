import Foundation
import MetadataKitCore

/// The kinds of change the Change inspector offers, in menu order.
enum ActionKind: String, CaseIterable, Identifiable, Codable {
    case setDate, shift, sequence, fromFilename, copyField, timeZone, location, rename

    var id: String { rawValue }

    var title: String {
        switch self {
        case .setDate: "Set Date and Time"
        case .shift: "Shift Dates"
        case .sequence: "Number in Sequence"
        case .fromFilename: "Dates from File Names"
        case .copyField: "Copy Between Dates"
        case .timeZone: "Time Zone"
        case .location: "Location"
        case .rename: "Rename by Date"
        }
    }

    var symbol: String {
        switch self {
        case .setDate: "calendar"
        case .shift: "clock.arrow.2.circlepath"
        case .sequence: "list.number"
        case .fromFilename: "textformat"
        case .copyField: "doc.on.doc"
        case .timeZone: "globe"
        case .location: "mappin.and.ellipse"
        case .rename: "pencil"
        }
    }

    /// One sentence under the picker, saying what the change does.
    var explanation: String {
        switch self {
        case .setDate: "Give every file the same date and time."
        case .shift: "Move dates earlier or later, for example to fix a camera clock."
        case .sequence: "Space files evenly from a start time, in an order you choose. Useful for scans."
        case .fromFilename: "Read the date from names such as IMG_20190314_101500.jpg or screenshots."
        case .copyField: "Copy one date into the others, for example Date Taken into the Finder dates."
        case .timeZone: "Record or change the time zone stored with the dates."
        case .location: "Set or remove the GPS location."
        case .rename: "Rename files using their date. The extension is kept."
        }
    }

    var usesDateFields: Bool { self != .location && self != .rename }

    /// Menu groups: dates, then time zone and location, then file names.
    static let groups: [[ActionKind]] = [[.setDate, .shift, .sequence, .fromFilename, .copyField], [.timeZone, .location], [.rename]]
}

enum TimeZoneMode: String, CaseIterable, Identifiable, Codable {
    case set, convert, remove
    var id: String { rawValue }
    var title: String {
        switch self {
        case .set: "Set"
        case .convert: "Convert"
        case .remove: "Remove"
        }
    }
    var explanation: String {
        switch self {
        case .set: "Keeps the clock time and records it as being in this time zone."
        case .convert: "Keeps the moment and changes the clock time to this time zone."
        case .remove: "Removes the time zone, leaving the clock time."
        }
    }
}

enum IntervalUnit: Int, CaseIterable, Identifiable, Codable {
    case seconds = 1, minutes = 60, hours = 3600, days = 86_400
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .seconds: "Seconds"
        case .minutes: "Minutes"
        case .hours: "Hours"
        case .days: "Days"
        }
    }
}

/// A time zone choice: a named zone ("Europe/Paris") or a fixed offset.
enum ZoneChoice: Hashable, Codable {
    case keep
    case zone(String)
    case offset(Int)

    var title: String {
        switch self {
        case .keep: "Keep Each File’s"
        case let .zone(id): "\(DateText.zoneName(id)) (\(ZoneChoice.currentOffsetText(id)))"
        case let .offset(o): DateText.offset(o)
        }
    }

    static func currentOffsetText(_ id: String) -> String {
        guard let zone = TimeZone(identifier: id) else { return id }
        return DateText.offset(zone.secondsFromGMT())
    }

    /// The offset this choice gives a date with this wall clock.
    func offset(for date: MetaDate) -> Int? {
        switch self {
        case .keep: nil
        case let .offset(o): o
        case let .zone(id):
            TimeZone(identifier: id).map { $0.secondsFromGMT(for: date.withOffset(nil).instant(fallbackZone: $0)) }
        }
    }
}

/// Everything the Change inspector's controls hold. Turns into a `ChangeAction` on demand.
struct ChangeDraft: Equatable {
    var kind: ActionKind = .shift
    var fields: Set<DateField> = Set(DateField.allCases)

    /// Wall clocks are edited as Dates in UTC (the pickers display UTC), so the Mac's time zone never shifts them.
    var setDate = ChangeDraft.wallClockNow()
    var setZone: ZoneChoice = .keep

    var shift = DateShift(hours: 1)
    /// Work out the shift from one file's wrong date and the right one.
    var shiftByExample = false
    var exampleCorrectDate = ChangeDraft.wallClockNow()

    var sequenceStart = ChangeDraft.wallClockNow()
    var sequenceInterval = 1
    var sequenceUnit: IntervalUnit = .minutes
    var sequenceOrder: SequenceOrder = .listed

    var missingTime: MissingTimeRule = .keepExisting
    var copySource: DateField = .dateTaken

    var timeZoneMode: TimeZoneMode = .set
    var timeZoneChoice: ZoneChoice = .zone(TimeZone.current.identifier)

    var removeLocation = false
    var locationText = ""

    var renamePattern = RenamePattern.defaultPattern
    var renameField: DateField = .dateTaken

    static func wallClockNow() -> Date {
        let now = MetaDate(instant: Date(), zone: .current, keepOffset: false)
        return MetaDate(year: now.year, month: now.month, day: now.day, hour: now.hour, minute: now.minute).displayDate
    }

    static func metaDate(fromWallClock date: Date) -> MetaDate {
        MetaDate(instant: date, zone: TimeZone(identifier: "UTC")!, keepOffset: false)
    }

    /// The action, or nil with a reason when the controls aren't complete.
    func action(example: MediaFile?, zone: TimeZone) -> Result<ChangeAction, DraftError> {
        switch kind {
        case .setDate:
            let wall = ChangeDraft.metaDate(fromWallClock: setDate)
            return .success(.setDate(wall.withOffset(setZone.offset(for: wall))))
        case .shift:
            if shiftByExample {
                guard let example, let wrong = example.dates[.dateTaken] ?? example.value(of: .fileCreated, zone: zone) else {
                    return .failure(.init("Select a file with a date to work out the shift."))
                }
                let right = ChangeDraft.metaDate(fromWallClock: exampleCorrectDate)
                let shift = DateShift.between(wrong, right)
                return shift.isZero ? .failure(.init("The correct time is the same as the current one.")) : .success(.shift(shift))
            }
            return shift.isZero ? .failure(.init("Enter how much to shift by.")) : .success(.shift(shift))
        case .sequence:
            guard sequenceInterval >= 0 else { return .failure(.init("The interval can’t be negative.")) }
            let start = ChangeDraft.metaDate(fromWallClock: sequenceStart)
            return .success(.sequence(start: start, intervalSeconds: sequenceInterval * sequenceUnit.rawValue, order: sequenceOrder))
        case .fromFilename:
            return .success(.fromFilename(missingTime: missingTime))
        case .copyField:
            return fields.subtracting([copySource]).isEmpty
                ? .failure(.init("Choose at least one date to copy \(copySource.title) into."))
                : .success(.copyField(from: copySource))
        case .timeZone:
            switch (timeZoneMode, timeZoneChoice) {
            case (.remove, _): return .success(.timeZone(.remove))
            case (_, .keep): return .failure(.init("Choose a time zone."))
            case let (.set, .zone(id)): return .success(.timeZone(.setZone(id)))
            case let (.set, .offset(o)): return .success(.timeZone(.setOffset(o)))
            case let (.convert, .zone(id)): return .success(.timeZone(.convertZone(id)))
            case let (.convert, .offset(o)): return .success(.timeZone(.convert(o)))
            }
        case .location:
            if removeLocation { return .success(.location(.remove)) }
            guard let coordinate = GPSCoordinate(parsing: locationText) else {
                return .failure(.init(locationText.isEmpty ? "Enter a location or choose one on the map."
                                      : "Enter latitude and longitude, such as 48.8584, 2.2945."))
            }
            return .success(.location(.set(coordinate)))
        case .rename:
            let pattern = renamePattern.trimmingCharacters(in: .whitespaces)
            return pattern.isEmpty ? .failure(.init("Enter a name pattern.")) : .success(.rename(RenameSettings(pattern: pattern, dateField: renameField)))
        }
    }

    /// Loads a preset's action into the controls.
    mutating func load(_ preset: Preset) {
        fields = preset.fields
        switch preset.action {
        case let .setDate(d):
            kind = .setDate
            setDate = d.withOffset(nil).displayDate
            setZone = d.offsetSeconds.map { .offset($0) } ?? .keep
        case let .shift(s):
            kind = .shift
            shift = s
            shiftByExample = false
        case let .sequence(start, interval, order):
            kind = .sequence
            sequenceStart = start.displayDate
            sequenceOrder = order
            let unit = IntervalUnit.allCases.reversed().first { interval % $0.rawValue == 0 && interval > 0 } ?? .seconds
            sequenceUnit = unit
            sequenceInterval = interval / unit.rawValue
        case let .fromFilename(rule):
            kind = .fromFilename
            missingTime = rule
        case let .copyField(from):
            kind = .copyField
            copySource = from
        case let .timeZone(change):
            kind = .timeZone
            switch change {
            case let .setOffset(o): timeZoneMode = .set; timeZoneChoice = .offset(o)
            case let .convert(o): timeZoneMode = .convert; timeZoneChoice = .offset(o)
            case .remove: timeZoneMode = .remove
            case let .setZone(id): timeZoneMode = .set; timeZoneChoice = .zone(id)
            case let .convertZone(id): timeZoneMode = .convert; timeZoneChoice = .zone(id)
            }
        case let .location(change):
            kind = .location
            switch change {
            case let .set(c): removeLocation = false; locationText = c.text
            case .remove: removeLocation = true
            }
        case let .rename(settings):
            kind = .rename
            renamePattern = settings.pattern
            renameField = settings.dateField
        }
    }
}

struct DraftError: Error, Equatable {
    var message: String
    init(_ message: String) { self.message = message }
}
