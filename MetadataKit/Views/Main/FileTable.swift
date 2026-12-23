import MetadataKitCore
import SwiftUI

/// The file list: name, current Date Taken, the value after the change, and the Finder Created date.
struct FileTable: View {
    @Bindable var model: AppModel
    /// File Created starts hidden so the three main columns fit without sideways scrolling; right-click the
    /// header to show it.
    @State private var columns = TableColumnCustomization<FileRow>()

    var body: some View {
        Table(model.rows, selection: $model.selection, sortOrder: $model.sortOrder, columnCustomization: $columns) {
            TableColumn("Name", value: \.name) { row in
                HStack(spacing: 8) {
                    Thumbnail(url: row.file.url, size: 22, fallbackSymbol: row.file.kind.symbol, cornerRadius: 3)
                    Text(row.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(row.file.url.path)
                    if row.file.sidecar != nil {
                        Image(systemName: "doc.badge.gearshape")
                            .foregroundStyle(.secondary)
                            .help("Has an XMP sidecar")
                            .accessibilityLabel("Has an XMP sidecar")
                    }
                }
            }
            .width(min: Metrics.nameColumnMin, ideal: 200)
            .customizationID("name")
            .disabledCustomizationBehavior(.visibility)

            TableColumn("Date Taken", value: \.takenKey) { row in
                DateCell(file: row.file)
            }
            .width(min: Metrics.dateColumnMin, ideal: 160)
            .customizationID("taken")

            TableColumn("After Change", value: \.afterKey) { row in
                AfterCell(row: row)
            }
            .width(min: Metrics.afterColumnMin, ideal: 190)
            .customizationID("after")

            TableColumn("File Created", value: \.createdKey) { row in
                if let created = row.file.fileCreated {
                    Text(created, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                } else {
                    Text("Unknown").foregroundStyle(.tertiary)
                }
            }
            .width(min: Metrics.createdColumnMin, ideal: 160)
            .customizationID("created")
            .defaultVisibility(.hidden)
        }
        .tableStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .contextMenu(forSelectionType: URL.self) { urls in
            if !urls.isEmpty {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }
                Button("Open") { urls.forEach { NSWorkspace.shared.open($0) } }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(urls.map(\.path).sorted().joined(separator: "\n"), forType: .string)
                }
                Divider()
                Button("Reload Metadata") { Task { await model.reload(Array(urls)) } }
                Divider()
                Button("Remove from List") {
                    model.selection = urls
                    model.removeSelected()
                }
            }
        } primaryAction: { urls in
            urls.forEach { NSWorkspace.shared.open($0) }
        }
        .onDeleteCommand { model.removeSelected() }
        .accessibilityLabel("Files")
    }
}

/// The current Date Taken, flagged when the file has none or its copies disagree.
private struct DateCell: View {
    var file: MediaFile

    var body: some View {
        HStack(spacing: 4) {
            if let date = file.dates[.dateTaken] {
                Text(DateText.short(date))
                    .monospacedDigit()
                    .lineLimit(1)
            } else {
                Text(file.readError == nil ? "Not set" : "Unreadable")
                    .foregroundStyle(.tertiary)
            }
            if file.readError == nil && !file.conflictingFields().isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.warning)
                    .help("The copies of this date inside the file disagree. See the Dates inspector.")
                    .accessibilityLabel("Dates disagree")
            }
        }
    }
}

/// What the change will do to this row: the new value, or why the file is skipped.
private struct AfterCell: View {
    var row: FileRow

    var body: some View {
        if let change = row.change {
            if let problem = change.problem {
                Label {
                    Text(problem).lineLimit(1)
                } icon: {
                    Image(systemName: "minus.circle")
                }
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.secondary)
                .help(problem)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(FileRow.afterText(change, compact: true))
                        .fontWeight(.medium)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .help(FileRow.afterText(change))
                .accessibilityLabel("Will become \(FileRow.afterText(change))")
            }
        } else {
            Text(" ").accessibilityHidden(true)
        }
    }
}
