import Foundation

/// What one file will look like after a batch: its new dates, location or name. Nothing is written yet.
public struct PlannedChange: Identifiable, Hashable, Sendable {
    public var url: URL
    public var dates: [DateField: MetaDate] = [:]
    public var location: LocationChange?
    public var newName: String?
    /// Why the file is left alone, if it is.
    public var problem: String?
    /// Fields that couldn't change (for example a missing date to shift), with the reason.
    public var skippedFields: [DateField: String] = [:]

    public var id: URL { url }

    public init(url: URL) {
        self.url = url
    }

    public var isEmpty: Bool { dates.isEmpty && location == nil && newName == nil }
}

/// Works out each file's new values for an action. Pure: reads nothing from disk except, for renames, which
/// names are already used in each folder.
public enum ChangePlanner {
    public static func plan(_ files: [MediaFile], action: ChangeAction, options: WriteOptions,
                            existingNames: (URL) -> Set<String> = ChangePlanner.namesInFolder) -> [PlannedChange] {
        let zone = options.zone
        switch action {
        case let .rename(settings):
            return planRename(files, settings: settings, zone: zone, existingNames: existingNames)
        case let .location(change):
            return files.map { file in
                var change2 = PlannedChange(url: file.url)
                if !file.isWritable {
                    change2.problem = "Metadata Kit can't write to this format."
                } else if case .remove = change, file.gps == nil {
                    change2.problem = "No location to remove."
                } else {
                    change2.location = change
                }
                return change2
            }
        case let .sequence(start, interval, order):
            let ordered = orderedForSequence(files, order: order)
            var index: [URL: Int] = [:]
            for (i, file) in ordered.enumerated() { index[file.url] = i }
            return files.map { file in
                let i = index[file.url] ?? 0
                return planDates(file, options: options) { _ in
                    .success(start.adding(seconds: i * interval))
                }
            }
        default:
            return files.map { file in
                planDates(file, options: options) { field in newValue(for: field, of: file, action: action, zone: zone) }
            }
        }
    }

    // MARK: - Dates

    enum Outcome {
        case success(MetaDate)
        case skip(String)
    }

    static func newValue(for field: DateField, of file: MediaFile, action: ChangeAction, zone: TimeZone) -> Outcome {
        let current = file.value(of: field, zone: zone)
        switch action {
        case let .setDate(date):
            return .success(keepingOffset(date, from: current ?? file.dates[.dateTaken]))
        case let .shift(shift):
            guard let current else { return .skip("No \(field.title) to shift.") }
            return .success(current.shifted(by: shift))
        case let .fromFilename(missingTime):
            guard let match = FilenameDateParser.parse(file.name, zone: zone) else {
                return .skip("No date in the file name.")
            }
            var date = match.date
            if !match.hasTime {
                switch missingTime {
                case .keepExisting:
                    if let time = current ?? file.dates[.dateTaken] {
                        date.hour = time.hour
                        date.minute = time.minute
                        date.second = time.second
                    }
                case .midnight: break
                case .noon: date.hour = 12
                }
            }
            return .success(keepingOffset(date, from: current ?? file.dates[.dateTaken]))
        case let .copyField(source):
            guard source != field else { return .skip("Same field.") }
            guard let value = file.value(of: source, zone: zone) else { return .skip("No \(source.title) to copy.") }
            return .success(value)
        case let .timeZone(change):
            guard !field.isFileSystem else { return .skip("Finder dates are moments in time and have no time zone.") }
            guard let current else { return .skip("No \(field.title).") }
            switch change {
            case let .setOffset(offset): return .success(current.withOffset(offset))
            case let .convert(offset):
                let assumed = zone.secondsFromGMT(for: current.instant(fallbackZone: zone))
                return .success(current.converted(toOffset: offset, assumingOffset: assumed))
            case .remove:
                guard current.offsetSeconds != nil else { return .skip("No time zone to remove.") }
                return .success(current.withOffset(nil))
            case let .setZone(identifier):
                guard let target = TimeZone(identifier: identifier) else { return .skip("Unknown time zone.") }
                let offset = target.secondsFromGMT(for: current.withOffset(nil).instant(fallbackZone: target))
                return .success(current.withOffset(offset))
            case let .convertZone(identifier):
                guard let target = TimeZone(identifier: identifier) else { return .skip("Unknown time zone.") }
                let instant = current.instant(fallbackZone: zone)
                let assumed = zone.secondsFromGMT(for: instant)
                return .success(current.converted(toOffset: target.secondsFromGMT(for: instant), assumingOffset: assumed))
            }
        case .sequence, .location, .rename:
            return .skip("")
        }
    }

