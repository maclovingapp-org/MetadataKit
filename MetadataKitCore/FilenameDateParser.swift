import Foundation

/// Finds a capture date in a file name: camera and phone names (IMG_20190314_101500, PXL_20190314_101500123,
/// VID-20190314-WA0001), screenshots ("Screenshot 2024-03-14 at 10.15.00", "Screen Shot 2019-03-14 at
/// 10.15.00 PM"), exports ("2019-03-14 10.15.00", "2019_03_14-10_15_00") and Unix timestamps
/// (1552558500 or 1552558500123).
public enum FilenameDateParser {
    public struct Match: Equatable, Sendable {
        public var date: MetaDate
        /// False when the name holds a date but no time.
        public var hasTime: Bool
    }

    // Year, month, day with optional separators; then optional time with optional separators and AM/PM.
    private static let dateTimePattern = try! NSRegularExpression(
        pattern: #"(?<![0-9])((?:19|20)[0-9]{2})([-_. ]?)(0[1-9]|1[0-2])\2(0[1-9]|[12][0-9]|3[01])"#
            + #"(?:(?:\s*at\s*|[ _T.-])?([01][0-9]|2[0-3])([-_.:]?)([0-5][0-9])\6([0-5][0-9])(?:\s?([AP]M))?)?"#,
        options: [.caseInsensitive])

    private static let epochPattern = try! NSRegularExpression(pattern: #"(?<![0-9])(1[0-9]{9})([0-9]{3})?(?![0-9])"#)

    public static func parse(_ fileName: String, zone: TimeZone = .current) -> Match? {
        let name = (fileName as NSString).deletingPathExtension
        let range = NSRange(name.startIndex..., in: name)
        if let m = dateTimePattern.firstMatch(in: name, range: range) {
            func group(_ i: Int) -> String? {
                guard let r = Range(m.range(at: i), in: name) else { return nil }
                return String(name[r])
            }
            guard let year = group(1).flatMap(Int.init), let month = group(3).flatMap(Int.init),
                  let day = group(4).flatMap(Int.init) else { return nil }
            guard isValidDay(year: year, month: month, day: day) else { return nil }
            if var hour = group(5).flatMap(Int.init), let minute = group(7).flatMap(Int.init),
               let second = group(8).flatMap(Int.init) {
                if let meridiem = group(9)?.lowercased() {
                    if meridiem == "pm" && hour < 12 { hour += 12 }
                    if meridiem == "am" && hour == 12 { hour = 0 }
                }
                return Match(date: MetaDate(year: year, month: month, day: day, hour: hour, minute: minute, second: second),
                             hasTime: true)
            }
            return Match(date: MetaDate(year: year, month: month, day: day), hasTime: false)
        }
        if let m = epochPattern.firstMatch(in: name, range: range), let r = Range(m.range(at: 1), in: name),
           let seconds = TimeInterval(name[r]) {
            let instant = Date(timeIntervalSince1970: seconds)
            // 2001-09-09 to 2033-05-18: anything else is more likely a counter than a timestamp.
            guard seconds >= 1_000_000_000, seconds < 2_000_000_000 else { return nil }
            return Match(date: MetaDate(instant: instant, zone: zone), hasTime: true)
        }
        return nil
    }

    static func isValidDay(year: Int, month: Int, day: Int) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return false }
        return calendar.component(.day, from: date) == day && calendar.component(.month, from: date) == month
    }
}
