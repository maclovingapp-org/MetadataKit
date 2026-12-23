import Foundation
import Testing
@testable import MetadataKitCore

private let utc = TimeZone(identifier: "UTC")!

private func photo(_ name: String, taken: MetaDate? = nil, digitized: MetaDate? = nil, modified: MetaDate? = nil,
                   folder: String = "/tmp/mk", kind: MediaKind = .photo) -> MediaFile {
    var dates: [DateField: MetaDate] = [:]
    dates[.dateTaken] = taken
    dates[.dateDigitized] = digitized
    dates[.dateModified] = modified
    return MediaFile(url: URL(fileURLWithPath: "\(folder)/\(name)"), kind: kind, dates: dates,
                     fileCreated: Date(timeIntervalSince1970: 0), fileModified: Date(timeIntervalSince1970: 0))
}

private func options(_ fields: Set<DateField>) -> WriteOptions {
    WriteOptions(fields: fields, zoneIdentifier: "UTC")
}

@Suite("Planner")
struct PlannerTests {
    let ten = MetaDate(year: 2024, month: 3, day: 14, hour: 10, minute: 0, second: 0)

    @Test func setDateKeepsEachFilesOffset() {
        let files = [photo("a.jpg", taken: ten.withOffset(3600)), photo("b.jpg", taken: ten)]
        let target = MetaDate(year: 2020, month: 1, day: 1, hour: 8)
        let plan = ChangePlanner.plan(files, action: .setDate(target), options: options([.dateTaken]))
        #expect(plan[0].dates[.dateTaken] == target.withOffset(3600))
        #expect(plan[1].dates[.dateTaken] == target)
    }

    @Test func setDateWithExplicitOffsetOverrides() {
        let files = [photo("a.jpg", taken: ten.withOffset(3600))]
        let target = MetaDate(year: 2020, month: 1, day: 1, hour: 8, offsetSeconds: -7200)
        let plan = ChangePlanner.plan(files, action: .setDate(target), options: options([.dateTaken]))
        #expect(plan[0].dates[.dateTaken]?.offsetSeconds == -7200)
    }

    @Test func shiftSkipsMissingFieldsAndReportsThem() {
        let files = [photo("a.jpg", taken: ten), photo("b.jpg")]
        let plan = ChangePlanner.plan(files, action: .shift(DateShift(hours: 2)), options: options([.dateTaken, .dateDigitized]))
        #expect(plan[0].dates[.dateTaken]?.hour == 12)
        #expect(plan[0].dates[.dateDigitized] == nil)
        #expect(plan[0].skippedFields[.dateDigitized] != nil)
        #expect(plan[0].problem == nil)
        #expect(plan[1].problem != nil)
        #expect(plan[1].isEmpty)
    }

    @Test func shiftMovesFinderDatesToo() {
        let files = [photo("a.jpg", taken: ten)]
        let plan = ChangePlanner.plan(files, action: .shift(DateShift(days: 1)), options: options([.fileCreated]))
        #expect(plan[0].dates[.fileCreated] == MetaDate(year: 1970, month: 1, day: 2, offsetSeconds: 0))
    }

    @Test func sequenceFollowsChosenOrder() {
        let files = [photo("c.jpg", taken: ten.adding(seconds: 50)), photo("a.jpg", taken: ten.adding(seconds: 99)),
                     photo("b.jpg", taken: ten)]
        let start = MetaDate(year: 2000, month: 1, day: 1)
        let byName = ChangePlanner.plan(files, action: .sequence(start: start, intervalSeconds: 60, order: .name),
                                        options: options([.dateTaken]))
        #expect(byName.map { $0.dates[.dateTaken]?.minute } == [2, 0, 1])
        let byDate = ChangePlanner.plan(files, action: .sequence(start: start, intervalSeconds: 60, order: .dateTaken),
                                        options: options([.dateTaken]))
        #expect(byDate.map { $0.dates[.dateTaken]?.minute } == [1, 2, 0])
        let listed = ChangePlanner.plan(files, action: .sequence(start: start, intervalSeconds: 60, order: .listed),
                                        options: options([.dateTaken]))
        #expect(listed.map { $0.dates[.dateTaken]?.minute } == [0, 1, 2])
    }

