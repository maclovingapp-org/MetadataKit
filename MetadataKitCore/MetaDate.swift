import Foundation

/// A date as photo metadata stores it: a wall-clock time, plus a UTC offset when one is known.
///
/// EXIF stores "2024:03:14 10:15:00" with no time zone, and separately (since EXIF 2.31) an offset such as
/// "+02:00". Keeping the wall clock and the offset apart lets Metadata Kit shift, convert and re-write dates
/// without the Mac's own time zone creeping in.
public struct MetaDate: Hashable, Codable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int
    public var hour: Int
    public var minute: Int
    public var second: Int
    /// Fractional seconds exactly as written (digits only, e.g. "123"), or nil.
    public var subsecond: String?
    /// Seconds east of UTC, or nil when the file doesn't say.
    public var offsetSeconds: Int?

    public init(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0,
                subsecond: String? = nil, offsetSeconds: Int? = nil) {
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
        self.minute = minute
        self.second = second
        self.subsecond = subsecond
        self.offsetSeconds = offsetSeconds
    }

    /// The wall clock of `instant` in `zone`, with that zone's offset at that moment.
    public init(instant: Date, zone: TimeZone, keepOffset: Bool = true) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: instant)
        self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1,
                  hour: c.hour ?? 0, minute: c.minute ?? 0, second: c.second ?? 0,
                  offsetSeconds: keepOffset ? zone.secondsFromGMT(for: instant) : nil)
    }

    // MARK: Parsing

    /// Parses the forms ExifTool prints: "2024:03:14 10:15:00", with optional ".123" fractional seconds and an
    /// optional "+02:00", "-0500" or "Z" offset. Also "2024:03:14" (date only) and ISO-style "2024-03-14T10:15:00".
    /// Returns nil for empty or zeroed dates ("0000:00:00 00:00:00").
    public init?(exifString raw: String) {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard s.count >= 10 else { return nil }
        let scalars = Array(s.unicodeScalars)
        func digits(_ start: Int, _ length: Int) -> Int? {
            guard start + length <= scalars.count else { return nil }
            var value = 0
            for i in start..<(start + length) {
                let v = scalars[i].value
                guard v >= 48, v <= 57 else { return nil }
                value = value * 10 + Int(v - 48)
            }
            return value
        }
        guard let year = digits(0, 4), let month = digits(5, 2), let day = digits(8, 2) else { return nil }
        guard year > 0, (1...12).contains(month), (1...31).contains(day) else { return nil }
        var hour = 0, minute = 0, second = 0
        var index = 10
        if scalars.count >= 16, scalars[10] == " " || scalars[10] == "T" {
            guard let h = digits(11, 2), let m = digits(14, 2) else { return nil }
            hour = h
            minute = m
            index = 16
            if scalars.count >= 19, scalars[16] == ":" {
                guard let sec = digits(17, 2) else { return nil }
                second = sec
                index = 19
            }
        }
        guard (0...23).contains(hour) || (hour == 24 && minute == 0 && second == 0), (0...59).contains(minute),
              (0...60).contains(second) else { return nil }
        var subsecond: String?
        if index < scalars.count, scalars[index] == "." {
            var end = index + 1
            while end < scalars.count, ("0"..."9").contains(scalars[end]) { end += 1 }
            let text = String(String.UnicodeScalarView(scalars[(index + 1)..<end]))
            subsecond = text.isEmpty ? nil : text
            index = end
        }
        let rest = String(String.UnicodeScalarView(scalars[index...])).trimmingCharacters(in: .whitespaces)
        let offset: Int? = rest.isEmpty ? nil : MetaDate.parseOffset(rest)
        if !rest.isEmpty && offset == nil && !rest.hasPrefix("DST") { return nil }
        self.init(year: year, month: month, day: day, hour: hour, minute: minute, second: second,
                  subsecond: subsecond, offsetSeconds: offset)
        if hour == 24 { self = self.adding(seconds: 0) }
    }

    /// "+02:00", "-0530", "+02", "Z" → seconds east of UTC.
    public static func parseOffset(_ raw: String) -> Int? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s == "Z" || s == "z" { return 0 }
        guard let sign = s.first, sign == "+" || sign == "-" else { return nil }
        let body = s.dropFirst().replacingOccurrences(of: ":", with: "")
        guard body.allSatisfy(\.isNumber), body.count == 2 || body.count == 4 else { return nil }
        let hours = Int(body.prefix(2)) ?? 0
        let minutes = body.count == 4 ? Int(body.suffix(2)) ?? 0 : 0
        guard hours <= 14, minutes < 60 else { return nil }
        let total = hours * 3600 + minutes * 60
        return sign == "-" ? -total : total
    }

    // MARK: Formatting

    /// "2024:03:14 10:15:00", the EXIF form, without offset or fractional seconds.
    public var exifString: String {
        String(format: "%04d:%02d:%02d %02d:%02d:%02d", year, month, day, hour, minute, second)
    }

    /// "2024:03:14 10:15:00+02:00" when the offset is known, otherwise the EXIF form.
    public var exifStringWithOffset: String {
        guard let offsetSeconds else { return exifString }
        return exifString + MetaDate.offsetString(offsetSeconds)
    }

    /// "2024:03:14", the IPTC DateCreated form.
    public var iptcDate: String { String(format: "%04d:%02d:%02d", year, month, day) }

    /// "10:15:00+02:00", the IPTC TimeCreated form.
    public var iptcTime: String {
        String(format: "%02d:%02d:%02d", hour, minute, second) + MetaDate.offsetString(offsetSeconds ?? 0)
    }

    /// +7200 → "+02:00".
    public static func offsetString(_ seconds: Int) -> String {
        let sign = seconds < 0 ? "-" : "+"
        let magnitude = abs(seconds)
        return String(format: "%@%02d:%02d", sign, magnitude / 3600, (magnitude % 3600) / 60)
    }

    // MARK: Arithmetic (on the wall clock)

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// The wall clock read as if it were UTC. Only for arithmetic and ordering: never a real instant.
    var wallClockReference: Date {
        let c = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        return MetaDate.utcCalendar.date(from: c) ?? Date(timeIntervalSince1970: 0)
    }

    private func withWallClock(_ reference: Date) -> MetaDate {
        let c = MetaDate.utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reference)
        return MetaDate(year: c.year ?? year, month: c.month ?? month, day: c.day ?? day,
                        hour: c.hour ?? 0, minute: c.minute ?? 0, second: c.second ?? 0,
                        subsecond: subsecond, offsetSeconds: offsetSeconds)
    }

    /// Moves the wall clock by `seconds`, keeping the offset.
    public func adding(seconds: Int) -> MetaDate {
        withWallClock(wallClockReference.addingTimeInterval(TimeInterval(seconds)))
    }

    /// Moves the wall clock by calendar units (so "+1 month" from 31 Jan lands on 29 Feb or 28 Feb).
    public func shifted(by shift: DateShift) -> MetaDate {
        var c = DateComponents()
        c.year = shift.signed(shift.years)
        c.month = shift.signed(shift.months)
        c.day = shift.signed(shift.days)
        c.hour = shift.signed(shift.hours)
        c.minute = shift.signed(shift.minutes)
        c.second = shift.signed(shift.seconds)
        let moved = MetaDate.utcCalendar.date(byAdding: c, to: wallClockReference) ?? wallClockReference
        return withWallClock(moved)
    }

    /// Seconds from `other`'s wall clock to this one (offsets ignored).
    public func wallClockSeconds(since other: MetaDate) -> Int {
        Int(wallClockReference.timeIntervalSince(other.wallClockReference))
    }

    /// The real moment this date names: its own offset when known, otherwise `fallbackZone`.
    public func instant(fallbackZone: TimeZone = .current) -> Date {
        if let offsetSeconds {
            return wallClockReference.addingTimeInterval(TimeInterval(-offsetSeconds))
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = fallbackZone
        let c = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        return calendar.date(from: c) ?? wallClockReference
    }

    /// Same wall clock, different (or no) offset.
    public func withOffset(_ seconds: Int?) -> MetaDate {
        var copy = self
        copy.offsetSeconds = seconds
        return copy
    }

    /// The same moment shown in another offset (the wall clock moves). Needs a known offset; without one,
    /// `assumedOffset` is taken as the current one.
    public func converted(toOffset target: Int, assumingOffset assumedOffset: Int) -> MetaDate {
        let current = offsetSeconds ?? assumedOffset
        var moved = adding(seconds: target - current)
        moved.offsetSeconds = target
        return moved
    }

    /// Wall clock equality, ignoring fractional seconds and offset.
    public func sameWallClock(as other: MetaDate) -> Bool {
        year == other.year && month == other.month && day == other.day && hour == other.hour
            && minute == other.minute && second == other.second
    }

    /// A Date whose UTC rendering is this wall clock. Use with a formatter set to UTC to display exactly the
    /// stored time, whatever the Mac's time zone.
    public var displayDate: Date { wallClockReference }
}

