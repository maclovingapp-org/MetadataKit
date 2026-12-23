import AppKit
import SwiftUI

/// The Macloving main-window profile (see Docs/macloving-mac-ui.md, section 11). Every view takes its
/// numbers from here; none uses literals for these relationships.
enum Metrics {
    static let sidebarWidth: CGFloat = 228
    static let containerMargin: CGFloat = 12
    static let containerRadius: CGFloat = 12
    static let barControlHeight: CGFloat = 36
    static let barSpacing: CGFloat = 10
    static let trafficLightsInset: CGFloat = 46

    // Compact sidebar scale (section 6).
    static let rowHeight: CGFloat = 28
    static let rowRadius: CGFloat = 8
    static let iconColumn: CGFloat = 18
    static let iconToLabel: CGFloat = 8
    static let sidebarInset: CGFloat = 12

    // Inspector (section 6): inset rounded flat panel with a capsule tab strip.
    static let inspectorWidth: CGFloat = 288
    static let inspectorRadius: CGFloat = 18
    static let gutter: CGFloat = 12
    static let tabTrackHeight: CGFloat = 32
    static let tabTrackInset: CGFloat = 3
    static var tabSelectedHeight: CGFloat { tabTrackHeight - 2 * tabTrackInset }
    static let inspectorPadding: CGFloat = 14

    // Table column minimums; with the inspector they set the window's minimum width so the table never
    // needs to scroll sideways.
    static let nameColumnMin: CGFloat = 170
    static let dateColumnMin: CGFloat = 128
    static let afterColumnMin: CGFloat = 150
    static let createdColumnMin: CGFloat = 120
    static var tableMinWidth: CGFloat { nameColumnMin + dateColumnMin + afterColumnMin + createdColumnMin + 24 }
    static var windowMinWidth: CGFloat {
        sidebarWidth + tableMinWidth + gutter + inspectorWidth + containerMargin * 2
    }
    static let windowMinHeight: CGFloat = 560
}

/// Colour roles. Views never use colour literals.
enum Palette {
    static let container = Color(nsColor: .controlBackgroundColor)
    static let separator = Color(nsColor: .separatorColor)
    static let hover = Color(nsColor: .quaternaryLabelColor)
    static let panel = Color(nsColor: .quaternaryLabelColor).opacity(0.6)
    static let tabTrack = Color(nsColor: .quaternaryLabelColor).opacity(0.7)
    static let tabSelected = Color(nsColor: .controlBackgroundColor)
    static let warning = Color(nsColor: .systemOrange)
    static let error = Color(nsColor: .systemRed)
    static let success = Color(nsColor: .systemGreen)
    static let accent = Color(nsColor: .controlAccentColor)
}

/// The translucent surface behind the sidebar and the container's margins.
struct WindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The bar each screen draws first inside the container.
struct TopBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GlassEffectContainer(spacing: Metrics.barSpacing) {
            HStack(spacing: Metrics.barSpacing) { content }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
    }
}

/// A capsule holding related bar buttons.
struct BarGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, 3)
            .frame(height: Metrics.barControlHeight)
            .glassEffect(.regular.interactive(), in: .capsule)
    }
}

struct BarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .padding(.horizontal, 8)
            .frame(minWidth: 32, minHeight: Metrics.barControlHeight - 6)
            .opacity(isEnabled ? 1 : 0.35)
            .background(isHovered && isEnabled ? Palette.hover : .clear, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
    }
}

/// An icon-only bar button with its tooltip and accessibility label.
struct BarIconButton: View {
    var title: String
    var symbol: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 18, height: 18)
        }
        .buttonStyle(BarButtonStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}

struct BarSearchField: View {
    @Binding var text: String
    var prompt: String
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused(focus)
                .accessibilityLabel(prompt)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear Search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Metrics.barControlHeight)
        .frame(minWidth: 150, idealWidth: 220, maxWidth: 260)
        .glassEffect(.regular, in: .capsule)
    }
}

/// Title with a subtitle under it, the leading item of a top bar.
struct BarTitle: View {
    var title: String
    var subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .layoutPriority(1)
    }
}