    /// A date without an offset takes the file's existing one, so setting "10:15" doesn't drop "+02:00".
    static func keepingOffset(_ date: MetaDate, from existing: MetaDate?) -> MetaDate {
        guard date.offsetSeconds == nil, let offset = existing?.offsetSeconds else { return date }
        return date.withOffset(offset)
    }

    static func planDates(_ file: MediaFile, options: WriteOptions, value: (DateField) -> Outcome) -> PlannedChange {
        var change = PlannedChange(url: file.url)
        let fields = DateField.allCases.filter { options.fields.contains($0) }
        guard !fields.isEmpty else {
            change.problem = "No dates selected."
            return change
        }
        for field in fields {
            if !field.isFileSystem && !file.isWritable {
                change.skippedFields[field] = "Metadata Kit can't write to this format."
                continue
            }
            if !field.isFileSystem && file.readError != nil {
                change.skippedFields[field] = "ExifTool couldn't read this file."
                continue
            }
            switch value(field) {
            case let .success(date):
                let current = file.value(of: field, zone: options.zone)
                if let current, current.sameWallClock(as: date), current.offsetSeconds == date.offsetSeconds,
                   current.subsecond == date.subsecond || field.isFileSystem {
                    continue // already this value
                }
                change.dates[field] = date
            case let .skip(reason):
                if !reason.isEmpty { change.skippedFields[field] = reason }
            }
        }
        if change.dates.isEmpty {
            change.problem = change.skippedFields.values.first ?? "Already has these dates."
        }
        return change
    }

    static func orderedForSequence(_ files: [MediaFile], order: SequenceOrder) -> [MediaFile] {
        switch order {
        case .listed: files
        case .name: files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .dateTaken:
            files.enumerated().sorted { a, b in
                switch (a.element.dates[.dateTaken], b.element.dates[.dateTaken]) {
                case let (x?, y?): x == y ? a.offset < b.offset : x < y
                case (nil, nil): a.offset < b.offset
                case (_?, nil): true
                case (nil, _?): false
                }
            }.map(\.element)
        }
    }

    // MARK: - Rename

    public static func namesInFolder(_ folder: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.map { $0.lowercased() })
    }

    static func planRename(_ files: [MediaFile], settings: RenameSettings, zone: TimeZone,
                           existingNames: (URL) -> Set<String>) -> [PlannedChange] {
        var takenByFolder: [URL: Set<String>] = [:]
        // Names leaving their folder in this batch become free for the others.
        let renaming = Set(files.map { $0.url.lastPathComponent.lowercased() })
        var result: [PlannedChange] = []
        for (index, file) in files.enumerated() {
            var change = PlannedChange(url: file.url)
            let date = file.value(of: settings.dateField, zone: zone)
            if RenamePattern.usesDate(settings.pattern) && date == nil {
                change.problem = "No \(settings.dateField.title) to name it by."
                result.append(change)
                continue
            }
            let folder = file.url.deletingLastPathComponent()
            if takenByFolder[folder] == nil {
                let inFolder = Set(files.filter { $0.url.deletingLastPathComponent() == folder }
                    .map { $0.url.lastPathComponent.lowercased() })
                takenByFolder[folder] = existingNames(folder).subtracting(inFolder.intersection(renaming))
            }
            let base = RenamePattern.render(settings.pattern, date: date, originalName: file.name,
                                            camera: file.details.camera, index: index)
            let ext = file.url.pathExtension
            let name = RenamePattern.uniqueName(base: base, ext: ext, taken: takenByFolder[folder] ?? [])
            takenByFolder[folder, default: []].insert(name.lowercased())
            if name == file.name {
                change.problem = "Already has this name."
            } else {
                change.newName = name
            }
            result.append(change)
        }
        return result
    }
}
