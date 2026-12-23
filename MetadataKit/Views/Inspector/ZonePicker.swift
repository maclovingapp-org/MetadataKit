import MetadataKitCore
import SwiftUI

/// Chooses a time zone: by region (one submenu level) or as a fixed UTC offset.
struct ZonePicker: View {
    @Binding var choice: ZoneChoice
    var allowsKeep: Bool

    private static let regions: [(String, [String])] = {
        let groups = Dictionary(grouping: TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") }) {
            String($0.split(separator: "/").first ?? "")
        }
        let wanted = ["Africa", "America", "Asia", "Atlantic", "Australia", "Europe", "Indian", "Pacific"]
        return wanted.compactMap { region in
            groups[region].map { (region, $0.sorted { DateText.zoneName($0) < DateText.zoneName($1) }) }
        }
    }()

    /// UTC−12:00 to UTC+14:00 in half hours, plus the three quarter-hour offsets in use.
    private static let offsets: [Int] = {
        var list = stride(from: -12 * 3600, through: 14 * 3600, by: 1800).map { $0 }
        list += [5 * 3600 + 2700, 8 * 3600 + 2700, 12 * 3600 + 2700]
        return list.sorted()
    }()

    var body: some View {
        Menu {
            if allowsKeep {
                Button("Keep Each File’s") { choice = .keep }
                Divider()
            }
            Button("This Mac (\(DateText.zoneName(TimeZone.current.identifier)))") {
                choice = .zone(TimeZone.current.identifier)
            }
            Divider()
            ForEach(Self.regions, id: \.0) { region, zones in
                Menu(region) {
                    ForEach(zones, id: \.self) { id in
                        Button("\(DateText.zoneName(id))  \(ZoneChoice.currentOffsetText(id))") { choice = .zone(id) }
                    }
                }
            }
            Divider()
            Menu("UTC Offset") {
                ForEach(Self.offsets, id: \.self) { offset in
                    Button(DateText.offset(offset)) { choice = .offset(offset) }
                }
            }
        } label: {
            Text(choice.title)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .menuStyle(.button)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Time zone")
        .accessibilityValue(choice.title)
    }
}
