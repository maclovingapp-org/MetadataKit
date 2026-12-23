import MetadataKitCore
import SwiftUI

/// Every applied batch, newest first, from the app and the command line, with Undo.
struct HistoryScreen: View {
    @Bindable var model: AppModel
    @State private var selection: ChangeBatch.ID?
    @State private var confirmingUndo: ChangeBatch?
    @State private var confirmingDeleteAll = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar {
                BarTitle(title: "History", subtitle: subtitle)
                Spacer(minLength: 8)
                BarGroup {
                    BarIconButton(title: "Reload History", symbol: "arrow.clockwise") { model.reloadHistory() }
                    BarIconButton(title: "Show Backups in Finder", symbol: "folder") {
                        try? FileManager.default.createDirectory(at: model.store.root, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([model.store.root])
                    }
                    BarIconButton(title: "Delete All History…", symbol: "trash") { confirmingDeleteAll = true }
                        .disabled(model.history.isEmpty)
                }
            }

            if model.history.isEmpty {
                InspectorEmpty(symbol: "clock.arrow.circlepath", title: "No Changes Yet",
                               message: "Each batch you apply appears here, and can be undone while its backups are kept.")
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                Table(model.history, selection: $selection) {
                    TableColumn("Change") { batch in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(batch.title).lineLimit(1)
                            if batch.failedCount > 0 {
                                Text("\(batch.failedCount) couldn’t be changed").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .width(min: 220, ideal: 340)
                    TableColumn("Date") { batch in
                        Text(batch.date, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                            .monospacedDigit()
                    }
                    .width(min: 140, ideal: 170)
                    TableColumn("Files") { batch in
                        Text(batch.fileCount, format: .number).monospacedDigit()
                    }
                    .width(min: 50, ideal: 60)
                    TableColumn("From") { batch in
                        Text(batch.origin == "cli" ? "Command Line" : "App").foregroundStyle(.secondary)
                    }
                    .width(min: 90, ideal: 110)
                    TableColumn("") { batch in
                        HStack {
                            Spacer(minLength: 0)
                            if batch.isUndone {
                                Label("Undone", systemImage: "arrow.uturn.backward")
                                    .foregroundStyle(.secondary)
                            } else if batch.canUndo {
                                Button("Undo…") { confirmingUndo = batch }
                            } else {
                                Text("Can’t undo").foregroundStyle(.tertiary)
                                    .help("Backups were off for this change.")
                            }
                        }
                    }
                    .width(min: 110, ideal: 120)
                }
                .tableStyle(.inset)
                .alternatingRowBackgrounds(.disabled)
                .contextMenu(forSelectionType: ChangeBatch.ID.self) { ids in
                    if let id = ids.first, let batch = model.history.first(where: { $0.id == id }) {
                        Button("Undo…") { confirmingUndo = batch }.disabled(!batch.canUndo)
                        Button("Show Files in Finder") {
                            let urls = batch.entries.map { URL(fileURLWithPath: batch.isUndone ? $0.originalPath : $0.currentPath) }
                                .filter { FileManager.default.fileExists(atPath: $0.path) }
                            NSWorkspace.shared.activateFileViewerSelecting(urls)
                        }
                        Divider()
                        Button("Delete from History") { model.deleteHistory(batch) }
                    }
                }
            }
        }
        .alert("Undo “\(confirmingUndo?.title ?? "")”?", isPresented: Binding(
            get: { confirmingUndo != nil }, set: { if !$0 { confirmingUndo = nil } })) {
            Button("Undo") {
                if let batch = confirmingUndo { Task { await model.undo(batchID: batch.id) } }
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The \(confirmingUndo?.fileCount ?? 0) files go back to how they were before this change. "
                 + "Changes made to them later are lost too.")
        }
        .alert("Delete All History?", isPresented: $confirmingDeleteAll) {
            Button("Delete All", role: .destructive) { model.deleteAllHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The backup copies are deleted, and past changes can no longer be undone. Your photos aren’t touched.")
        }
        .onAppear { model.reloadHistory() }
    }

    private var subtitle: String {
        let count = model.history.count
        return "\(count) \(count == 1 ? "change" : "changes") · kept for \(model.settings.backupDays) days"
    }
}