extension MetaDate: Comparable {
    public static func < (lhs: MetaDate, rhs: MetaDate) -> Bool {
        let l = lhs.offsetSeconds.map { lhs.wallClockReference.addingTimeInterval(TimeInterval(-$0)) } ?? lhs.wallClockReference
        let r = rhs.offsetSeconds.map { rhs.wallClockReference.addingTimeInterval(TimeInterval(-$0)) } ?? rhs.wallClockReference
        return l < r
    }
}

/// A calendar shift such as "+1 day 3 hours" or "−30 minutes".
public struct DateShift: Hashable, Codable, Sendable {
    public var isForward: Bool
    public var years: Int
    public var months: Int
    public var days: Int
    public var hours: Int
    public var minutes: Int
    public var seconds: Int

    public init(isForward: Bool = true, years: Int = 0, months: Int = 0, days: Int = 0,
                hours: Int = 0, minutes: Int = 0, seconds: Int = 0) {
        self.isForward = isForward
        self.years = years
        self.months = months
        self.days = days
        self.hours = hours
        self.minutes = minutes
        self.seconds = seconds
    }

    func signed(_ value: Int) -> Int { isForward ? value : -value }

    public var isZero: Bool { years == 0 && months == 0 && days == 0 && hours == 0 && minutes == 0 && seconds == 0 }

