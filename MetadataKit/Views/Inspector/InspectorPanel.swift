import SwiftUI

/// The Macloving inspector: one inset, rounded, flat panel with a capsule tab strip. Its width is reserved in
/// the parent layout (never overlaid on the table).
struct InspectorPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            CapsuleTabs(selection: $model.inspectorTab)
                .padding(.horizontal, Metrics.inspectorPadding - 4)
                .padding(.top, Metrics.inspectorPadding - 4)
                .padding(.bottom, 8)
            ScrollView {
                Group {
                    switch model.inspectorTab {
                    case .change: ChangePane(model: model)
                    case .dates: DatesPane(model: model)
                    case .info: InfoPane(model: model)
                    }
                }
                .padding(.horizontal, Metrics.inspectorPadding)
                .padding(.top, 4)
                .padding(.bottom, Metrics.inspectorPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
        }
        .frame(width: Metrics.inspectorWidth)
        .frame(maxHeight: .infinity)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: Metrics.inspectorRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Metrics.inspectorRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
    }
}

/// A quiet capsule track with a capsule selection: selected height = track height − 2 × inset.
struct CapsuleTabs: View {
    @Binding var selection: InspectorTab
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(InspectorTab.allCases) { tab in
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { selection = tab }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 14)
                        Text(tab.title)
                            .font(.body.weight(selection == tab ? .semibold : .regular))
                            .lineLimit(1)
                    }
                    .foregroundStyle(selection == tab ? .primary : .secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: Metrics.tabSelectedHeight)
                    .background {
                        if selection == tab {
                            Capsule()
                                .fill(Palette.tabSelected)
                                .shadow(color: .black.opacity(0.08), radius: 1, y: 0.5)
                                .matchedGeometryEffect(id: "selection", in: namespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(tab.title)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selection == tab ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(Metrics.tabTrackInset)
        .frame(height: Metrics.tabTrackHeight)
        .background(Palette.tabTrack, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector sections")
    }
}

/// A titled group inside the inspector, with shared spacing.
struct InspectorSection<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 14)
    }
}

/// A label/value row with the value trailing.
struct InspectorRow<Value: View>: View {
    var label: String
    @ViewBuilder var value: Value

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 8)
            value
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The no-selection state, centred in the inspector body.
struct InspectorEmpty: View {
    var symbol: String
    var title: String
    var message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
        .padding(.horizontal, 8)
    }
}
