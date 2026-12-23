import Foundation
import Testing
@testable import MetadataKitCore

// MARK: - MetaDate

@Suite("MetaDate")
struct MetaDateTests {
    @Test func parsesExifForms() throws {
        let plain = try #require(MetaDate(exifString: "2024:03:14 10:15:00"))
        #expect(plain == MetaDate(year: 2024, month: 3, day: 14, hour: 10, minute: 15, second: 0))
        #expect(plain.offsetSeconds == nil)

        let full = try #require(MetaDate(exifString: "2024:03:14 10:15:00.123+02:00"))
        #expect(full.subsecond == "123")
        #expect(full.offsetSeconds == 7200)

        #expect(MetaDate(exifString: "2024:03:14 10:15:00Z")?.offsetSeconds == 0)
        #expect(MetaDate(exifString: "2024:03:14 10:15:00-0530")?.offsetSeconds == -(5 * 3600 + 30 * 60))
        #expect(MetaDate(exifString: "2024-03-14T10:15:00")?.hour == 10)
        #expect(MetaDate(exifString: "2024:03:14")?.hour == 0)
        #expect(MetaDate(exifString: "2024:03:14 10:15")?.minute == 15)
    }

    @Test func rejectsEmptyAndInvalid() {
        #expect(MetaDate(exifString: "0000:00:00 00:00:00") == nil)
        #expect(MetaDate(exifString: "") == nil)
        #expect(MetaDate(exifString: "2024:13:01 10:00:00") == nil)
        #expect(MetaDate(exifString: "2024:03:14 25:00:00") == nil)
        #expect(MetaDate(exifString: "not a date at all") == nil)
    }

    @Test func formats() {
        let d = MetaDate(year: 2024, month: 3, day: 4, hour: 5, minute: 6, second: 7, offsetSeconds: -18_000)
        #expect(d.exifString == "2024:03:04 05:06:07")
        #expect(d.exifStringWithOffset == "2024:03:04 05:06:07-05:00")
        #expect(d.iptcDate == "2024:03:04")
        #expect(d.iptcTime == "05:06:07-05:00")
        #expect(MetaDate.offsetString(19_800) == "+05:30")
    }

    @Test func shiftsAcrossBoundaries() {
        let d = MetaDate(year: 2023, month: 12, day: 31, hour: 23, minute: 30, second: 0, offsetSeconds: 3600)
        let moved = d.adding(seconds: 3600)
        #expect(moved == MetaDate(year: 2024, month: 1, day: 1, hour: 0, minute: 30, second: 0, offsetSeconds: 3600))

        let jan31 = MetaDate(year: 2024, month: 1, day: 31, hour: 12)
        #expect(jan31.shifted(by: DateShift(months: 1)).day == 29) // leap year
        let back = jan31.shifted(by: DateShift(isForward: false, days: 31))
        #expect(back.month == 12 && back.year == 2023 && back.day == 31)
    }

    @Test func convertsBetweenOffsets() {
        let paris = MetaDate(year: 2024, month: 6, day: 1, hour: 10, offsetSeconds: 7200)
        let tokyo = paris.converted(toOffset: 9 * 3600, assumingOffset: 0)
        #expect(tokyo.hour == 17)
        #expect(tokyo.offsetSeconds == 9 * 3600)
        #expect(tokyo.instant() == paris.instant())
    }

    @Test func instantUsesOffsetOrFallbackZone() throws {
        let d = MetaDate(year: 2024, month: 1, day: 1, hour: 12, offsetSeconds: 0)
        #expect(d.instant() == Date(timeIntervalSince1970: 1_704_110_400))
        let local = MetaDate(year: 2024, month: 1, day: 1, hour: 12)
        let ny = try #require(TimeZone(identifier: "America/New_York"))
        #expect(local.instant(fallbackZone: ny) == Date(timeIntervalSince1970: 1_704_110_400 + 5 * 3600))
        #expect(MetaDate(instant: local.instant(fallbackZone: ny), zone: ny).hour == 12)
    }

    @Test func comparesByMoment() {
        let a = MetaDate(year: 2024, month: 1, day: 1, hour: 10, offsetSeconds: 3600) // 09:00 UTC
        let b = MetaDate(year: 2024, month: 1, day: 1, hour: 9, minute: 30, offsetSeconds: 0) // 09:30 UTC
        #expect(a < b)
    }
}

// MARK: - DateShift

@Suite("DateShift")
struct DateShiftTests {
    @Test func parsesCompactForms() throws {
        #expect(DateShift(parsing: "+3h") == DateShift(hours: 3))
        #expect(DateShift(parsing: "-1d2h30m") == DateShift(isForward: false, days: 1, hours: 2, minutes: 30))
        #expect(DateShift(parsing: "+1y2mo") == DateShift(years: 1, months: 2))
        #expect(DateShift(parsing: "90s") == DateShift(seconds: 90))
        #expect(DateShift(parsing: "-0:30") == DateShift(isForward: false, minutes: 30))
        #expect(DateShift(parsing: "1:02:03") == DateShift(hours: 1, minutes: 2, seconds: 3))
        #expect(DateShift(parsing: "2w") == DateShift(days: 14))
        #expect(DateShift(parsing: "") == nil)
        #expect(DateShift(parsing: "3x") == nil)
        #expect(DateShift(parsing: "h") == nil)
    }

