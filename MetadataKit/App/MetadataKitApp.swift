import AppKit
import MaclovingKit
import MaclovingOnboarding
import MetadataKitCore
import SwiftUI

@main
struct MetadataKitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @StateObject private var macloving = Macloving(appSlug: "metadatakit")

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        Window("Metadata Kit", id: "main") {
            MainWindow(model: model)
                .onAppear(perform: showOnboardingIfNeeded)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1180, height: 720)
        .commands {
            MaclovingCommands(macloving: macloving)
            MaclovingOnboardingCommand { OnboardingContent.pages() }
            CommandGroup(replacing: .sidebar) {}
            CommandGroup(replacing: .newItem) {
                Button("Add Files…") { OpenPanels.addFiles(to: model) }
                    .keyboardShortcut("o")
                Button("Add Folder…") { OpenPanels.addFolder(to: model) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Divider()
                Button("Reload Dates") { Task { await model.reload() } }
                    .keyboardShortcut("r")
                    .disabled(model.files.isEmpty)
                Button("Show in Finder") { model.revealSelection() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.selection.isEmpty)
                Divider()
                Button("Remove from List") { model.removeSelected() }
                    .disabled(model.selection.isEmpty)
                Button("Clear List") { model.clear() }
                    .disabled(model.files.isEmpty)
            }
            CommandGroup(after: .textEditing) {
                Button("Find") { NotificationCenter.default.post(name: .focusSearch, object: nil) }
                    .keyboardShortcut("f")
            }
            CommandGroup(after: .toolbar) {
                Button(model.inspectorVisible ? "Hide Inspector" : "Show Inspector") {
                    model.inspectorVisible.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                Divider()
                Button("All Files") { model.sidebar = .all }.keyboardShortcut("1")
                Button("Needs Attention") { model.sidebar = .attention }.keyboardShortcut("2")
                Button("History") { model.sidebar = .history }.keyboardShortcut("3")
                Divider()
            }
            CommandMenu("Change") {
                ForEach(ActionKind.allCases) { kind in
                    Button(kind.title) { model.choose(kind) }
                }
                Divider()
                Button("Apply") { NotificationCenter.default.post(name: .applyRequested, object: nil) }
                    .keyboardShortcut(.return)
                    .disabled(!model.canApply)
            }
        }

        Settings {
            SettingsView(model: model)
        }
    }

    private func showOnboardingIfNeeded() {
        #if DEBUG
        if let index = CommandLine.arguments.firstIndex(of: "-writeOnboardingSnapshots"),
           CommandLine.arguments.indices.contains(index + 1) {
            let folder = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            _ = try? MaclovingOnboarding.writeSnapshots(to: folder) { OnboardingContent.pages() }
            NSApp.terminate(nil)
            return
        }
        #endif
        MaclovingOnboarding.showIfNeeded { OnboardingContent.pages() }
    }
}

/// Opens files from Finder (Open With, the Dock icon, the Services menu) and tidies old backups at launch.
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        let days = AppSettings.shared.backupDays
        let store = AppDelegate.model?.store ?? BackupStore()
        Task.detached(priority: .background) {
            _ = store.prune(olderThan: days)
            await MainActor.run { AppDelegate.model?.reloadHistory() }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        AppDelegate.model?.add(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Stopping in the middle of a change would leave some files done and others not.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = AppDelegate.model, model.isWriting else { return .terminateNow }
        Task {
            while model.isWriting { try? await Task.sleep(for: .milliseconds(100)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppDelegate.model?.session?.shutDown()
    }

    /// NSServices entry "Edit Dates in Metadata Kit" (NSMessage `openFiles`).
    @objc func openFiles(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else {
            error.pointee = "No files were selected." as NSString
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        AppDelegate.model?.add(urls)
    }
}
