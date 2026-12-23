import MaclovingOnboarding
import MetadataKitCore
import SwiftUI

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, writing, history, fileNames, presets, commandLine

    static let storageKey = "settingsCategory"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .writing: "Writing"
        case .history: "History & Backups"
        case .fileNames: "File Names"
        case .presets: "Presets"
        case .commandLine: "Command Line"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .writing: "square.and.pencil"
        case .history: "clock.arrow.circlepath"
        case .fileNames: "textformat"
        case .presets: "bookmark"
        case .commandLine: "terminal"
        }
    }

    /// Words that find this page in Settings search: its settings' names and what people may call them.
    var keywords: [String] {
        switch self {
        case .general: ["subfolders", "folders", "ask", "confirm", "time zone", "welcome", "onboarding", "dates to change", "default"]
        case .writing: ["xmp", "iptc", "sidecar", "lightroom", "capture one", "metadata", "exif", "exiftool", "write"]
        case .history: ["backup", "undo", "history", "days", "delete", "storage", "space", "keep"]
        case .fileNames: ["rename", "pattern", "name", "token"]
        case .presets: ["preset", "saved", "favourite", "favorite"]
        case .commandLine: ["cli", "terminal", "command", "install", "metadatakit", "shell", "script"]
        }
    }

    func matches(_ query: String) -> Bool {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        return q.isEmpty || title.lowercased().contains(q) || keywords.contains { $0.contains(q) }
    }
}

/// Settings: persistent category list with search on the left, the page on the right.
struct SettingsView: View {
    @Bindable var model: AppModel
    @AppStorage(SettingsCategory.storageKey) private var selectedRaw = SettingsCategory.general.rawValue
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    private var selected: SettingsCategory { SettingsCategory(rawValue: selectedRaw) ?? .general }
    private var matches: [SettingsCategory] { SettingsCategory.allCases.filter { $0.matches(search) } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Search", text: $search)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .accessibilityLabel("Search settings")
                        .onSubmit { if let first = matches.first { selectedRaw = first.rawValue } }
                        .onExitCommand { search = "" }
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(Palette.hover.opacity(0.7), in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))

                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(matches) { category in
                            SidebarRow(title: category.title, symbol: category.symbol, count: nil,
                                       isSelected: selected == category) { selectedRaw = category.rawValue }
                        }
                        if matches.isEmpty {
                            Text("No settings match “\(search)”.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(8)
                        }
                    }
                }
            }
            .padding(.horizontal, Metrics.sidebarInset)
            .padding(.top, 40)
            .padding(.bottom, Metrics.sidebarInset)
            .frame(width: 200)
            .onChange(of: search) { _, query in
                if !selected.matches(query), let first = matches.first { selectedRaw = first.rawValue }
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(selected.title)
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    page
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 40)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Palette.container)
        }
        .frame(width: 760, height: 520)
        .ignoresSafeArea()
        .containerBackground(for: .window) { WindowMaterial() }
        .background(FindShortcut { searchFocused = true })
    }

    @ViewBuilder
    private var page: some View {
        switch selected {
        case .general: GeneralSettings(model: model)
        case .writing: WritingSettings(settings: model.settings)
        case .history: HistorySettings(model: model)
        case .fileNames: FileNameSettings(settings: model.settings)
        case .presets: PresetSettings(model: model)
        case .commandLine: CommandLineSettings()
        }
    }
}

/// ⌘F in Settings focuses its search field.
private struct FindShortcut: View {
    var action: () -> Void
    var body: some View {
        Button("Find", action: action)
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }
}

// MARK: - Shared form pieces

/// A grouped card sized to its content.
struct SettingsGroup<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.vertical, 4)
                .background(Palette.hover.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if let footer {
                Text(footer)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
            }
        }
    }
}

/// One row: label (and optional help) leading, control trailing.
struct SettingsRow<Control: View>: View {
    var label: String
    var help: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                if let help {
                    Text(help)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 36)
    }
}

struct SettingsDivider: View {
    var body: some View { Divider().padding(.leading, 12) }
}

// MARK: - Pages

private struct GeneralSettings: View {
    @Bindable var model: AppModel

