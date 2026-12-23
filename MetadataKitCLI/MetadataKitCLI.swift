import ArgumentParser
import Foundation
import MetadataKitCore

// `metadatakit`: the same engine as the app, for scripts. Every change is planned first, can be previewed
// with --dry-run, and is kept in the app's History so it can be undone from either side.

@main
struct MetadataKitCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "metadatakit",
        abstract: "Change the dates, time zone, location and names of photos and videos.",
        discussion: """
        Dates are written to EXIF, XMP, IPTC and QuickTime metadata and to the Finder dates. Originals are kept \
        in Metadata Kit's History, so `metadatakit undo` (or History in the app) puts them back.

        Fields: taken, digitized, modified, created, file-modified.
        """,
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0",
        subcommands: [Show.self, SetDate.self, Shift.self, Sequence.self, FromFilename.self, Copy.self,
                      TimeZoneCommand.self, GPS.self, Rename.self, ApplyPreset.self, History.self, Undo.self]
    )
}

// MARK: - Shared options

struct InputOptions: ParsableArguments {
    @Argument(help: "Files or folders.", completion: .file())
    var paths: [String]

    @Flag(name: [.short, .long], help: "Include files in subfolders.")
    var recursive = false

    func urls() throws -> [URL] {
        let given = paths.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL }
        for url in given where !FileManager.default.fileExists(atPath: url.path) {
            throw ValidationError("No such file or folder: \(url.path)")
        }
        let found = FileScanner.scan(given, recursive: recursive)
        guard !found.isEmpty else { throw ValidationError("No photos or videos found.") }
        return found
    }
}

struct WriteFlags: ParsableArguments {
    @Option(name: .long, help: "Fields to change, comma separated (default: all). taken, digitized, modified, created, file-modified.")
    var fields: String?

    @Flag(name: [.short, .customLong("dry-run")], help: "Show what would change without writing anything.")
    var dryRun = false

    @Flag(name: .customLong("no-xmp"), help: "Leave XMP and IPTC dates alone.")
    var noXMP = false

    @Flag(name: .customLong("add-xmp"), help: "Add XMP dates to files that have none.")
    var addXMP = false

    @Flag(name: .customLong("no-sidecars"), help: "Leave .xmp sidecar files alone.")
    var noSidecars = false

    @Flag(name: .customLong("no-backup"), help: "Don't keep originals (the change can't be undone).")
    var noBackup = false

    @Option(name: .long, help: "Time zone for dates without one, e.g. Europe/Paris (default: this Mac's).")
    var zone: String?

    @Flag(name: .long, help: "Print the result as JSON.")
    var json = false

    func options() throws -> WriteOptions {
        var set = Set(DateField.allCases)
        if let fields {
            set = []
            for name in fields.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !name.isEmpty {
                guard let field = DateField(cliName: name) else { throw ValidationError("Unknown field: \(name)") }
                set.insert(field)
            }
            guard !set.isEmpty else { throw ValidationError("--fields names no field.") }
        }
        if let zone, TimeZone(identifier: zone) == nil { throw ValidationError("Unknown time zone: \(zone)") }
        return WriteOptions(fields: set, updateXMPAndIPTC: !noXMP, addMissingXMP: addXMP, updateSidecars: !noSidecars,
                            keepBackups: !noBackup, zoneIdentifier: zone ?? TimeZone.current.identifier)
    }
}

// MARK: - Engine

enum Engine {
    static func session() throws -> ExifToolSession {
        do { return try ExifToolSession.bundled() } catch {
            throw CLIError("ExifTool isn't available: \(error.localizedDescription)")
        }
    }

    static func read(_ urls: [URL], session: ExifToolSession) async throws -> [MediaFile] {
        try await MetadataReader(session: session).read(urls)
    }

