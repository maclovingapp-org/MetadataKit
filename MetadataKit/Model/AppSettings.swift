import Foundation
import MetadataKitCore
import Observation

/// Preferences, saved in the app's defaults. Settings and the Change inspector both edit them.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.askAboutSubfolders: true,
            Keys.includeSubfolders: true,
            Keys.confirmBeforeApplying: true,
            Keys.updateXMPAndIPTC: true,
            Keys.addMissingXMP: false,
            Keys.updateSidecars: true,
            Keys.keepBackups: true,
            Keys.backupDays: 30,
            Keys.zoneIdentifier: "",
            Keys.defaultFields: DateField.allCases.map(\.rawValue),
            Keys.renamePattern: RenamePattern.defaultPattern,
        ])
        askAboutSubfolders = defaults.bool(forKey: Keys.askAboutSubfolders)
        includeSubfolders = defaults.bool(forKey: Keys.includeSubfolders)
        confirmBeforeApplying = defaults.bool(forKey: Keys.confirmBeforeApplying)
        updateXMPAndIPTC = defaults.bool(forKey: Keys.updateXMPAndIPTC)
        addMissingXMP = defaults.bool(forKey: Keys.addMissingXMP)
        updateSidecars = defaults.bool(forKey: Keys.updateSidecars)
        keepBackups = defaults.bool(forKey: Keys.keepBackups)
        backupDays = defaults.integer(forKey: Keys.backupDays)
        zoneIdentifier = defaults.string(forKey: Keys.zoneIdentifier) ?? ""
        let raw = defaults.stringArray(forKey: Keys.defaultFields) ?? []
        defaultFields = Set(raw.compactMap(DateField.init(rawValue:)))
        renamePattern = defaults.string(forKey: Keys.renamePattern) ?? RenamePattern.defaultPattern
    }

    enum Keys {
        static let askAboutSubfolders = "askAboutSubfolders"
        static let includeSubfolders = "includeSubfolders"
        static let confirmBeforeApplying = "confirmBeforeApplying"
        static let updateXMPAndIPTC = "updateXMPAndIPTC"
        static let addMissingXMP = "addMissingXMP"
        static let updateSidecars = "updateSidecars"
        static let keepBackups = "keepBackups"
        static let backupDays = "backupDays"
        static let zoneIdentifier = "zoneIdentifier"
        static let defaultFields = "defaultFields"
        static let renamePattern = "renamePattern"
    }

    /// Ask whether to include subfolders each time a folder is added.
    var askAboutSubfolders: Bool { didSet { defaults.set(askAboutSubfolders, forKey: Keys.askAboutSubfolders) } }
    /// The last answer (and the answer used when not asking).
    var includeSubfolders: Bool { didSet { defaults.set(includeSubfolders, forKey: Keys.includeSubfolders) } }
    var confirmBeforeApplying: Bool { didSet { defaults.set(confirmBeforeApplying, forKey: Keys.confirmBeforeApplying) } }
    var updateXMPAndIPTC: Bool { didSet { defaults.set(updateXMPAndIPTC, forKey: Keys.updateXMPAndIPTC) } }
    var addMissingXMP: Bool { didSet { defaults.set(addMissingXMP, forKey: Keys.addMissingXMP) } }
    var updateSidecars: Bool { didSet { defaults.set(updateSidecars, forKey: Keys.updateSidecars) } }
    var keepBackups: Bool { didSet { defaults.set(keepBackups, forKey: Keys.keepBackups) } }
    var backupDays: Int { didSet { defaults.set(backupDays, forKey: Keys.backupDays) } }
    /// Empty means the Mac's own time zone.
    var zoneIdentifier: String { didSet { defaults.set(zoneIdentifier, forKey: Keys.zoneIdentifier) } }
    /// The date fields a new change starts with.
    var defaultFields: Set<DateField> {
        didSet { defaults.set(defaultFields.map(\.rawValue).sorted(), forKey: Keys.defaultFields) }
    }
    var renamePattern: String { didSet { defaults.set(renamePattern, forKey: Keys.renamePattern) } }

    var zone: TimeZone { zoneIdentifier.isEmpty ? .current : TimeZone(identifier: zoneIdentifier) ?? .current }

    func writeOptions(fields: Set<DateField>) -> WriteOptions {
        WriteOptions(fields: fields, updateXMPAndIPTC: updateXMPAndIPTC, addMissingXMP: addMissingXMP,
                     updateSidecars: updateSidecars, keepBackups: keepBackups, zoneIdentifier: zone.identifier)
    }
}