    var body: some View {
        let settings = model.settings
        VStack(alignment: .leading, spacing: 16) {
            SettingsGroup(title: "Adding Folders") {
                SettingsRow(label: "Ask about subfolders each time") {
                    Toggle("", isOn: Bindable(settings).askAboutSubfolders).labelsHidden().toggleStyle(.switch)
                }
                SettingsDivider()
                SettingsRow(label: "Include subfolders", help: settings.askAboutSubfolders ? "Used as the starting choice when asked." : nil) {
                    Toggle("", isOn: Bindable(settings).includeSubfolders).labelsHidden().toggleStyle(.switch)
                }
            }
            SettingsGroup(title: "Changing Files") {
                SettingsRow(label: "Confirm before changing files") {
                    Toggle("", isOn: Bindable(settings).confirmBeforeApplying).labelsHidden().toggleStyle(.switch)
                }
                SettingsDivider()
                SettingsRow(label: "Time zone for dates without one",
                            help: "Used when a date with no recorded time zone becomes a Finder date, and the other way round.") {
                    Picker("", selection: Bindable(settings).zoneIdentifier) {
                        Text("This Mac (\(DateText.zoneName(TimeZone.current.identifier)))").tag("")
                        Divider()
                        ForEach(TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") }, id: \.self) { id in
                            Text(id.replacingOccurrences(of: "_", with: " ")).tag(id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 200)
                }
            }
            SettingsGroup(title: "Dates a New Change Starts With") {
                ForEach(DateField.allCases) { field in
                    SettingsRow(label: field.title, help: field.detail) {
                        Toggle("", isOn: Binding(
                            get: { settings.defaultFields.contains(field) },
                            set: { on in
                                if on { settings.defaultFields.insert(field) } else { settings.defaultFields.remove(field) }
                            }))
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                    }
                    if field != DateField.allCases.last { SettingsDivider() }
                }
            }
            SettingsGroup {
                SettingsRow(label: "Welcome screens", help: "Shows the introduction again.") {
                    Button("Show Welcome") { MaclovingOnboarding.show(pages: { OnboardingContent.pages() }) }
                }
            }
        }
    }
}

private struct WritingSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsGroup(title: "Inside the File",
                          footer: "EXIF dates are always written. XMP and IPTC hold copies that Lightroom, Bridge and other editors read.") {
                SettingsRow(label: "Update XMP and IPTC dates", help: "Changes the copies already in the file so every app agrees.") {
                    Toggle("", isOn: $settings.updateXMPAndIPTC).labelsHidden().toggleStyle(.switch)
                }
                SettingsDivider()
                SettingsRow(label: "Add XMP dates to files without them") {
                    Toggle("", isOn: $settings.addMissingXMP).labelsHidden().toggleStyle(.switch)
                }
                .disabled(!settings.updateXMPAndIPTC)
            }
            SettingsGroup(title: "RAW Files",
                          footer: "Sidecars are the .xmp files that Lightroom Classic, Capture One and darktable keep next to RAW files.") {
                SettingsRow(label: "Also update XMP sidecars") {
                    Toggle("", isOn: $settings.updateSidecars).labelsHidden().toggleStyle(.switch)
                }
            }
            SettingsGroup(title: "Engine") {
                SettingsRow(label: "ExifTool by Phil Harvey", help: "Metadata Kit uses the copy of ExifTool inside the app, with macOS’s Perl.") {
                    Link("exiftool.org", destination: URL(string: "https://exiftool.org")!)
                }
            }
        }
    }
}

private struct HistorySettings: View {
    @Bindable var model: AppModel
    @State private var size: Int64?
    @State private var confirmingDelete = false

