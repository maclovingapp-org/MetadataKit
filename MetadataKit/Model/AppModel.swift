import AppKit
import MetadataKitCore
import Observation
import SwiftUI

enum SidebarItem: Hashable {
    case all
    case attention
    case kind(MediaKind)
    case source(URL)
    case history
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case change, dates, info
    var id: String { rawValue }
    var title: String {
        switch self {
        case .change: "Change"
        case .dates: "Dates"
        case .info: "Info"
        }
    }
    var symbol: String {
        switch self {
        case .change: "slider.horizontal.3"
        case .dates: "calendar"
        case .info: "info.circle"
        }
    }
}

/// One table row: the file, its planned change, and the keys the table sorts by.
struct FileRow: Identifiable, Hashable {
    let file: MediaFile
    let change: PlannedChange?
    let isTarget: Bool

    var id: URL { file.url }
    var name: String { file.name }
    var takenKey: Double { file.dates[.dateTaken]?.displayDate.timeIntervalSince1970 ?? -.infinity }
    var createdKey: Double { file.fileCreated?.timeIntervalSince1970 ?? -.infinity }
    var afterKey: String { change.map { FileRow.afterText($0) } ?? "" }
    var kindKey: String { file.kind.rawValue }

    /// `compact` drops the seconds, for the table column; tooltips and VoiceOver use the full text.
    static func afterText(_ change: PlannedChange, compact: Bool = false) -> String {
        if let problem = change.problem { return problem }
        if let name = change.newName { return name }
        switch change.location {
        case let .set(c)?: return c.text
        case .remove?: return "No location"
        case nil: break
        }
        for field in DateField.allCases {
            if let date = change.dates[field] { return compact ? DateText.short(date) : DateText.medium(date) }
        }
        return ""
    }
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    var message: String
    var batchID: UUID?
    var failures: [String] = []
}

struct ImportRequest: Identifiable {
    let id = UUID()
    var urls: [URL]
}

@MainActor
@Observable
final class AppModel {
    let settings: AppSettings
    let store: BackupStore
    let session: ExifToolSession?
    /// Why ExifTool can't be used, shown in the window.
    private(set) var engineError: String?

    // Files
    private(set) var files: [MediaFile] = []
    /// Folders (and the folders of single files) that were added, for the sidebar.
    private(set) var sources: [URL] = []

    // Navigation and selection
    var sidebar: SidebarItem = .all { didSet { if sidebar != oldValue { selection = []; refresh() } } }
    var search = "" { didSet { if search != oldValue { refresh() } } }
    var selection: Set<URL> = [] { didSet { if selection != oldValue { refreshPlan() } } }
    var sortOrder: [KeyPathComparator<FileRow>] = [] { didSet { refresh() } }
    var inspectorVisible = true
    var inspectorTab: InspectorTab = .change

    // The change being prepared
    var draft: ChangeDraft { didSet { if draft != oldValue { refreshPlan() } } }
    private(set) var rows: [FileRow] = []
    private(set) var plan: [URL: PlannedChange] = [:]
    private(set) var draftError: String?

    // Work in progress
    private(set) var loading: (done: Int, total: Int)?
    private(set) var applying: (done: Int, total: Int)?
    private(set) var isUndoing = false
    /// Files are being changed; quitting waits for this.
    var isWriting: Bool { applying != nil || isUndoing }
    var importRequest: ImportRequest?
    var confirmingApply = false
    var toast: Toast?
    var failureDetails: [String]?
    private(set) var history: [ChangeBatch] = []
    var presets: [Preset] = PresetStore.load() { didSet { PresetStore.save(presets) } }

    init(settings: AppSettings = .shared, store: BackupStore = BackupStore()) {
        self.settings = settings
        self.store = store
        do {
            session = try ExifToolSession.bundled()
        } catch {
            session = nil
            engineError = error.localizedDescription
        }
        var draft = ChangeDraft()
        draft.fields = settings.defaultFields
        draft.renamePattern = settings.renamePattern
        self.draft = draft
        reloadHistory()
    }

    // MARK: - Derived lists

    /// Files in the current sidebar section and search, in table order.
    var visibleFiles: [MediaFile] { rows.map(\.file) }

    /// The files a change applies to: the selection, or everything listed when nothing is selected.
    var targets: [MediaFile] {
        selection.isEmpty ? visibleFiles : visibleFiles.filter { selection.contains($0.url) }
    }

    var selectedFiles: [MediaFile] { visibleFiles.filter { selection.contains($0.url) } }