    /// Plans the change, prints it, and writes it unless this is a dry run.
    static func run(_ action: ChangeAction, input: InputOptions, flags: WriteFlags) async throws {
        let options = try flags.options()
        let session = try session()
        defer { session.shutDown() }
        let files = try await read(try input.urls(), session: session)
        let plan = ChangePlanner.plan(files, action: action, options: options)
        let byURL = Dictionary(files.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        let work = plan.filter { $0.problem == nil && !$0.isEmpty }

        if flags.dryRun || work.isEmpty {
            Output.plan(plan, files: byURL, options: options, json: flags.json)
            if !flags.json { print(work.isEmpty ? "Nothing to change." : "Dry run: nothing was written.") }
            return
        }
        let report = await MetadataWriter(session: session, store: BackupStore())
            .apply(plan, files: byURL, action: action, options: options, origin: "cli")
        Output.report(report, json: flags.json)
        if !report.failures.isEmpty { throw ExitCode(1) }
    }
}

struct CLIError: LocalizedError, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
    var errorDescription: String? { description }
}

enum Output {
    static func plan(_ plan: [PlannedChange], files: [URL: MediaFile], options: WriteOptions, json: Bool) {
        if json {
            let rows: [[String: Any]] = plan.map { change in
                var row: [String: Any] = ["file": change.url.path]
                var dates: [String: String] = [:]
                for (field, date) in change.dates { dates[field.cliName] = date.exifStringWithOffset }
                row["dates"] = dates
                if let name = change.newName { row["newName"] = name }
                if let problem = change.problem { row["skipped"] = problem }
                if let location = change.location {
                    switch location {
                    case let .set(coordinate): row["gps"] = coordinate.text
                    case .remove: row["gps"] = NSNull()
                    }
                }
                return row
            }
            printJSON(rows)
            return
        }
        for change in plan {
            print(change.url.lastPathComponent)
            if let problem = change.problem { print("  skipped: \(problem)"); continue }
            let file = files[change.url]
            for field in DateField.allCases {
                guard let new = change.dates[field] else { continue }
                let old = file?.value(of: field, zone: options.zone).map(DateText.medium) ?? "none"
                print("  \(field.title): \(old) → \(DateText.medium(new))")
            }
            if let name = change.newName { print("  Name: → \(name)") }
            if let location = change.location {
                switch location {
                case let .set(coordinate): print("  Location: → \(coordinate.text)")
                case .remove: print("  Location: removed")
                }
            }
            for (field, reason) in change.skippedFields.sorted(by: { $0.key.title < $1.key.title }) {
                print("  \(field.title) unchanged: \(reason)")
            }
        }
    }

    static func report(_ report: WriteReport, json: Bool) {
        if json {
            var result: [String: Any] = [
                "changed": report.changed.map(\.path),
                "renamed": Dictionary(uniqueKeysWithValues: report.renamed.map { ($0.key.path, $0.value.path) }),
                "failures": report.failures.map { ["file": $0.url.path, "reason": $0.reason] },
            ]
            if let batch = report.batch { result["batch"] = batch.id.uuidString }
            printJSON(result)
            return
        }
        print("Changed \(report.changed.count) file\(report.changed.count == 1 ? "" : "s").")
        for failure in report.failures { print("Failed: \(failure.url.lastPathComponent): \(failure.reason)") }
        for warning in report.warnings { print("Warning: \(warning.url.lastPathComponent): \(warning.message)") }
        if let batch = report.batch, batch.canUndo {
            print("Undo with: metadatakit undo \(batch.id.uuidString.prefix(8).lowercased())")
        }
    }

    static func printJSON(_ value: Any) {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        print(text)
    }
}

func parseDate(_ text: String) throws -> MetaDate {
    guard let date = MetaDate(exifString: text) else {
        throw ValidationError("Can't read the date \"\(text)\". Use 2024-03-14 10:15:00, optionally with +02:00.")
    }
    return date
}

// MARK: - Commands

