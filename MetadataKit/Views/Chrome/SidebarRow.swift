import SwiftUI

/// The one compact navigation row (main sidebar and Settings categories): 13 pt label, 14 pt symbol in an
/// 18 pt column, 8 pt gap, 28 pt height, 8 pt corners.
struct SidebarRow: View {
    var title: String
    var symbol: String
    var count: Int?
    var isSelected: Bool
    var action: () -> Void

    @State private var isHovered = false
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        Button(action: action) {
            HStack(spacing: Metrics.iconToLabel) {
                Image(systemName: symbol)
                    .font(.system(size: 14))
                    .frame(width: Metrics.iconColumn)
                    .foregroundStyle(isSelected ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.body.weight(isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if let count {
                    Text(count, format: .number)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 8)
            .frame(height: Metrics.rowHeight)
            .background {
                RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
                    .fill(background)
            }
            .contentShape(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(count.map { "\($0)" } ?? "")
    }

    private var background: Color {
        if isSelected {
            return activeState == .inactive ? Palette.hover : Palette.accent.opacity(0.16)
        }
        return isHovered ? Palette.hover.opacity(0.6) : .clear
    }
}

/// An 11 pt semibold section heading in a sidebar.
struct SidebarHeading: View {
    var title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 12)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}
