import MetadataKitCore
import SwiftUI
import UniformTypeIdentifiers

/// The main window: translucent frame with the always-visible sidebar, and one opaque rounded container that
/// holds each screen's top bar and content.
struct MainWindow: View {
    @Bindable var model: AppModel

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.containerRadius, style: .continuous)
        HStack(spacing: 0) {
            SidebarView(model: model, addFiles: { OpenPanels.addFiles(to: model) })
                .frame(width: Metrics.sidebarWidth)
            Group {
                if model.sidebar == .history {
                    HistoryScreen(model: model)
                } else {
                    FilesScreen(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.container, in: shape)
            .clipShape(shape)
            .shadow(color: .black.opacity(0.02), radius: 5, y: 1)
            .padding([.top, .trailing, .bottom], Metrics.containerMargin)
        }
        .ignoresSafeArea()
        .containerBackground(for: .window) { WindowMaterial() }
        .frame(minWidth: Metrics.windowMinWidth, minHeight: Metrics.windowMinHeight)
        .sheet(item: $model.importRequest) { request in
            ImportSheet(model: model, request: request)
        }
        .sheet(isPresented: Binding(get: { model.failureDetails != nil }, set: { if !$0 { model.failureDetails = nil } })) {
            FailureSheet(lines: model.failureDetails ?? [])
        }
    }
}

/// Files: top bar, the table, and the inspector beside it.
private struct FilesScreen: View {
    @Bindable var model: AppModel
    @FocusState private var searchFocused: Bool
    @Environment(\.undoManager) private var undoManager
    @State private var isDropTarget = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar {
                BarTitle(title: title, subtitle: subtitle)
                Spacer(minLength: 8)
                if model.applying == nil {
                    Button("Apply", action: startApply)
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .disabled(!model.canApply)
                        .help(model.canApply ? model.applySummary + " (⌘↩)" : "Choose a change that affects at least one file")
                } else {
                    ProgressCapsule(label: "Changing", progress: model.applying)
                }
                BarGroup {
                    Menu {
                        Button("Add Files…") { OpenPanels.addFiles(to: model) }
                        Button("Add Folder…") { OpenPanels.addFolder(to: model) }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus")
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                        }
                    }
                    .menuStyle(.button)
                    .buttonStyle(BarButtonStyle())
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Add photos, videos or folders")
                    .accessibilityLabel("Add")
                    BarIconButton(title: "Reload Metadata", symbol: "arrow.clockwise") {
                        Task { await model.reload(model.selection.isEmpty ? nil : Array(model.selection)) }
                    }
                    .disabled(model.files.isEmpty || model.loading != nil)
                    BarIconButton(title: "Show in Finder", symbol: "folder") { model.revealSelection() }
                        .disabled(model.files.isEmpty)
                }
                BarGroup {
                    BarIconButton(title: model.inspectorVisible ? "Hide Inspector" : "Show Inspector",
                                  symbol: "sidebar.right") {
                        model.inspectorVisible.toggle()
                    }
                }
                BarSearchField(text: $model.search, prompt: "Search", focus: $searchFocused)
            }

            HStack(spacing: Metrics.gutter) {
                tableArea
                    .frame(minWidth: Metrics.tableMinWidth, maxWidth: .infinity, maxHeight: .infinity)
                if model.inspectorVisible {
                    InspectorPanel(model: model)
                        .padding(.trailing, Metrics.gutter)
                        .padding(.bottom, Metrics.gutter)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.22), value: model.inspectorVisible)
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(toast: toast, model: model)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.toast)
        .alert("Change \(model.changeCount) \(model.changeCount == 1 ? "File" : "Files")?", isPresented: $model.confirmingApply) {
            Button("Change Files") { Task { await model.apply(undoManager: undoManager) } }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.applySummary + (model.settings.keepBackups
                ? " The originals are kept, so you can undo it from History."
                : " Backups are off, so this can’t be undone."))
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in searchFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: .applyRequested)) { _ in startApply() }
    }

    /// The Apply button and Change › Apply both come here, so the change registers with this window's Undo.
    private func startApply() {
        guard model.canApply else { return }
        if model.settings.confirmBeforeApplying {
            model.confirmingApply = true
        } else {
            Task { await model.apply(undoManager: undoManager) }
        }
    }

    @ViewBuilder
    private var tableArea: some View {
        ZStack {
            if model.files.isEmpty && model.loading == nil {
                EmptyFiles(model: model)
            } else if model.rows.isEmpty && model.loading == nil {
                InspectorEmpty(symbol: model.search.isEmpty ? "checkmark.circle" : "magnifyingglass",
                               title: model.search.isEmpty ? "Nothing Here" : "No Results",
                               message: model.search.isEmpty ? "No files in this section." : "No file names match “\(model.search)”.")
            } else {
                FileTable(model: model)
            }
        }
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: Metrics.containerRadius - 4, style: .continuous)
                    .strokeBorder(Palette.accent, lineWidth: 2)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        } isTargeted: { isDropTarget = $0 }
    }

    private var title: String {
        switch model.sidebar {
        case .all, .history: "All Files"
        case .attention: "Needs Attention"
        case let .kind(kind): kind == .photo ? "Photos" : kind == .raw ? "RAW" : "Videos"
        case let .source(root): root.lastPathComponent
        }
    }

    private var subtitle: String {
        if let loading = model.loading { return "Reading \(loading.done) of \(loading.total)…" }
        let count = model.rows.count
        var text = "\(count) \(count == 1 ? "file" : "files")"
        if !model.selection.isEmpty { text += " · \(model.selection.count) selected" }
        return text
    }
}