struct Show: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show the dates, time zone and location of files.")
    @OptionGroup var input: InputOptions
    @Flag(name: .long, help: "Print the result as JSON.") var json = false
    @Flag(name: .long, help: "Only list files with no Date Taken or with dates that disagree.") var attention = false

    func run() async throws {
        let session = try Engine.session()
        defer { session.shutDown() }
        var files = try await Engine.read(try input.urls(), session: session)
        if attention { files = files.filter(\.needsAttention) }
        if json {
            Output.printJSON(files.map { file -> [String: Any] in
                var row: [String: Any] = ["file": file.url.path, "kind": file.kind.rawValue]
                var dates: [String: String] = [:]
                for field in DateField.allCases { if let date = file.value(of: field) { dates[field.cliName] = date.exifStringWithOffset } }
                row["dates"] = dates
                if let gps = file.gps { row["gps"] = gps.text }
                if let error = file.readError { row["error"] = error }
                let conflicts = file.conflictingFields()
                if !conflicts.isEmpty { row["conflicts"] = conflicts.map(\.cliName) }
                return row
            })
            return
        }
        for file in files {
            print(file.url.lastPathComponent)
            if let error = file.readError { print("  error: \(error)"); continue }
            let conflicts = Set(file.conflictingFields())
            for field in DateField.allCases {
                let text = file.value(of: field).map(DateText.medium) ?? "none"
                print("  \(field.title): \(text)\(conflicts.contains(field) ? "  (copies disagree)" : "")")
            }
            if let gps = file.gps { print("  Location: \(gps.text)") }
        }
    }
}

struct SetDate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "set", abstract: "Set one date and time on every file.")
    @Argument(help: "The date, e.g. \"2024-03-14 10:15:00\" or \"2024-03-14 10:15:00+02:00\".") var date: String
    @OptionGroup var input: InputOptions
    @OptionGroup var flags: WriteFlags

    func run() async throws {
        try await Engine.run(.setDate(try parseDate(date)), input: input, flags: flags)
    }
}

struct Shift: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Move dates forward or back, e.g. to fix a camera clock.",
        discussion: "Examples: --by +3h, --by -1d, --by +1y2mo, --by -0:30, --by +1:02:03, --by 2w.")
    @Option(name: .long, parsing: .unconditional, help: "The shift, e.g. +3h or -1d2h30m.") var by: String
    @OptionGroup var input: InputOptions
    @OptionGroup var flags: WriteFlags

    func run() async throws {
        guard let shift = DateShift(parsing: by), !shift.isZero else {
            throw ValidationError("Can't read the shift \"\(by)\". Try +3h, -1d or -0:30.")
        }
        try await Engine.run(.shift(shift), input: input, flags: flags)
    }
}

struct Sequence: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Give files dates in order, a fixed time apart (for scans).")
    @Option(name: .long, help: "The first file's date.") var start: String
    @Option(name: .long, help: "Seconds between files (default 60).") var interval = 60
    @Option(name: .long, help: "Order: listed, name or date-taken (default name).") var order = "name"
    @OptionGroup var input: InputOptions
    @OptionGroup var flags: WriteFlags

    func run() async throws {
        let orders: [String: SequenceOrder] = ["listed": .listed, "name": .name, "date-taken": .dateTaken]
        guard let sequenceOrder = orders[order] else { throw ValidationError("--order must be listed, name or date-taken.") }
        guard interval != 0 else { throw ValidationError("--interval can't be 0.") }
        try await Engine.run(.sequence(start: try parseDate(start), intervalSeconds: interval, order: sequenceOrder),
                             input: input, flags: flags)
    }
}

struct FromFilename: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "from-filename",
        abstract: "Read dates from file names such as IMG_20190314_101500.jpg.")
    @Option(name: .long, help: "Time for names with only a date: keep, midnight or noon (default keep).")
    var missingTime = "keep"
    @OptionGroup var input: InputOptions
    @OptionGroup var flags: WriteFlags

    func run() async throws {
        let rules: [String: MissingTimeRule] = ["keep": .keepExisting, "midnight": .midnight, "noon": .noon]
        guard let rule = rules[missingTime] else { throw ValidationError("--missing-time must be keep, midnight or noon.") }
        try await Engine.run(.fromFilename(missingTime: rule), input: input, flags: flags)
    }
}