    var plannedChanges: [PlannedChange] { targets.compactMap { plan[$0.url] } }
    var changeCount: Int { plannedChanges.filter { $0.problem == nil && !$0.isEmpty }.count }
    var skippedCount: Int { plannedChanges.filter { $0.problem != nil }.count }
    var canApply: Bool { changeCount > 0 && applying == nil && session != nil && sidebar != .history }

    func count(for item: SidebarItem) -> Int { files.filter { matches($0, item) }.count }

    private func matches(_ file: MediaFile, _ item: SidebarItem) -> Bool {
        switch item {
        case .all, .history: true
        case .attention: file.needsAttention || file.readError != nil
        case let .kind(kind): file.kind == kind
        case let .source(root): file.url.path.hasPrefix(root.path.hasSuffix("/") ? root.path : root.path + "/")
        }
    }

    func refresh() {
        let query = search.trimmingCharacters(in: .whitespaces)
        var list = files.filter { matches($0, sidebar) }
        if !query.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(query) || ($0.details.camera?.localizedCaseInsensitiveContains(query) ?? false)
            }
        }
        let visible = Set(list.map(\.url))
        if !selection.isSubset(of: visible) { selection = selection.intersection(visible) }
        rows = list.map { FileRow(file: $0, change: nil, isTarget: false) }
        if !sortOrder.isEmpty { rows.sort(using: sortOrder) }
        refreshPlan()
    }

    func refreshPlan() {
        let targets = self.targets
        let targetURLs = Set(targets.map(\.url))
        switch draft.action(example: selectedFiles.first ?? targets.first, zone: settings.zone) {
        case let .success(action):
            draftError = nil
            let changes = ChangePlanner.plan(targets, action: action, options: settings.writeOptions(fields: draft.fields))
            plan = Dictionary(changes.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        case let .failure(error):
            draftError = error.message
            plan = [:]
        }
        rows = rows.map { FileRow(file: $0.file, change: plan[$0.file.url], isTarget: targetURLs.contains($0.file.url)) }
    }

    var currentAction: ChangeAction? {
        try? draft.action(example: selectedFiles.first ?? targets.first, zone: settings.zone).get()
    }

    // MARK: - Adding and removing files

    func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if FileScanner.containsFolder(urls) && settings.askAboutSubfolders {
            importRequest = ImportRequest(urls: urls)
        } else {
            Task { await importFiles(urls, recursive: settings.includeSubfolders) }
        }
    }

    func importFiles(_ urls: [URL], recursive: Bool) async {
        guard session != nil else { return }
        let found = await Task.detached(priority: .userInitiated) { FileScanner.scan(urls, recursive: recursive) }.value
        let known = Set(files.map(\.url))
        let new = found.filter { !known.contains($0) }
        for url in urls {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            let root = (isFolder ? url : url.deletingLastPathComponent()).standardizedFileURL
            if !sources.contains(root) && !sources.contains(where: { root.path.hasPrefix($0.path + "/") }) {
                sources.removeAll { $0.path.hasPrefix(root.path + "/") }
                sources.append(root)
            }
        }
        guard !new.isEmpty else {
            if found.isEmpty { toast = Toast(message: "No photos or videos found there.") }
            refresh()
            return
        }
        let read = await read(new)
        files += read
        refresh()
    }

    private func read(_ urls: [URL]) async -> [MediaFile] {
        guard let session else { return [] }
        loading = (0, urls.count)
        defer { loading = nil }
        let reader = MetadataReader(session: session)
        do {
            return try await reader.read(urls) { done in
                Task { @MainActor in
                    if self.loading != nil { self.loading = (done, urls.count) }
                }
            }
        } catch {
            toast = Toast(message: error.localizedDescription)
            return []
        }
    }

    /// Reads the files' metadata again (after a change, or if another app edited them).
    func reload(_ urls: [URL]? = nil) async {
        let targets = urls ?? files.map(\.url)
        let existing = targets.filter { FileManager.default.fileExists(atPath: $0.path) }
        let gone = Set(targets).subtracting(existing)
        files.removeAll { gone.contains($0.url) }
        let fresh = await read(existing)
        let byURL = Dictionary(fresh.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        files = files.map { byURL[$0.url] ?? $0 }
        refresh()
    }

    func removeSelected() {
        let remove = selection
        files.removeAll { remove.contains($0.url) }
        selection = []
        refresh()
    }

    func removeSource(_ root: URL) {
        let prefix = root.path + "/"
        files.removeAll { $0.url.path.hasPrefix(prefix) }
        sources.removeAll { $0 == root }
        if sidebar == .source(root) { sidebar = .all }
        refresh()
    }

    func clear() {
        files = []
        sources = []
        selection = []
        sidebar = .all
        refresh()
    }

    // MARK: - Applying

    var applySummary: String {
        guard let action = currentAction else { return "" }
        let n = changeCount
        return "\(action.summary) for \(n) \(n == 1 ? "file" : "files")."
    }

    func apply(undoManager: UndoManager?) async {
        guard applying == nil, !isUndoing, let session, let action = currentAction else { return }
        let changes = plannedChanges.filter { $0.problem == nil && !$0.isEmpty }
        guard !changes.isEmpty else { return }
        let byURL = Dictionary(files.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        let writer = MetadataWriter(session: session, store: store)
        applying = (0, changes.count)
        let options = settings.writeOptions(fields: draft.fields)
        let report = await writer.apply(changes, files: byURL, action: action, options: options) { done, total in
            Task { @MainActor in
                if self.applying != nil { self.applying = (done, total) }
            }
        }
        applying = nil

        // Renamed files keep their place in the list under their new names.
        if !report.renamed.isEmpty {
            files = files.map { file in
                guard let newURL = report.renamed[file.url] else { return file }
                var moved = file
                moved.url = newURL
                moved.sidecar = MediaFile.findSidecar(for: newURL)
                return moved
            }
            selection = Set(selection.map { report.renamed[$0] ?? $0 })
        }
        await reload(report.changed)
        reloadHistory()

        let changed = report.changed.count
        var message = "Changed \(changed) \(changed == 1 ? "file" : "files")."
        if !report.failures.isEmpty { message += " \(report.failures.count) couldn’t be changed." }
        let failures = report.failures.map { "\($0.url.lastPathComponent): \($0.reason)" }
            + report.warnings.map { "\($0.url.lastPathComponent): \($0.message)" }
        toast = Toast(message: message, batchID: report.batch?.canUndo == true ? report.batch?.id : nil, failures: failures)
        NSAccessibility.post(element: NSApp.mainWindow as Any, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])

        if let batch = report.batch, batch.canUndo, let undoManager {
            let id = batch.id
            undoManager.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated { _ = Task { await model.undo(batchID: id) } }
            }
            undoManager.setActionName(batch.title)
        }
    }

    // MARK: - History

    func reloadHistory() {
        let store = self.store
        Task {
            let batches = await Task.detached { store.batches() }.value
            history = batches
        }
    }

    func undo(batchID: UUID) async {
        guard !isWriting else { return NSSound.beep() }
        guard let batch = history.first(where: { $0.id == batchID }) ?? store.batch(id: batchID), batch.canUndo else { return }
        let store = self.store
        isUndoing = true
        let report = await Task.detached { store.undo(batch) }.value
        isUndoing = false
        // Files return to their original names.
        let back = Dictionary(batch.entries.map { (URL(fileURLWithPath: $0.currentPath), URL(fileURLWithPath: $0.originalPath)) },
                              uniquingKeysWith: { a, _ in a })
        files = files.map { file in
            guard let original = back[file.url], original != file.url else { return file }
            var moved = file
            moved.url = original
            return moved
        }
        await reload(batch.entries.map { URL(fileURLWithPath: $0.originalPath) }.filter { url in files.contains { $0.url == url } })
        reloadHistory()
        let restored = report.restored.count
        toast = Toast(message: "Undid “\(batch.title)” for \(restored) \(restored == 1 ? "file" : "files").",
                      failures: report.failures.map { "\(URL(fileURLWithPath: $0.path).lastPathComponent): \($0.reason)" })
    }

    func deleteHistory(_ batch: ChangeBatch) {
        try? store.delete(batch)
        reloadHistory()
    }

    func deleteAllHistory() {
        try? store.deleteAll()
        reloadHistory()
    }

    // MARK: - Presets

    func savePreset(named name: String) {
        guard let action = currentAction else { return }
        presets.append(Preset(name: name, action: action, fields: draft.fields))
    }

    func load(_ preset: Preset) {
        draft.load(preset)
        inspectorVisible = true
        inspectorTab = .change
    }

    func choose(_ kind: ActionKind) {
        draft.kind = kind
        inspectorVisible = true
        inspectorTab = .change
    }

    // MARK: - Finder

    func revealSelection() {
        let urls = selectedFiles.isEmpty ? Array(visibleFiles.prefix(1)).map(\.url) : selectedFiles.map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}