/// Determinate progress where the Apply button was, so the bar keeps its layout.
private struct ProgressCapsule: View {
    var label: String
    var progress: (done: Int, total: Int)?

    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(progress?.done ?? 0), total: Double(max(progress?.total ?? 1, 1)))
                .progressViewStyle(.linear)
                .frame(width: 80)
            Text("\(label) \(progress?.done ?? 0) of \(progress?.total ?? 0)")
                .font(.subheadline)
                .monospacedDigit()
        }
        .padding(.horizontal, 14)
        .frame(height: Metrics.barControlHeight)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

/// The empty list: one explanation and one action, centred in the table's area.
private struct EmptyFiles: View {
    var model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("Add Photos and Videos").font(.title3.weight(.semibold))
            Text("Drop files or folders here. Metadata Kit reads their dates and shows what a change will do before anything is written.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add Photos…") { OpenPanels.addFiles(to: model) }
                .controlSize(.large)
                .padding(.top, 4)
            if let error = model.engineError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.error)
                    .padding(.top, 8)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The result of a batch, with Undo and the details of anything that failed.
private struct ToastView: View {
    var toast: Toast
    var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: toast.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(toast.failures.isEmpty ? Palette.success : Palette.warning)
                .accessibilityHidden(true)
            Text(toast.message).lineLimit(2)
            if !toast.failures.isEmpty {
                Button("Details") { model.failureDetails = toast.failures }
            }
            if let id = toast.batchID {
                Button("Undo") {
                    model.toast = nil
                    Task { await model.undo(batchID: id) }
                }
            }
            Button {
                model.toast = nil
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 16)
        .frame(minHeight: Metrics.barControlHeight)
        .glassEffect(.regular, in: .capsule)
        .task(id: toast.id) {
            // Successes go away on their own; problems stay until dismissed.
            guard toast.failures.isEmpty else { return }
            try? await Task.sleep(for: .seconds(toast.batchID == nil ? 4 : 10))
            if model.toast?.id == toast.id { model.toast = nil }
        }
    }
}

private struct FailureSheet: View {
    var lines: [String]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Files That Need a Look").font(.title3.weight(.semibold))
            List(lines, id: \.self) { line in
                Text(line).textSelection(.enabled)
            }
            .frame(minHeight: 160)
            HStack {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 360)
    }
}

/// Asks whether to include subfolders when a folder is added.
private struct ImportSheet: View {
    var model: AppModel
    var request: ImportRequest
    @State private var includeSubfolders = AppSettings.shared.includeSubfolders
    @State private var dontAsk = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add \(folderName)").font(.title3.weight(.semibold))
            Toggle("Include photos and videos in subfolders", isOn: $includeSubfolders)
            Toggle("Don’t ask again", isOn: $dontAsk)
                .foregroundStyle(.secondary)
            Text("You can change this later in Settings › General.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    model.settings.includeSubfolders = includeSubfolders
                    if dontAsk { model.settings.askAboutSubfolders = false }
                    let urls = request.urls
                    dismiss()
                    Task { await model.importFiles(urls, recursive: includeSubfolders) }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .toggleStyle(.checkbox)
        .padding(20)
        .frame(width: 400)
    }

    private var folderName: String {
        let folders = request.urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        return folders.count == 1 ? "“\(folders[0].lastPathComponent)”" : "\(folders.count) Folders"
    }
}

extension Notification.Name {
    static let focusSearch = Notification.Name("MetadataKit.focusSearch")
    static let applyRequested = Notification.Name("MetadataKit.applyRequested")
}

/// Open panels for adding files and folders.
@MainActor
enum OpenPanels {
    static func addFiles(to model: AppModel) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image, .movie, .folder]
        panel.prompt = "Add"
        panel.message = "Choose photos, videos or folders."
        if panel.runModal() == .OK { model.add(panel.urls) }
    }

    static func addFolder(to model: AppModel) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Add"
        if panel.runModal() == .OK { model.add(panel.urls) }
    }
}
