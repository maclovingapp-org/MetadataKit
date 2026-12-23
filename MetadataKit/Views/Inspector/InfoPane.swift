import MapKit
import MetadataKitCore
import SwiftUI

/// Facts about the selected file: preview, camera, size, location and where it is.
struct InfoPane: View {
    @Bindable var model: AppModel

    var body: some View {
        let files = model.selectedFiles
        if files.isEmpty {
            InspectorEmpty(symbol: "info.circle", title: "No Selection",
                           message: "Select a file to see its camera, size and location.")
        } else if files.count == 1, let file = files.first {
            SingleFileInfo(file: file)
        } else {
            let photos = files.filter { $0.kind != .video }.count
            let withGPS = files.filter { $0.gps != nil }.count
            let size = files.compactMap(\.fileSize).reduce(0, +)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(files.count) Files Selected").font(.headline)
                InspectorSection(title: "Summary") {
                    InspectorRow(label: "Photos") { Text(photos, format: .number) }
                    InspectorRow(label: "Videos") { Text(files.count - photos, format: .number) }
                    InspectorRow(label: "With Location") { Text(withGPS, format: .number) }
                    InspectorRow(label: "Total Size") { Text(Int64(size), format: .byteCount(style: .file)) }
                }
            }
            .monospacedDigit()
        }
    }
}

private struct SingleFileInfo: View {
    var file: MediaFile

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Thumbnail(url: file.url, size: 240, fallbackSymbol: file.kind.symbol, cornerRadius: 8)
                .frame(maxWidth: .infinity)
                .frame(height: 180)
            Text(file.name)
                .font(.headline)
                .lineLimit(2)
                .truncationMode(.middle)
                .padding(.top, 10)
                .textSelection(.enabled)

            InspectorSection(title: "File") {
                InspectorRow(label: "Kind") { Text(file.kind.title + " · " + file.url.pathExtension.uppercased()) }
                if let size = file.fileSize {
                    InspectorRow(label: "Size") { Text(size, format: .byteCount(style: .file)) }
                }
                if let w = file.details.width, let h = file.details.height {
                    InspectorRow(label: "Dimensions") { Text("\(w) × \(h)").monospacedDigit() }
                }
                if let duration = file.details.duration {
                    InspectorRow(label: "Duration") {
                        Text(Duration.seconds(duration), format: .time(pattern: .minuteSecond)).monospacedDigit()
                    }
                }
                if let sidecar = file.sidecar {
                    InspectorRow(label: "Sidecar") { Text(sidecar.lastPathComponent).lineLimit(1).truncationMode(.middle) }
                }
                if !file.isWritable {
                    Label("Metadata Kit can read this format but not change it. Finder dates can still change.",
                          systemImage: "lock")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if file.details.camera != nil || file.details.lens != nil || file.details.software != nil {
                InspectorSection(title: "Camera") {
                    if let camera = file.details.camera { InspectorRow(label: "Model") { Text(camera).lineLimit(2) } }
                    if let lens = file.details.lens { InspectorRow(label: "Lens") { Text(lens).lineLimit(2) } }
                    if let software = file.details.software { InspectorRow(label: "Software") { Text(software).lineLimit(2) } }
                }
            }

            InspectorSection(title: "Location") {
                if let gps = file.gps {
                    let coordinate = CLLocationCoordinate2D(latitude: gps.latitude, longitude: gps.longitude)
                    Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 3000,
                                                                    longitudinalMeters: 3000)),
                        interactionModes: []) {
                        Marker(file.name, coordinate: coordinate)
                    }
                    .frame(height: 130)
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.inspectorRadius - Metrics.inspectorPadding + 4,
                                                style: .continuous))
                    .accessibilityLabel("Map of \(gps.text)")
                    Text(gps.text).monospacedDigit().textSelection(.enabled)
                } else {
                    Text("No location").foregroundStyle(.tertiary)
                }
            }

            InspectorSection(title: "Where") {
                Text(file.url.deletingLastPathComponent().path)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                    .buttonStyle(.link)
            }
        }
    }
}