    /// The shift that takes `from` to `to` exactly, in days/hours/minutes/seconds.
    public static func between(_ from: MetaDate, _ to: MetaDate) -> DateShift {
        let delta = to.wallClockSeconds(since: from)
        let magnitude = abs(delta)
        return DateShift(isForward: delta >= 0, days: magnitude / 86_400, hours: (magnitude % 86_400) / 3600,
                         minutes: (magnitude % 3600) / 60, seconds: magnitude % 60)
    }

    /// Parses "+3h", "-1d2h30m", "+1y2mo", "90s", "+0:30" (h:mm) and "-1:02:03" (h:mm:ss).
    public init?(parsing raw: String) {
        var s = raw.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "")
        guard !s.isEmpty else { return nil }
        var forward = true
        if s.hasPrefix("+") { s.removeFirst() } else if s.hasPrefix("-") || s.hasPrefix("−") { forward = false; s.removeFirst() }
        self.init(isForward: forward)
        if s.contains(":") {
            let parts = s.split(separator: ":").map { Int($0) }
            guard parts.allSatisfy({ $0 != nil }), (2...3).contains(parts.count) else { return nil }
            hours = parts[0]!
            minutes = parts[1]!
            if parts.count == 3 { seconds = parts[2]! }
            return
        }
        var number = ""
        var unit = ""
        var sawAny = false
        func flush() -> Bool {
            guard let n = Int(number) else { return false }
            switch unit {
            case "y": years += n
            case "mo": months += n
            case "w": days += n * 7
            case "d": days += n
            case "h": hours += n
            case "m", "min": minutes += n
            case "s", "": seconds += n
            default: return false
            }
            sawAny = true
            number = ""
            unit = ""
            return true
        }
        for ch in s {
            if ch.isNumber {
                if !unit.isEmpty { guard flush() else { return nil } }
                number.append(ch)
            } else if ch.isLetter {
                guard !number.isEmpty else { return nil }
                unit.append(ch)
            } else {
                return nil
            }
        }
        if !number.isEmpty { guard flush() else { return nil } }
        guard sawAny else { return nil }
    }

    /// "+1 day, 3 hours" style summary for previews and history.
    public var summary: String {
        var parts: [String] = []
        func add(_ value: Int, _ one: String, _ many: String) {
            if value != 0 { parts.append("\(value) \(value == 1 ? one : many)") }
        }
        add(years, "year", "years")
        add(months, "month", "months")
        add(days, "day", "days")
        add(hours, "hour", "hours")
        add(minutes, "minute", "minutes")
        add(seconds, "second", "seconds")
        if parts.isEmpty { return "No change" }
        return (isForward ? "+" : "−") + parts.joined(separator: ", ")
    }
}
