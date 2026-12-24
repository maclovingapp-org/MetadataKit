import AVFoundation
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MetadataKitCore

/// End-to-end tests that run the bundled ExifTool on real files in a temporary folder.
/// Off by default; run with `Scripts/test.sh --integration` (sets METADATAKIT_INTEGRATION=1 for the test runner).
private let integrationEnabled = ProcessInfo.processInfo.environment["METADATAKIT_INTEGRATION"] == "1"

private let exiftoolURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Vendor/ExifTool/exiftool")

@Suite("ExifTool integration", .enabled(if: integrationEnabled), .serialized)
final class IntegrationTests {
    let folder: URL
    let session: ExifToolSession
    let store: BackupStore

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("mk-it-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        session = ExifToolSession(exiftoolURL: exiftoolURL)
        store = BackupStore(root: folder.appendingPathComponent("History"))
    }

    deinit {
        session.shutDown()
        try? FileManager.default.removeItem(at: folder)
    }

    /// A small JPEG with EXIF DateTimeOriginal written by ImageIO.
    func makeJPEG(_ name: String, taken: String?) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let context = CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        var properties: [CFString: Any] = [:]
        if let taken {
            properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: taken,
                                                          kCGImagePropertyExifDateTimeDigitized: taken]
        }
        CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    func read(_ urls: [URL]) throws -> [MediaFile] {
        try MetadataReader(session: session).readSync(urls)
    }

    func apply(_ action: ChangeAction, to files: [MediaFile], fields: Set<DateField> = Set(DateField.allCases))
        async -> (WriteReport, [PlannedChange]) {
        let options = WriteOptions(fields: fields, zoneIdentifier: "UTC")
        let plan = ChangePlanner.plan(files, action: action, options: options)
        let byURL = Dictionary(uniqueKeysWithValues: files.map { ($0.url, $0) })
        let report = await MetadataWriter(session: session, store: store).apply(plan, files: byURL, action: action,
                                                                                 options: options, origin: "test")
        return (report, plan)
    }

    @Test func readsVersionAndDates() async throws {
        let version = try await session.version()
        #expect(version.hasPrefix("13."))
        let url = try makeJPEG("a.jpg", taken: "2019:03:14 10:15:00")
        let file = try #require(try read([url]).first)
        #expect(file.readError == nil)
        #expect(file.dates[.dateTaken] == MetaDate(exifString: "2019:03:14 10:15:00"))
    }

    @Test func shiftsWritesAndUndoes() async throws {
        let url = try makeJPEG("b.jpg", taken: "2019:03:14 10:15:00")
        let original = try Data(contentsOf: url)
        let files = try read([url])
        let (report, _) = await apply(.shift(DateShift(hours: 3)), to: files)
        #expect(report.failures.isEmpty)
        #expect(report.changed == [url])

        let after = try #require(try read([url]).first)
        #expect(after.dates[.dateTaken]?.hour == 13)
        #expect(after.dates[.dateDigitized]?.hour == 13)
        let created = try FileManager.default.attributesOfItem(atPath: url.path)[.creationDate] as? Date
        #expect(created != nil)

        let batch = try #require(report.batch)
        #expect(batch.canUndo)
        let undo = store.undo(batch)
        #expect(undo.failures.isEmpty)
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func setsZoneAndLocation() async throws {
        let url = try makeJPEG("c.jpg", taken: "2024:07:14 10:00:00")
        _ = await apply(.timeZone(.setZone("Europe/Paris")), to: try read([url]), fields: [.dateTaken])
        let zoned = try #require(try read([url]).first)
        #expect(zoned.dates[.dateTaken]?.offsetSeconds == 7200)
        #expect(zoned.dates[.dateTaken]?.hour == 10)

        let paris = try #require(GPSCoordinate(parsing: "48.8584, 2.2945"))
        _ = await apply(.location(.set(paris)), to: [zoned])
        let located = try #require(try read([url]).first)
        #expect(abs((located.gps?.latitude ?? 0) - 48.8584) < 0.0001)
        #expect(abs((located.gps?.longitude ?? 0) - 2.2945) < 0.0001)

        _ = await apply(.location(.remove), to: [located])
        #expect(try read([url]).first?.gps == nil)
    }

    /// Every copy of the coordinates has to go, not only the one the app shows.
    @Test func removingTheLocationLeavesNoCoordinates() async throws {
        let photo = try makeJPEG("gps.jpg", taken: "2024:07:14 10:00:00")
        _ = try session.executeSync(["-overwrite_original", "-GPSLatitude=48.8", "-GPSLatitudeRef=N", "-GPSLongitude=2.2", "-GPSLongitudeRef=E",
            "-XMP-exif:GPSLatitude=48.8", "-XMP-exif:GPSLongitude=2.2", "-XMP-exif:GPSDestLatitude=48.8",
            "-XMP-iptcExt:LocationShownGPSLatitude=48.8", "-XMP-iptcExt:LocationShownCity=Paris", photo.path])
        let video = folder.appendingPathComponent("gps.mov")
        try await makeMovie(video)
        _ = try session.executeSync(["-overwrite_original", "-Keys:GPSCoordinates=48.8, 2.2", "-UserData:GPSCoordinates=48.8, 2.2",
            "-ItemList:GPSCoordinates=48.8, 2.2", "-Keys:LocationName=Home", "-XMP-exif:GPSLatitude=48.8",
            "-UserData:LocationInformation=Home Lat=48.8 Lon=2.2 Alt=0 Role=shooting Body=earth Notes=", video.path])
        for url in [photo, video] {
            let file = try #require(try read([url]).first)
            #expect(file.gps != nil)
            let (report, _) = await apply(.location(.remove), to: [file])
            #expect(report.failures.isEmpty)
            let left = try session.executeSync(["-G1", "-a", "-s", "-*GPS*", "-*Location*", url.path]).stdout
            #expect(!left.contains("GPS") && !left.contains("Home") && !left.contains("48"), "\(left)")
        }
        #expect(try session.executeSync(["-s3", "-XMP-iptcExt:LocationShownCity", photo.path]).stdout.contains("Paris"))
    }

    @Test func fileNamesWithLineBreaksWork() async throws {
        let odd = try makeJPEG("-line\nbreak\\.jpg", taken: "2020:01:01 10:00:00"), plain = try makeJPEG("plain.jpg", taken: "2020:01:01 10:00:00")
        let files = try await MetadataReader(session: session).read([odd, plain])
        #expect(files.allSatisfy { $0.readError == nil && $0.dates[.dateTaken]?.hour == 10 })
        let (report, _) = await apply(.shift(DateShift(hours: 1)), to: files, fields: [.dateTaken])
        #expect(report.failures.isEmpty)
        #expect(try read([odd]).first?.dates[.dateTaken]?.hour == 11)
    }

    @Test func readingSpeed() async throws {
        let first = try makeJPEG("s0.jpg", taken: "2020:01:01 10:00:00")
        var urls = [first]
        for index in 1..<640 {
            let url = folder.appendingPathComponent("s\(index).jpg")
            try FileManager.default.copyItem(at: first, to: url)
            urls.append(url)
        }
        _ = try await session.version()
        var count = 0
        let time = try await ContinuousClock().measure { count = try await MetadataReader(session: session).read(urls).count }
        #expect(count == 640)
        let alone = ContinuousClock().measure { _ = try? MetadataReader(session: session).readSync(urls) }
        print("PERF reading 640 photos: \(time), with one ExifTool \(alone)")
        let files = try read(Array(urls.prefix(60)))
        let writing = await ContinuousClock().measure { _ = await apply(.shift(DateShift(hours: 1)), to: files) }
        print("PERF changing 60 photos: \(writing)")
    }

    @Test func fillsMissingDateFromFileNameAndRenames() async throws {
        let url = try makeJPEG("IMG_20180102_030405.jpg", taken: nil)
        let (report, _) = await apply(.fromFilename(missingTime: .keepExisting), to: try read([url]), fields: [.dateTaken])
        #expect(report.failures.isEmpty)
        let file = try #require(try read([url]).first)
        #expect(file.dates[.dateTaken] == MetaDate(year: 2018, month: 1, day: 2, hour: 3, minute: 4, second: 5))

        let (renamed, _) = await apply(.rename(RenameSettings()), to: [file])
        #expect(renamed.renamed[url]?.lastPathComponent == "2018-01-02 03.04.05.jpg")
        let batch = try #require(renamed.batch)
        _ = store.undo(batch)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func updatesXMPSidecar() async throws {
        let url = try makeJPEG("d.jpg", taken: "2020:05:05 05:05:05")
        let sidecar = folder.appendingPathComponent("d.xmp")
        _ = try session.executeSync(["-o", sidecar.path, url.path])
        let files = try read([url])
        #expect(files.first?.sidecar?.lastPathComponent == "d.xmp")
        _ = await apply(.shift(DateShift(days: 1)), to: files, fields: [.dateTaken])
        let output = try session.executeSync(["-s3", "-XMP:DateTimeOriginal", sidecar.path])
        #expect(output.stdout.contains("2020:05:06 05:05:05"))
    }

    @Test func writesVideoDates() async throws {
        let url = folder.appendingPathComponent("e.mov")
        try await makeMovie(url)
        let files = try read([url])
        let target = MetaDate(year: 2015, month: 6, day: 7, hour: 8, minute: 9, second: 10, offsetSeconds: 0)
        let (report, _) = await apply(.setDate(target), to: files, fields: [.dateTaken])
        #expect(report.failures.isEmpty)
        let after = try #require(try read([url]).first)
        #expect(after.value(of: .dateTaken, zone: TimeZone(identifier: "UTC")!)?.sameWallClock(as: target) == true)
    }

    private func makeMovie(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32ARGB, nil, &buffer)
        for frame in 0..<3 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }
}