struct Copy: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Copy one date to the others, e.g. Date Taken to the Finder dates.",
        discussion: "Example: metadatakit copy --from taken --fields created,file-modified ~/Pictures/Trip")
    @Option(name: .long, help: "The date to copy: taken, digitized, modified, created or file-modified.") var from: String
    @OptionGroup var input: InputOptions
    @OptionGroup var flags: WriteFlags

    func run() async throws {
        guard let field = DateField(cliName: from) else { throw ValidationError("Unknown field: \(from)") }
        try await Engine.run(.copyField(from: field), input: input, flags: flags)
    }
}

struct TimeZoneCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "timezone",
        abstract: "Set, convert or remove the time zone stored with the dates.",
        discussion: """
        --set keeps the clock time and records the zone. --convert keeps the moment and changes the clock time.
        Give an offset (+02:00) or a zone name (Europe/Paris).
        """)
    @Option(name: .long, help: "Record this zone, keeping the clock time.") var set: String?
    @Option(name: .long, help: "Convert the clock time to this zone.") var convert: String?
    @Flag(name: .long, help: "Remove the stored zone.") var remove = false
    @OptionGroup var input: InputOptions
    @OptionGroup var flags: WriteFlags

    func run() async throws {
        let given = [set != nil, convert != nil, remove].filter { $0 }.count
        guard given == 1 else { throw ValidationError("Give exactly one of --set, --convert or --remove.") }
        let change: TimeZoneChange
        if remove {
            change = .remove
        } else if let set {
            change = try Self.zone(set, offset: TimeZoneChange.setOffset, named: TimeZoneChange.setZone)
        } else {
            change = try Self.zone(convert ?? "", offset: TimeZoneChange.convert, named: TimeZoneChange.convertZone)
        }
        try await Engine.run(.timeZone(change), input: input, flags: flags)
    }

    static func zone(_ text: String, offset: (Int) -> TimeZoneChange, named: (String) -> TimeZoneChange) throws -> TimeZoneChange {
        if let seconds = MetaDate.parseOffset(text) { return offset(seconds) }
        if TimeZone(identifier: text) != nil { return named(text) }
        throw ValidationError("Can't read the time zone \"\(text)\". Use +02:00 or a name such as Europe/Paris.")
    }
}

struct GPS: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "gps", abstract: "Set or remove the location.")
    @Option(name: .long, help: "Coordinates, e.g. \"48.8584, 2.2945\" or \"48.8584 N, 2.2945 E\".") var set: String?
    @Flag(name: .long, help: "Remove the location.") var remove = false
    @OptionGroup var input: InputOptions
    @OptionGroup var flags: WriteFlags

    func run() async throws {
        let change: LocationChange
        switch (set, remove) {
        case (nil, true): change = .remove
        case let (text?, false):
            guard let coordinate = GPSCoordinate(parsing: text) else { throw ValidationError("Can't read the coordinates \"\(text)\".") }
            change = .set(coordinate)
        default: throw ValidationError("Give either --set or --remove.")
        }
        try await Engine.run(.location(change), input: input, flags: flags)
    }
}

struct Rename: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Rename files from their dates.",
        discussion: """
        Tokens: {yyyy} {yy} {MM} {MMM} {dd} {HH} {mm} {ss} {name} {camera} {n} {nnn}.
        Default: {yyyy}-{MM}-{dd} {HH}.{mm}.{ss}
        """)
    @Option(name: .long, help: "The name pattern.") var pattern = RenamePattern.defaultPattern
    @Option(name: .long, help: "The date to use (default taken).") var date = "taken"
    @OptionGroup var input: InputOptions
    @OptionGroup var flags: WriteFlags

    func run() async throws {
        guard let field = DateField(cliName: date) else { throw ValidationError("Unknown field: \(date)") }
        try await Engine.run(.rename(RenameSettings(pattern: pattern, dateField: field)), input: input, flags: flags)
    }
}