    @Test func fromFilenameUsesMissingTimeRule() {
        let files = [photo("IMG_20190314_101500.jpg"), photo("VID-20190314-WA0001.mp4", taken: ten), photo("holiday.jpg")]
        let keep = ChangePlanner.plan(files, action: .fromFilename(missingTime: .keepExisting), options: options([.dateTaken]))
        #expect(keep[0].dates[.dateTaken]?.exifString == "2019:03:14 10:15:00")
        #expect(keep[1].dates[.dateTaken]?.exifString == "2019:03:14 10:00:00")
        #expect(keep[2].problem == "No date in the file name.")
        let noon = ChangePlanner.plan(files, action: .fromFilename(missingTime: .noon), options: options([.dateTaken]))
        #expect(noon[1].dates[.dateTaken]?.hour == 12)
    }

    @Test func copyFieldIntoFinderDates() {
        let files = [photo("a.jpg", taken: ten)]
        let plan = ChangePlanner.plan(files, action: .copyField(from: .dateTaken),
                                      options: options([.dateTaken, .fileCreated, .fileModified]))
        #expect(plan[0].dates[.dateTaken] == nil) // never copies onto itself
        #expect(plan[0].dates[.fileCreated] == ten)
        #expect(plan[0].dates[.fileModified]?.instant(fallbackZone: utc) == ten.instant(fallbackZone: utc))
    }

    @Test func timeZoneChanges() {
        let files = [photo("a.jpg", taken: ten.withOffset(3600), digitized: ten)]
        let set = ChangePlanner.plan(files, action: .timeZone(.setOffset(-18_000)), options: options([.dateTaken, .fileCreated]))
        #expect(set[0].dates[.dateTaken] == ten.withOffset(-18_000))
        #expect(set[0].dates[.fileCreated] == nil)
        let convert = ChangePlanner.plan(files, action: .timeZone(.convert(7200)), options: options([.dateTaken, .dateDigitized]))
        #expect(convert[0].dates[.dateTaken]?.hour == 11)
        #expect(convert[0].dates[.dateDigitized]?.hour == 12) // no offset: the chosen zone (UTC) is assumed
        let remove = ChangePlanner.plan(files, action: .timeZone(.remove), options: options([.dateTaken, .dateDigitized]))
        #expect(remove[0].dates[.dateTaken] == ten)
        #expect(remove[0].skippedFields[.dateDigitized] != nil)
    }

    @Test func unchangedValuesAreNotPlanned() {
        let files = [photo("a.jpg", taken: ten)]
        let plan = ChangePlanner.plan(files, action: .setDate(ten), options: options([.dateTaken]))
        #expect(plan[0].isEmpty)
        #expect(plan[0].problem == "Already has these dates.")
    }

    @Test func readOnlyFormatsOnlyGetFinderDates() {
        let files = [MediaFile(url: URL(fileURLWithPath: "/tmp/mk/clip.avi"), kind: .video, dates: [.dateTaken: ten],
                               fileCreated: Date(timeIntervalSince1970: 0))]
        let plan = ChangePlanner.plan(files, action: .shift(DateShift(hours: 1)), options: options([.dateTaken, .fileCreated]))
        #expect(plan[0].dates[.dateTaken] == nil)
        #expect(plan[0].dates[.fileCreated] != nil)
    }

    @Test func renamesAvoidCollisionsAndSwaps() {
        let files = [photo("x.jpg", taken: ten), photo("y.jpg", taken: ten), photo("z.jpg")]
        let plan = ChangePlanner.plan(files, action: .rename(RenameSettings()), options: options([]),
                                      existingNames: { _ in ["x.jpg", "y.jpg", "z.jpg", "2024-03-14 10.00.00.jpg"] })
        #expect(plan[0].newName == "2024-03-14 10.00.00 (2).jpg")
        #expect(plan[1].newName == "2024-03-14 10.00.00 (3).jpg")
        #expect(plan[2].problem != nil)

        let swap = ChangePlanner.plan([photo("a.jpg"), photo("b.jpg")],
                                      action: .rename(RenameSettings(pattern: "{###}")), options: options([]),
                                      existingNames: { _ in ["a.jpg", "b.jpg"] })
        #expect(swap.map(\.newName) == ["001.jpg", "002.jpg"])
    }

    @Test func locationNeedsSomethingToRemove() {
        var withGPS = photo("a.jpg")
        withGPS.gps = GPSCoordinate(latitude: 1, longitude: 2)
        let plan = ChangePlanner.plan([withGPS, photo("b.jpg")], action: .location(.remove), options: options([]))
        #expect(plan[0].location == .remove)
        #expect(plan[1].problem != nil)
    }
}