    @Test func summarizes() {
        #expect(DateShift(days: 1, hours: 3).summary == "+1 day, 3 hours")
        #expect(DateShift(isForward: false, minutes: 30).summary == "−30 minutes")
    }

    @Test func measuresBetweenDates() {
        let a = MetaDate(year: 2024, month: 1, day: 1, hour: 10)
        let b = MetaDate(year: 2024, month: 1, day: 2, hour: 11, minute: 5)
        let shift = DateShift.between(a, b)
        #expect(a.shifted(by: shift) == b)
        #expect(b.shifted(by: DateShift.between(b, a)) == a)
    }
}

// MARK: - File names

@Suite("File name dates")
struct FilenameDateParserTests {
    func parsed(_ name: String) -> MetaDate? { FilenameDateParser.parse(name, zone: TimeZone(identifier: "UTC")!)?.date }

    @Test(arguments: [
        ("IMG_20190314_101500.jpg", "2019:03:14 10:15:00"),
        ("PXL_20190314_101500123.jpg", "2019:03:14 10:15:00"),
        ("Screenshot 2024-03-14 at 10.15.00.png", "2024:03:14 10:15:00"),
        ("Screen Shot 2019-03-14 at 10.15.00 PM.png", "2019:03:14 22:15:00"),
        ("Screen Shot 2019-03-14 at 12.05.00 AM.png", "2019:03:14 00:05:00"),
        ("2019-03-14 10.15.00.heic", "2019:03:14 10:15:00"),
        ("2019_03_14-10_15_00.jpg", "2019:03:14 10:15:00"),
        ("20190314101500.jpg", "2019:03:14 10:15:00"),
        ("signal-2024-03-14-101500.jpg", "2024:03:14 10:15:00"),
        ("1552558500.jpg", "2019:03:14 10:15:00"),
        ("1552558500123.jpg", "2019:03:14 10:15:00"),
    ])
    func findsDateAndTime(name: String, expected: String) {
        #expect(parsed(name)?.exifString == expected)
    }

    @Test func dateOnlyNames() throws {
        let match = try #require(FilenameDateParser.parse("VID-20190314-WA0001.mp4"))
        #expect(match.hasTime == false)
        #expect(match.date.exifString == "2019:03:14 00:00:00")
        #expect(FilenameDateParser.parse("IMG_20190314_0001.jpg")?.hasTime == false)
    }

    @Test(arguments: ["DSC01234.jpg", "IMG_1234.HEIC", "holiday.jpg", "20191314.jpg", "20190230.jpg", "999999999.jpg"])
    func ignoresNamesWithoutDates(name: String) {
        #expect(FilenameDateParser.parse(name) == nil)
    }
}

// MARK: - Rename patterns

@Suite("Rename patterns")
struct RenamePatternTests {
    let date = MetaDate(year: 2024, month: 3, day: 14, hour: 9, minute: 5, second: 7)

    @Test func rendersTokens() {
        #expect(RenamePattern.render(RenamePattern.defaultPattern, date: date, originalName: "IMG_1.jpg", camera: nil, index: 0)
            == "2024-03-14 09.05.07")
        #expect(RenamePattern.render("{name}_{###}", date: nil, originalName: "IMG_1.jpg", camera: nil, index: 4) == "IMG_1_005")
        #expect(RenamePattern.render("{yy}{MM}{dd} {camera}", date: date, originalName: "a.jpg", camera: "X100V", index: 0)
            == "240314 X100V")
    }

    @Test func sanitizesAndKeepsUnknownTokens() {
        #expect(RenamePattern.render("a/b:c", date: nil, originalName: "x.jpg", camera: nil, index: 0) == "a-b-c")
        #expect(RenamePattern.render("{nope}", date: nil, originalName: "x.jpg", camera: nil, index: 0) == "{nope}")
        #expect(RenamePattern.render("...", date: nil, originalName: "x.jpg", camera: nil, index: 0) == "Untitled")
    }

    @Test func picksUniqueNames() {
        let taken: Set<String> = ["a.jpg", "a (2).jpg"]
        #expect(RenamePattern.uniqueName(base: "a", ext: "jpg", taken: taken) == "a (3).jpg")
        #expect(RenamePattern.uniqueName(base: "b", ext: "jpg", taken: taken) == "b.jpg")
        #expect(RenamePattern.uniqueName(base: "A", ext: "JPG", taken: taken) == "A (3).JPG")
    }
}

// MARK: - GPS

@Suite("GPS")
struct GPSTests {
    @Test func parsesCoordinates() {
        #expect(GPSCoordinate(parsing: "37.7749, -122.4194") == GPSCoordinate(latitude: 37.7749, longitude: -122.4194))
        #expect(GPSCoordinate(parsing: "37.7749 -122.4194")?.longitude == -122.4194)
        #expect(GPSCoordinate(parsing: "33.86° S, 151.21° E") == GPSCoordinate(latitude: -33.86, longitude: 151.21))
        #expect(GPSCoordinate(parsing: "91, 10") == nil)
        #expect(GPSCoordinate(parsing: "hello") == nil)
    }
}