struct ApplyPreset: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "preset", abstract: "Apply a preset saved in the app.")
    @Argument(help: "The preset's name. Run with --list to see them.") var name: String?
    @Flag(name: .long, help: "List saved presets.") var list = false
    @Option(name: .long, parsing: .remaining, help: "Files or folders.") var paths: [String] = []
    @Flag(name: [.short, .long], help: "Include files in subfolders.") var recursive = false
    @Flag(name: [.short, .customLong("dry-run")], help: "Show what would change without writing anything.") var dryRun = false
    @Flag(name: .long, help: "Print the result as JSON.") var json = false

    func run() async throws {
        let presets = PresetStore.load()
        if list || name == nil {
            if presets.isEmpty { print("No presets. Save one in the app from the Change panel.") }
            for preset in presets { print("\(preset.name): \(preset.action.summary)") }
            return
        }
        guard let preset = presets.first(where: { $0.name.localizedCaseInsensitiveCompare(name ?? "") == .orderedSame }) else {
            throw ValidationError("No preset named \"\(name ?? "")\".")
        }
        guard !paths.isEmpty else { throw ValidationError("Give files or folders after --paths.") }
        var input = InputOptions()
        input.paths = paths
        input.recursive = recursive
        var flags = WriteFlags()
        flags.fields = preset.fields.map(\.cliName).joined(separator: ",")
        flags.dryRun = dryRun
        flags.json = json
        try await Engine.run(preset.action, input: input, flags: flags)
    }
}

struct History: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List changes that can be undone.")
    @Flag(name: .long, help: "Print the result as JSON.") var json = false

    func run() async throws {
        let batches = BackupStore().batches()
        if json {
            let formatter = ISO8601DateFormatter()
            Output.printJSON(batches.map { batch -> [String: Any] in
                var row: [String: Any] = ["id": batch.id.uuidString, "date": formatter.string(from: batch.date),
                                          "title": batch.title, "files": batch.entries.count, "from": batch.origin]
                if let undone = batch.undoneAt { row["undone"] = formatter.string(from: undone) }
                return row
            })
            return
        }
        if batches.isEmpty { print("No changes in History."); return }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        for batch in batches {
            let state = batch.undoneAt != nil ? "undone" : (batch.canUndo ? "can undo" : "no originals")
            print("\(batch.id.uuidString.prefix(8).lowercased())  \(formatter.string(from: batch.date))  "
                  + "\(batch.title), \(batch.entries.count) file\(batch.entries.count == 1 ? "" : "s") (\(state))")
        }
    }
}

struct Undo: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Put back the originals of a change.")
    @Argument(help: "The change's id from `metadatakit history` (the first characters are enough). Default: the latest.")
    var id: String?

    func run() async throws {
        let store = BackupStore()
        let batches = store.batches()
        let match: ChangeBatch?
        if let id {
            let candidates = batches.filter { $0.id.uuidString.lowercased().hasPrefix(id.lowercased()) }
            guard candidates.count < 2 else { throw ValidationError("\"\(id)\" matches more than one change.") }
            match = candidates.first
        } else {
            match = batches.first { $0.canUndo }
        }
        guard let batch = match else { throw ValidationError(id == nil ? "Nothing to undo." : "No change with id \(id ?? "").") }
        guard batch.canUndo else { throw ValidationError("That change was already undone or has no originals.") }
        let report = store.undo(batch)
        print("Restored \(report.restored.count) file\(report.restored.count == 1 ? "" : "s") (\(batch.title)).")
        for failure in report.failures { print("Failed: \(failure.path): \(failure.reason)") }
        if !report.failures.isEmpty { throw ExitCode(1) }
    }
}
