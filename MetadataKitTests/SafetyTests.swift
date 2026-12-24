import Foundation
import Testing
@testable import MetadataKitCore

/// What happens when ExifTool hangs or dies, the app stops half-way, or files share names and sidecars.
/// A small Perl script stands in for ExifTool.
@Suite("Safety", .serialized)
final class SafetyTests {
    let dir: URL
    let store: BackupStore
    let session: ExifToolSession

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mk-safety-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = BackupStore(root: dir.appendingPathComponent("History"))
        let script = dir.appendingPathComponent("fake.pl")
        // Answers like ExifTool. A file called "hang" never gets an answer, "die" ends the process, "big" prints a lot.
        try Data("""
        $| = 1; my @args;
        while (my $line = <STDIN>) {
            chomp $line;
            if ($line =~ /^-execute(\\d+)/) {
                my $n = $1; my @files = grep { m{^/} } @args; my $write = grep { /^-overwrite/ } @args;
                for (@files) { sleep 60 if /hang/; if (/die/) { if ($write) { open F, ">", $_; print F "half"; close F } exit 3 } }
                if (grep { /big/ } @files) { print "x" x 1000, "\\n" for 1 .. 30000 }
                elsif ($write) {
                    for (@files) { open F, ">>", $_; print F "+"; close F }
                    print "    1 image files updated\\n";
                } else { print "[", join(",", map { "{\\"SourceFile\\":\\"$_\\",\\"EXIF:DateTimeOriginal\\":\\"2020:01:01 10:00:00\\"}" } @files), "]\\n" }
                print "{ready$n}\\n"; print STDERR "{ready$n}\\n"; @args = ();
            } elsif ($line eq "False") { exit 0 } else { push @args, $line }
        }
        """.utf8).write(to: script)
        session = ExifToolSession(exiftoolURL: script)
    }

    deinit {
        session.shutDown()
        try? FileManager.default.removeItem(at: dir)
    }

    private func make(_ name: String, _ contents: String? = nil) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data((contents ?? name).utf8).write(to: url)
        return url
    }

    private func text(_ name: String) -> String? { try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) }

    private func media(_ url: URL) -> MediaFile {
        var file = MediaFile(url: url, kind: .photo, dates: [.dateTaken: MetaDate(year: 2024, month: 1, day: 1)])
        file.sidecar = MediaFile.findSidecar(for: url)
        return file
    }

    private func write(_ plan: [PlannedChange], _ files: [MediaFile]) async -> WriteReport {
        await MetadataWriter(session: session, store: store).apply(
            plan, files: Dictionary(uniqueKeysWithValues: files.map { ($0.url, $0) }), action: .shift(DateShift(hours: 1)),
            options: WriteOptions(zoneIdentifier: "UTC"))
    }

    private func dated(_ url: URL) -> PlannedChange {
        var change = PlannedChange(url: url)
        change.dates[.dateTaken] = MetaDate(year: 2024, month: 1, day: 2)
        return change
    }

    private func renamed(_ url: URL, _ name: String) -> PlannedChange {
        var change = PlannedChange(url: url)
        change.newName = name
        return change
    }

    // MARK: ExifTool

    @Test func argumentsKeepOddNames() throws {
        #expect(try ExifToolSession.argumentLine("/a b/-x.jpg") == "/a b/-x.jpg")
        #expect(try ExifToolSession.argumentLine("/a\n-execute\\b\r\nc.jpg") == #"#[CSTR]/a\n-execute\\b\r\nc.jpg"#)
        #expect(try ExifToolSession.argumentLine("#x") == "#[CSTR]#x")
        #expect(throws: ExifToolError.self) { try ExifToolSession.argumentLine("a\0b") }
    }

    @Test func aTimeoutEndsTheProcessAndTheNextCommandWorks() throws {
        #expect(throws: ExifToolError.self) { try session.executeSync(["/hang"], timeout: 0.3) }
        let next = try session.executeSync(["/fine"], timeout: 5)
        #expect(next.stdout.contains("/fine") && !next.stdout.contains("hang"))
    }

    @Test func oneFileThatStopsExifToolDoesNotLoseTheOthers() async throws {
        let urls = try (0..<20).map { try make($0 == 7 ? "die.jpg" : "ok\($0).jpg") }
        let files = try await MetadataReader(session: session).read(urls)
        #expect(files.map(\.url) == urls)
        #expect(files.filter { $0.readError != nil }.map(\.name) == ["die.jpg"])
    }

    @Test func manyFilesAreReadInOrder() async throws {
        let urls = (0..<1_000).map { dir.appendingPathComponent("f\($0).jpg") }
        let files = try await MetadataReader(session: session).read(urls)
        #expect(files.map(\.url) == urls)
        #expect(files.allSatisfy { $0.dates[.dateTaken] != nil })
    }

    @Test func largeAnswersAreQuick() throws {
        let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
        let output = try session.executeSync(["/big"])
        #expect(output.stdout.utf8.count == 30_030_000)
        print("PERF 30 MB answer: \((clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 1_000_000) ms CPU")
    }

    // MARK: Changing

    @Test func aFailingSidecarStaysUndoable() async throws {
        let photo = try make("photo.jpg"), sidecar = try make("die.xmp")
        var file = media(photo)
        file.sidecar = sidecar
        let report = await write([dated(photo)], [file])
        #expect(report.failures.isEmpty && report.changed == [photo])
        #expect(report.warnings.count == 1)
        #expect(text("photo.jpg") == "photo.jpg+")
        #expect(text("die.xmp") == "die.xmp", "a half-written sidecar goes back")
        let batch = try #require(report.batch)
        #expect(store.undo(batch).failures.isEmpty)
        #expect(text("photo.jpg") == "photo.jpg")
    }

    @Test func aSidecarSharedByTwoFilesGoesBackToTheOriginal() async throws {
        let raw = try make("a.cr2"), jpeg = try make("a.jpg")
        _ = try make("a.xmp")
        let report = await write([dated(raw), dated(jpeg)], [media(raw), media(jpeg)])
        #expect(text("a.xmp") == "a.xmp++")
        _ = store.undo(try #require(report.batch))
        #expect(text("a.xmp") == "a.xmp")
    }

    @Test func aBatchThatStoppedHalfWayIsInHistory() async throws {
        let photo = try make("photo.jpg")
        let batch = ChangeBatch(title: "Interrupted")
        _ = try store.prepare(batch)
        var journal: BackupStore.Journal? = try store.startJournal(batch)
        var entry = BackupEntry(originalPath: photo.path, currentPath: photo.path)
        entry.backupFile = try store.backUp(photo, into: batch.id, index: 0)
        try journal?.add(entry)
        #expect(store.batches().isEmpty, "still being written")
        try Data("damaged".utf8).write(to: photo)
        withExtendedLifetime(journal) {}
        journal = nil
        let found = try #require(store.batches().first)
        #expect(found.title == "Interrupted" && found.canUndo)
        #expect(store.undo(found).failures.isEmpty)
        #expect(text("photo.jpg") == "photo.jpg")
        #expect(store.batches().first?.isUndone == true)
    }

    // MARK: Names

    @Test func renumberingWithSidecarsAndBack() async throws {
        let names = ["1.jpg", "2.jpg", "3.jpg"]
        let urls = try names.map { try make($0) }
        for name in ["1.xmp", "2.xmp", "3.xmp"] { _ = try make(name) }
        let files = urls.map(media)
        // 1→2, 2→3, 3→1: every new name is another file's old one.
        let report = await write([renamed(urls[0], "2.jpg"), renamed(urls[1], "3.jpg"), renamed(urls[2], "1.jpg")], files)
        #expect(report.failures.isEmpty && report.warnings.isEmpty)
        #expect(text("2.jpg") == "1.jpg" && text("3.jpg") == "2.jpg" && text("1.jpg") == "3.jpg")
        #expect(text("2.xmp") == "1.xmp" && text("3.xmp") == "2.xmp" && text("1.xmp") == "3.xmp")
        #expect(store.undo(try #require(report.batch)).failures.isEmpty)
        for name in names + ["1.xmp", "2.xmp", "3.xmp"] { #expect(text(name) == name) }
    }

    @Test func lettersOnlyRenameAndLongNames() async throws {
        let small = try make("photo.jpg")
        let long = try make(String(repeating: "写", count: 80) + ".jpg", "long")
        let report = await write([renamed(small, "PHOTO.jpg"), renamed(long, "short.jpg")], [media(small), media(long)])
        #expect(report.failures.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).contains("PHOTO.jpg"))
        #expect(store.undo(try #require(report.batch)).failures.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).contains("photo.jpg"))
        #expect(try String(contentsOf: long, encoding: .utf8) == "long")
        #expect(RenamePattern.sanitize(String(repeating: "写", count: 300)).utf8.count <= 200)
    }

    @Test func filesThatCannotGoBackCanBeTriedAgain() async throws {
        let a = try make("a.jpg"), b = try make("b.jpg")
        let report = await write([renamed(a, "x.jpg"), renamed(b, "y.jpg")], [media(a), media(b)])
        let batch = try #require(report.batch)
        _ = try make("a.jpg", "newcomer")
        #expect(store.undo(batch).failures.count == 1)
        #expect(text("a.jpg") == "newcomer" && text("b.jpg") == "b.jpg" && text("x.jpg") == "a.jpg")
        let rest = try #require(store.batches().first)
        #expect(rest.canUndo && rest.fileCount == 1)
        try FileManager.default.removeItem(at: a)
        #expect(store.undo(rest).failures.isEmpty)
        #expect(text("a.jpg") == "a.jpg")
        #expect(store.batches().first?.isUndone == true)
    }

    @Test func planningALargeRenameIsQuick() {
        let files = (0..<20_000).map { MediaFile(url: URL(fileURLWithPath: "/p/\($0 % 400)/IMG_\($0).jpg"), kind: .photo) }
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let plan = ChangePlanner.plan(files, action: .rename(RenameSettings(pattern: "Trip {####}")), options: WriteOptions()) { _ in [] }
        print("PERF plan rename 20,000: \((clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000) ms CPU")
        #expect(plan.allSatisfy { $0.newName != nil })
    }

    // MARK: Installing the tool

    @Test func installCommandQuotesThePath() {
        let script = ToolInstaller.appleScript(tool: #"/A "b"/it's/tool"#)
        #expect(script == #"do shell script "mkdir -p /usr/local/bin && ln -sf '/A \"b\"/it'\\''s/tool' /usr/local/bin/metadatakit" with administrator privileges"#)
        #expect(ToolInstaller.terminalCommand(tool: "/it's") == #"sudo ln -sf '/it'\''s' /usr/local/bin/metadatakit"#)
    }
}
