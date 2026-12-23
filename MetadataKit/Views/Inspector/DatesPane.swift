import MetadataKitCore
import SwiftUI

/// Every date of the selection: the value, where it came from, disagreements, and what the change will make it.
struct DatesPane: View {
    @Bindable var model: AppModel

    var body: some View {
        let files = model.selectedFiles
        if files.isEmpty {
            InspectorEmpty(symbol: "calendar", title: "No Selection",
                           message: "Select a file to see all of its dates and where each one comes from.")
        } else if files.count == 1, let file = files.first {
            SingleFileDates(file: file, change: model.plan[file.url], zone: model.settings.zone)
        } else {
            MultipleFileDates(files: files, zone: model.settings.zone)
        }
    }
}

private struct SingleFileDates: View {
    var file: MediaFile
    var change: PlannedChange?
    var zone: TimeZone

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(file.name)
                .font(.headline)
                .lineLimit(2)
                .truncationMode(.middle)
            if let error = file.readError {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(Palette.warning)
                    .padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let conflicts = Set(file.conflictingFields())
            ForEach(DateField.allCases) { field in
                InspectorSection(title: field.title) {
                    if let value = file.value(of: field, zone: zone) {
                        DateValue(date: value, showsOffset: !field.isFileSystem)
                    } else {
                        Text("Not set").foregroundStyle(.tertiary)
                    }
                    if let new = change?.dates[field] {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            DateValue(date: new, showsOffset: !field.isFileSystem)
                                .fontWeight(.semibold)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Will become \(DateText.medium(new))")
                    }
                    if let sources = file.sources[field], sources.count > 1 || conflicts.contains(field) {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(sources) { source in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(source.tag)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(DateText.short(source.value) + (source.value.offsetSeconds.map { " " + MetaDate.offsetString($0) } ?? ""))
                                        .monospacedDigit()
                                        .lineLimit(1)
                                }
                                .font(.subheadline)
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(.leading, 2)
                        if conflicts.contains(field) {
                            Label("These copies disagree. Apply a change to this date to make them match.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline)
                                .foregroundStyle(Palette.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}

/// A date as stored, with its time zone when known.
struct DateValue: View {
    var date: MetaDate
    var showsOffset: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(DateText.medium(date))
                .monospacedDigit()
                .textSelection(.enabled)
            if showsOffset {
                Text(date.offsetSeconds.map(DateText.offset) ?? "No time zone recorded")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Several files: each field's range, or "Mixed" when they differ, never one misleading value.
private struct MultipleFileDates: View {
    var files: [MediaFile]
    var zone: TimeZone

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(files.count) Files Selected").font(.headline)
            ForEach(DateField.allCases) { field in
                InspectorSection(title: field.title) {
                    let values = files.compactMap { $0.value(of: field, zone: zone) }
                    let missing = files.count - values.count
                    if let first = values.min(), let last = values.max() {
                        if first == last && missing == 0 {
                            DateValue(date: first, showsOffset: false)
                        } else {
                            InspectorRow(label: "Earliest") { Text(DateText.short(first)).monospacedDigit() }
                            InspectorRow(label: "Latest") { Text(DateText.short(last)).monospacedDigit() }
                        }
                    } else {
                        Text("Not set on any").foregroundStyle(.tertiary)
                    }
                    if missing > 0 && !values.isEmpty {
                        Text("Not set on \(missing) of \(files.count)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
