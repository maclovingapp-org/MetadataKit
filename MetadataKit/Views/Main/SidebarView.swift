import MetadataKitCore
import SwiftUI

/// The always-visible sidebar: library filters, kinds, added folders and History.
struct SidebarView: View {
    @Bindable var model: AppModel
    var addFiles: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                SidebarHeading(title: "Library")
                row("All Files", "photo.on.rectangle", .all)
                row("Needs Attention", "exclamationmark.triangle", .attention)

                SidebarHeading(title: "Kinds")
                ForEach(MediaKind.allCases, id: \.self) { kind in
                    row(kind == .photo ? "Photos" : kind == .raw ? "RAW" : "Videos", kind.symbol, .kind(kind))
                }

                if !model.sources.isEmpty {
                    SidebarHeading(title: "Folders")
                    ForEach(model.sources, id: \.self) { root in
                        row(root.lastPathComponent, "folder", .source(root))
                            .help(root.path)
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([root]) }
                                Divider()
                                Button("Remove from List") { model.removeSource(root) }
                            }
                    }
                }

                SidebarHeading(title: "Activity")
                SidebarRow(title: "History", symbol: "clock.arrow.circlepath", count: nil,
                           isSelected: model.sidebar == .history) { model.sidebar = .history }
            }
            .padding(.horizontal, Metrics.sidebarInset)
            .padding(.top, Metrics.trafficLightsInset - 12)
            .padding(.bottom, 8)
        }
        .scrollIndicators(.automatic)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: addFiles) {
                Label("Add Photos…", systemImage: "plus")
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .padding(.horizontal, Metrics.sidebarInset)
            .padding(.bottom, Metrics.sidebarInset)
            .padding(.top, 6)
            .help("Add photos, videos or folders (⌘O)")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }

    private func row(_ title: String, _ symbol: String, _ item: SidebarItem) -> some View {
        SidebarRow(title: title, symbol: symbol, count: model.count(for: item), isSelected: model.sidebar == item) {
            model.sidebar = item
        }
    }
}
