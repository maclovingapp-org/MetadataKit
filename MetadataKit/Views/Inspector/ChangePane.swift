import AppKit
import MetadataKitCore
import SwiftUI

/// The Change inspector: pick a kind of change, set it up, choose which dates it touches, then Apply.
struct ChangePane: View {
    @Bindable var model: AppModel
    @State private var savingPreset = false
    @State private var presetName = ""
    @State private var choosingLocation = false
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Text(model.draft.kind.explanation)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            InspectorSection(title: nil) { controls }

            if model.draft.kind.usesDateFields {
                InspectorSection(title: model.draft.kind == .copyField ? "Copy Into" : "Dates to Change") {
                    FieldToggles(model: model)
                }
            }

            InspectorSection(title: "Summary") { summary }
        }
        .sheet(isPresented: $choosingLocation) {
            LocationPicker(initial: GPSCoordinate(parsing: model.draft.locationText) ?? model.selectedFiles.compactMap(\.gps).first) {
                model.draft.locationText = $0.text
                model.draft.removeLocation = false
            }
        }
        .alert("Save as Preset", isPresented: $savingPreset) {
            TextField("Name", text: $presetName)
            Button("Save") {
                let name = presetName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { model.savePreset(named: name) }
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves this change and its dates so you can use it again from the Presets menu.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Picker("Change", selection: $model.draft.kind) {
                ForEach(Array(ActionKind.groups.enumerated()), id: \.offset) { index, group in
                    if index > 0 { Divider() }
                    ForEach(group) { kind in
                        Label(kind.title, systemImage: kind.symbol).tag(kind)
                    }
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Kind of change")

            Menu {
                if model.presets.isEmpty {
                    Text("No Presets Yet")
                } else {
                    ForEach(model.presets) { preset in
                        Button(preset.name) { model.load(preset) }
                    }
                }
                Divider()
                Button("Save as Preset…") {
                    presetName = model.currentAction?.summary ?? ""
                    savingPreset = true
                }
                .disabled(model.currentAction == nil)
                Button("Manage Presets…") {
                    UserDefaults.standard.set(SettingsCategory.presets.rawValue, forKey: SettingsCategory.storageKey)
                    openSettings()
                }
            } label: {
                Image(systemName: "bookmark")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Presets")
            .accessibilityLabel("Presets")
        }
    }

    // MARK: Controls per kind

    @ViewBuilder
    private var controls: some View {
        switch model.draft.kind {
        case .setDate: setDateControls
        case .shift: shiftControls
        case .sequence: sequenceControls
        case .fromFilename: filenameControls
        case .copyField: copyControls
        case .timeZone: timeZoneControls
        case .location: locationControls
        case .rename: renameControls
        }
    }

    private var exampleFile: MediaFile? { model.selectedFiles.first ?? model.targets.first }

    private var setDateControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Stacked("Date and Time") {
                WallClockPicker(date: $model.draft.setDate)
            }
            Stacked("Time Zone") {
                ZonePicker(choice: $model.draft.setZone, allowsKeep: true)
            }
            if let date = exampleFile?.dates[.dateTaken] {
                Button("Use Date Taken of \(exampleFile?.name ?? "")") {
                    model.draft.setDate = date.withOffset(nil).displayDate
                    if let offset = date.offsetSeconds { model.draft.setZone = .offset(offset) }
                }
                .buttonStyle(.link)
                .lineLimit(1)
                .truncationMode(.middle)
            }
        }
    }

    private var shiftControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Work out the shift from one file", isOn: $model.draft.shiftByExample)
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: model.draft.shiftByExample) { _, on in
                    // Start from the file's current date, so only the wrong part needs changing.
                    if on, let file = exampleFile,
                       let wrong = file.dates[.dateTaken] ?? file.value(of: .fileCreated, zone: model.settings.zone) {
                        model.draft.exampleCorrectDate = wrong.withOffset(nil).displayDate
                    }
                }
            if model.draft.shiftByExample {
                if let file = exampleFile, let wrong = file.dates[.dateTaken] ?? file.value(of: .fileCreated, zone: model.settings.zone) {
                    Text("\(file.name) says \(DateText.medium(wrong)). When was it really taken?")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    WallClockPicker(date: $model.draft.exampleCorrectDate)
                    if case let .shift(shift)? = model.currentAction {
                        Text("Every file moves \(shift.summary).")
                            .font(.subheadline.weight(.semibold))
                    }
                } else {
                    Text("Select a file with a date first.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Picker("Direction", selection: $model.draft.shift.isForward) {
                    Text("Later").tag(true)
                    Text("Earlier").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Direction")
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    NumberRow("Years", value: $model.draft.shift.years, range: 0...200)
                    NumberRow("Months", value: $model.draft.shift.months, range: 0...1200)
                    NumberRow("Days", value: $model.draft.shift.days, range: 0...100_000)
                    NumberRow("Hours", value: $model.draft.shift.hours, range: 0...100_000)
                    NumberRow("Minutes", value: $model.draft.shift.minutes, range: 0...100_000)
                    NumberRow("Seconds", value: $model.draft.shift.seconds, range: 0...100_000)
                }
            }
        }
    }

    private var sequenceControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Stacked("Start") {
                WallClockPicker(date: $model.draft.sequenceStart)
            }
            Stacked("Space Files") {
                HStack(spacing: 6) {
                    NumberField(value: $model.draft.sequenceInterval, range: 0...100_000)
                    Picker("Unit", selection: $model.draft.sequenceUnit) {
                        ForEach(IntervalUnit.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Text("apart").foregroundStyle(.secondary)
                }
            }
            Stacked("Order") {
                Picker("Order", selection: $model.draft.sequenceOrder) {
                    ForEach(SequenceOrder.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
            }
        }
    }

    private var filenameControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Stacked("When a Name Has No Time") {
                Picker("When a name has no time", selection: $model.draft.missingTime) {
                    ForEach(MissingTimeRule.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
            }
            let targets = model.targets.count
            let found = model.plannedChanges.filter { $0.problem != "No date in the file name." }.count
            if targets > 0 {
                Text("Found a date in \(found) of \(targets) \(targets == 1 ? "name" : "names").")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var copyControls: some View {
        Stacked("Copy From") {
            Picker("Copy from", selection: $model.draft.copySource) {
                ForEach(DateField.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
        }
    }

    private var timeZoneControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Mode", selection: $model.draft.timeZoneMode) {
                ForEach(TimeZoneMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Time zone change")
            Text(model.draft.timeZoneMode.explanation)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.draft.timeZoneMode != .remove {
                Stacked("Time Zone") {
                    ZonePicker(choice: $model.draft.timeZoneChoice, allowsKeep: false)
                }
            }
            Text("Finder dates are moments in time, so time zone changes leave them alone.")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var locationControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Location", selection: $model.draft.removeLocation) {
                Text("Set").tag(false)
                Text("Remove").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Location change")
            if !model.draft.removeLocation {
                Stacked("Latitude, Longitude") {
                    TextField("48.8584, 2.2945", text: $model.draft.locationText)
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                }
                HStack {
                    Button("Choose on Map…") { choosingLocation = true }
                    if let gps = model.selectedFiles.compactMap(\.gps).first {
                        Button("Use Selected") { model.draft.locationText = gps.text }
                            .help("Use the location of the first selected file that has one")
                    }
                }
            } else {
                Text("Removes GPS coordinates from the files, for example before sharing them.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var renameControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Stacked("Name Pattern") {
                HStack(spacing: 6) {
                    TextField("Pattern", text: $model.draft.renamePattern)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Name pattern")
                    Menu {
                        ForEach(RenamePattern.tokens) { token in
                            Button("\(token.title)  \(token.token)") { model.draft.renamePattern += token.token }
                        }
                        Divider()
                        Button("Reset to Default") { model.draft.renamePattern = RenamePattern.defaultPattern }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Insert a token")
                    .accessibilityLabel("Insert a token")
                }
            }
            Stacked("Date to Use") {
                Picker("Date to use", selection: $model.draft.renameField) {
                    ForEach(DateField.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
            }
            if let example = model.plannedChanges.first(where: { $0.newName != nil })?.newName {
                Text("Example: \(example)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
    }

    // MARK: Summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            let targets = model.targets.count
            Text(model.selection.isEmpty
                 ? "Applies to all \(targets) \(targets == 1 ? "file" : "files") in this list."
                 : "Applies to \(targets) selected \(targets == 1 ? "file" : "files").")
                .fixedSize(horizontal: false, vertical: true)
            if let error = model.draftError {
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundStyle(Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            } else if targets > 0 {
                Text("\(model.changeCount) will change, \(model.skippedCount) will be skipped.")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if model.skippedCount > 0 {
                    SkippedList(changes: model.plannedChanges.filter { $0.problem != nil })
                }
            }
            HStack(spacing: 6) {
                Image(systemName: model.settings.keepBackups ? "clock.arrow.circlepath" : "exclamationmark.triangle")
                    .foregroundStyle(model.settings.keepBackups ? AnyShapeStyle(.secondary) : AnyShapeStyle(Palette.warning))
                    .accessibilityHidden(true)
                Text(model.settings.keepBackups ? "Originals are kept, so you can undo from History."
                     : "Backups are off: this can’t be undone.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
    }
}

/// The skipped files and why, collapsed by default.
private struct SkippedList: View {
    var changes: [PlannedChange]
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(changes.prefix(50)) { change in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(change.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text(change.problem ?? "").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if changes.count > 50 {
                    Text("and \(changes.count - 50) more").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 4)
        } label: {
            Text("Show Skipped Files")
        }
    }
}

/// The five date fields as checkboxes, grouped into "inside the file" and "Finder".
struct FieldToggles: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(DateField.allCases) { field in
                Toggle(isOn: binding(field)) {
                    Text(field.title)
                }
                .toggleStyle(.checkbox)
                .disabled(model.draft.kind == .copyField && field == model.draft.copySource)
                .help(field.detail)
                if field == .dateModified {
                    Divider().padding(.vertical, 2)
                }
            }
        }
    }

    private func binding(_ field: DateField) -> Binding<Bool> {
        Binding {
            model.draft.fields.contains(field) && !(model.draft.kind == .copyField && field == model.draft.copySource)
        } set: { on in
            if on { model.draft.fields.insert(field) } else { model.draft.fields.remove(field) }
        }
    }
}

/// A label above its control.
struct Stacked<Content: View>: View {
    var label: String
    @ViewBuilder var content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            content
        }
        .accessibilityElement(children: .contain)
    }
}

/// Edits a wall clock (date and time to the second) without the Mac's time zone moving it. SwiftUI's
/// DatePicker can't show seconds on macOS, so this wraps NSDatePicker.
struct WallClockPicker: NSViewRepresentable {
    @Binding var date: Date

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinuteSecond]
        picker.timeZone = TimeZone(identifier: "UTC")
        picker.calendar = Calendar(identifier: .gregorian)
        picker.isBezeled = true
        picker.drawsBackground = true
        picker.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        picker.setAccessibilityLabel("Date and time")
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.changed(_:))
        picker.dateValue = date
        return picker
    }

    func updateNSView(_ picker: NSDatePicker, context: Context) {
        context.coordinator.parent = self
        if picker.dateValue != date { picker.dateValue = date }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject {
        var parent: WallClockPicker
        init(parent: WallClockPicker) { self.parent = parent }
        @objc func changed(_ sender: NSDatePicker) { parent.date = sender.dateValue }
    }
}

/// A number field with a stepper.
struct NumberField: View {
    @Binding var value: Int
    var range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 2) {
            TextField("", value: $value, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 64)
                .onChange(of: value) { _, new in value = min(max(new, range.lowerBound), range.upperBound) }
            Stepper("", value: $value, in: range).labelsHidden()
        }
    }
}

private struct NumberRow: View {
    var label: String
    @Binding var value: Int
    var range: ClosedRange<Int>

    init(_ label: String, value: Binding<Int>, range: ClosedRange<Int>) {
        self.label = label
        _value = value
        self.range = range
    }

    var body: some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.leading)
            NumberField(value: $value, range: range)
                .accessibilityLabel(label)
        }
    }
}