@Suite("Conflicts")
struct ConflictTests {
    @Test func flagsDisagreeingSources() {
        let a = MetaDate(year: 2024, month: 1, day: 1, hour: 10)
        var file = photo("a.jpg", taken: a)
        file.sources[.dateTaken] = [DateSource(tag: "EXIF", value: a), DateSource(tag: "XMP", value: a.adding(seconds: 3600))]
        #expect(file.conflictingFields() == [.dateTaken])
        #expect(file.needsAttention)

        // The same moment in two offsets is not a conflict.
        file.sources[.dateTaken] = [DateSource(tag: "QuickTime", value: a.withOffset(0)),
                                    DateSource(tag: "Keys", value: a.adding(seconds: 3600).withOffset(3600))]
        #expect(file.conflictingFields().isEmpty)
        #expect(file.needsAttention == false)
        #expect(photo("b.jpg").needsAttention) // no date taken
    }
}

@Suite("ExifTool arguments")
struct WriterArgumentTests {
    let d = MetaDate(year: 2024, month: 3, day: 14, hour: 10, minute: 15, second: 0, offsetSeconds: 7200)

    @Test func photoWritesExifAndExistingXmpOnly() {
        var file = photo("a.jpg")
        file.presentTags = ["EXIF:DateTimeOriginal", "XMP:DateTimeOriginal", "IPTC:DateCreated"]
        var change = PlannedChange(url: file.url)
        change.dates = [.dateTaken: d, .dateDigitized: d]
        let args = MetadataWriter.arguments(for: change, file: file, options: WriteOptions())
        #expect(args.contains("-EXIF:DateTimeOriginal=2024:03:14 10:15:00"))
        #expect(args.contains("-EXIF:OffsetTimeOriginal=+02:00"))
        #expect(args.contains("-EXIF:SubSecTimeOriginal="))
        #expect(args.contains("-XMP-exif:DateTimeOriginal=2024:03:14 10:15:00+02:00"))
        #expect(args.contains("-IPTC:TimeCreated=10:15:00+02:00"))
        #expect(!args.contains { $0.hasPrefix("-XMP-xmp:CreateDate") }) // not in the file, not added
        #expect(!args.contains { $0.hasPrefix("-XMP-photoshop") })
        #expect(args.last == file.url.path)
        #expect(args.contains("-overwrite_original_in_place"))

        var addAll = WriteOptions()
        addAll.addMissingXMP = true
        #expect(MetadataWriter.arguments(for: change, file: file, options: addAll).contains { $0.hasPrefix("-XMP-xmp:CreateDate=") })
        var noXMP = WriteOptions()
        noXMP.updateXMPAndIPTC = false
        #expect(!MetadataWriter.arguments(for: change, file: file, options: noXMP).contains { $0.hasPrefix("-XMP") })
    }

    @Test func videoWritesQuickTimeDates() {
        let file = photo("clip.mov", kind: .video)
        var change = PlannedChange(url: file.url)
        change.dates = [.dateTaken: d, .dateModified: d]
        let args = MetadataWriter.arguments(for: change, file: file, options: WriteOptions())
        #expect(args.contains("-Keys:CreationDate=2024:03:14 10:15:00+02:00"))
        #expect(args.contains("-QuickTime:MediaCreateDate=2024:03:14 10:15:00+02:00"))
        #expect(args.contains("-QuickTime:TrackModifyDate=2024:03:14 10:15:00+02:00"))
        #expect(!args.contains { $0.hasPrefix("-EXIF") })
    }

    @Test func locationArguments() {
        let file = photo("a.jpg")
        var change = PlannedChange(url: file.url)
        change.location = .set(GPSCoordinate(latitude: -33.86, longitude: 151.21))
        let args = MetadataWriter.arguments(for: change, file: file, options: WriteOptions())
        #expect(args.contains("-EXIF:GPSLatitudeRef=S"))
        #expect(args.contains("-EXIF:GPSLongitudeRef=E"))
        #expect(args.contains("-EXIF:GPSLatitude=33.86"))
        change.location = .remove
        #expect(MetadataWriter.arguments(for: change, file: file, options: WriteOptions()).contains("-GPS:all="))
    }

    @Test func sidecarArguments() {
        var change = PlannedChange(url: URL(fileURLWithPath: "/tmp/a.CR2"))
        change.dates = [.dateTaken: d, .fileCreated: d]
        let args = MetadataWriter.sidecarArguments(for: change, sidecar: URL(fileURLWithPath: "/tmp/a.xmp"))
        #expect(args.contains("-XMP-exif:DateTimeOriginal=2024:03:14 10:15:00+02:00"))
        #expect(args.last == "/tmp/a.xmp")
    }