    var body: some View {
        let settings = model.settings
        VStack(alignment: .leading, spacing: 16) {
            SettingsGroup(title: "Backups",
                          footer: "Before a change, Metadata Kit copies each original into its History folder. On the same disk, the copy takes almost no space until the file changes.") {
                SettingsRow(label: "Keep originals so changes can be undone") {
                    Toggle("", isOn: Bindable(settings).keepBackups).labelsHidden().toggleStyle(.switch)
                }
                SettingsDivider()
                SettingsRow(label: "Keep history for") {
                    Picker("", selection: Bindable(settings).backupDays) {
                        ForEach([7, 14, 30, 90, 365], id: \.self) { Text("\($0) days").tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .disabled(!settings.keepBackups)
            }
            SettingsGroup(title: "Storage") {
                SettingsRow(label: "Space used", help: model.store.root.path) {
                    Text(size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                SettingsDivider()
                HStack {
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: model.store.root, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([model.store.root])
                    }
                    Spacer()
                    Button("Delete All History…", role: .destructive) { confirmingDelete = true }
                        .disabled(model.history.isEmpty)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .task { await measure() }
        .alert("Delete All History?", isPresented: $confirmingDelete) {
            Button("Delete All", role: .destructive) {
                model.deleteAllHistory()
                Task { await measure() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The backup copies are deleted, and past changes can no longer be undone. Your photos aren’t touched.")
        }
    }

    private func measure() async {
        let store = model.store
        size = await Task.detached { store.totalSize() }.value
    }
}

private struct FileNameSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        let example = RenamePattern.render(settings.renamePattern,
                                           date: MetaDate(year: 2024, month: 3, day: 14, hour: 10, minute: 15, second: 0),
                                           originalName: "IMG_1234.HEIC", camera: "iPhone 16 Pro", index: 0)
        VStack(alignment: .leading, spacing: 16) {
            SettingsGroup(title: "Rename by Date",
                          footer: "Tokens: {yyyy} {MM} {MMM} {dd} {HH} {mm} {ss} for the date, {name} for the current name, {camera}, and {###} for a counter.") {
                SettingsRow(label: "Starting pattern") {
                    TextField("", text: $settings.renamePattern)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                        .accessibilityLabel("Starting pattern")
                }
                SettingsDivider()
                SettingsRow(label: "Example") {
                    Text(example + ".HEIC").foregroundStyle(.secondary).textSelection(.enabled)
                }
                SettingsDivider()
                HStack {
                    Spacer()
                    Button("Reset") { settings.renamePattern = RenamePattern.defaultPattern }
                        .disabled(settings.renamePattern == RenamePattern.defaultPattern)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
    }
}

private struct PresetSettings: View {
    @Bindable var model: AppModel
    @State private var editing: Preset.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.presets.isEmpty {
                SettingsGroup {
                    Text("No presets yet. Set up a change in the inspector, then choose Save as Preset from the bookmark menu.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                }
            } else {
                SettingsGroup(footer: "Presets are also available to the command-line tool: metadatakit preset \"Name\" files…") {
                    ForEach($model.presets) { $preset in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                TextField("Name", text: $preset.name)
                                    .textFieldStyle(.plain)
                                    .accessibilityLabel("Preset name")
                                Text(preset.action.summary).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Delete") { model.presets.removeAll { $0.id == preset.id } }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        if preset.id != model.presets.last?.id { SettingsDivider() }
                    }
                }
            }
        }
    }
}

private struct CommandLineSettings: View {
    @State private var message: String?

    private var toolPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/metadatakit").path
    }

    private var command: String { "sudo ln -sf '\(toolPath)' /usr/local/bin/metadatakit" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsGroup(title: "metadatakit",
                          footer: "The command-line tool uses the same engine, presets and History as the app. Try: metadatakit shift --by +1h ~/Pictures/Trip") {
                SettingsRow(label: "Install", help: "Adds metadatakit to /usr/local/bin. macOS asks for your password.") {
                    Button("Install…") { install() }
                }
                SettingsDivider()
                SettingsRow(label: "Or run this in Terminal") {
                    Button("Copy Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                        message = "Copied."
                    }
                }
                Text(command)
                    .font(.system(.subheadline, design: .monospaced))
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
            if let message {
                Text(message).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func install() {
        let script = "do shell script \"mkdir -p /usr/local/bin && ln -sf " +
            "'\(toolPath.replacingOccurrences(of: "'", with: "'\\''"))' /usr/local/bin/metadatakit\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        if let error, (error[NSAppleScript.errorNumber] as? Int) != -128 {
            message = "Couldn’t install: \(error[NSAppleScript.errorMessage] as? String ?? "unknown error")"
        } else if error == nil {
            message = "Installed. Open a new Terminal window and type metadatakit --help."
        }
    }
}