    @Test func detectsFailures() {
        #expect(MetadataWriter.failure(in: ExifToolOutput(stdout: "    1 image files updated\n", stderr: "")) == nil)
        #expect(MetadataWriter.failure(in: ExifToolOutput(stdout: "    1 image files unchanged\n", stderr: "")) == nil)
        let failed = ExifToolOutput(stdout: "    0 image files updated\n    1 files weren't updated due to errors\n",
                                    stderr: "Error: Not a valid JPG - /tmp/a.jpg\n")
        #expect(MetadataWriter.failure(in: failed) == "Not a valid JPG")
    }
}

@Suite("Reader parsing")
struct ReaderParsingTests {
    @Test func parsesExifToolJSON() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mk-reader-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let photoURL = dir.appendingPathComponent("a.jpg")
        let videoURL = dir.appendingPathComponent("b.mov")
        let missingURL = dir.appendingPathComponent("c.jpg")
        try Data([0]).write(to: photoURL)
        try Data([0]).write(to: videoURL)
        try Data("x".utf8).write(to: dir.appendingPathComponent("a.xmp"))
        let json = """
        [{"SourceFile": "\(photoURL.path)", "EXIF:DateTimeOriginal": "2024:03:14 10:15:00", "EXIF:OffsetTimeOriginal": "+02:00",
          "EXIF:SubSecTimeOriginal": 42, "XMP:DateTimeOriginal": "2024:03:14 11:15:00", "EXIF:Make": "FUJIFILM",
          "EXIF:Model": "X100V", "Composite:GPSLatitude": 37.5, "Composite:GPSLongitude": -122.25, "EXIF:ImageWidth": 6000},
         {"SourceFile": "\(videoURL.path)", "QuickTime:CreateDate": "2024:03:14 08:15:00+00:00", "QuickTime:Duration": 12.5}]
        """
        let files = MetadataReader.parse(json: json, stderr: "Error: File not found - \(missingURL.path)\n",
                                         requested: [photoURL, videoURL, missingURL])
        #expect(files.count == 3)
        let p = files[0]
        #expect(p.dates[.dateTaken]?.exifStringWithOffset == "2024:03:14 10:15:00+02:00")
        #expect(p.dates[.dateTaken]?.subsecond == "42")
        #expect(p.conflictingFields() == [.dateTaken])
        #expect(p.details.camera == "FUJIFILM X100V")
        #expect(p.gps == GPSCoordinate(latitude: 37.5, longitude: -122.25))
        #expect(p.sidecar?.lastPathComponent == "a.xmp")
        #expect(p.presentTags.contains("XMP:DateTimeOriginal"))
        #expect(p.fileCreated != nil)

        let v = files[1]
        #expect(v.kind == .video)
        #expect(v.dates[.dateTaken]?.hour == 8)
        #expect(v.details.duration == 12.5)

        #expect(files[2].readError?.contains("File not found") == true)
    }
}

@Suite("Time zone by name")
struct ZoneNameTests {
    let ten = MetaDate(year: 2024, month: 7, day: 14, hour: 10, minute: 0, second: 0)

    @Test func setZoneKeepsClockAndUsesSummerOffset() {
        let files = [photo("a.jpg", taken: ten.withOffset(0))]
        let plan = ChangePlanner.plan(files, action: .timeZone(.setZone("Europe/Paris")), options: options([.dateTaken]))
        let new = plan[0].dates[.dateTaken]
        #expect(new?.hour == 10)
        #expect(new?.offsetSeconds == 7200)
    }

    @Test func setZoneUsesWinterOffsetInWinter() {
        let winter = MetaDate(year: 2024, month: 1, day: 14, hour: 10)
        let files = [photo("a.jpg", taken: winter)]
        let plan = ChangePlanner.plan(files, action: .timeZone(.setZone("Europe/Paris")), options: options([.dateTaken]))
        #expect(plan[0].dates[.dateTaken]?.offsetSeconds == 3600)
    }

    @Test func convertZoneKeepsTheMoment() {
        let files = [photo("a.jpg", taken: ten.withOffset(0))]
        let plan = ChangePlanner.plan(files, action: .timeZone(.convertZone("America/New_York")), options: options([.dateTaken]))
        let new = plan[0].dates[.dateTaken]
        #expect(new?.hour == 6)
        #expect(new?.offsetSeconds == -14400)
    }

    @Test func zoneChangesLeaveFinderDatesAlone() {
        let files = [photo("a.jpg", taken: ten.withOffset(0))]
        let plan = ChangePlanner.plan(files, action: .timeZone(.setZone("Asia/Tokyo")),
                                      options: options([.dateTaken, .fileCreated, .fileModified]))
        #expect(plan[0].dates[.fileCreated] == nil)
        #expect(plan[0].dates[.fileModified] == nil)
    }
}
