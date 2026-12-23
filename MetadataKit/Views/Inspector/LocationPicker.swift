import MapKit
import MetadataKitCore
import SwiftUI

/// A sheet to pick a location: search for a place, or click the map to drop the pin.
struct LocationPicker: View {
    var initial: GPSCoordinate?
    var onChoose: (GPSCoordinate) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var position: MapCameraPosition = .automatic
    @State private var pin: CLLocationCoordinate2D?
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false
    @State private var searchError: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Search for a place", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await search() } }
                Button("Search") { Task { await search() } }
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || searching)
            }
            .padding(12)

            if !results.isEmpty {
                List(results, id: \.self) { item in
                    Button {
                        choose(item)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name ?? "Place")
                            if let address = item.address?.shortAddress {
                                Text(address).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                .frame(height: 130)
            } else if let searchError {
                Text(searchError).font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 8)
            }

            MapReader { proxy in
                Map(position: $position) {
                    if let pin {
                        Marker("Location", coordinate: pin)
                    }
                }
                .mapControls {
                    MapZoomStepper()
                    MapCompass()
                }
                .onTapGesture { point in
                    if let coordinate = proxy.convert(point, from: .local) { pin = coordinate }
                }
            }
            .frame(minHeight: 320)
            .accessibilityLabel("Map. Click to place the pin.")

            HStack {
                Text(pin.map { GPSCoordinate(latitude: $0.latitude, longitude: $0.longitude).text } ?? "Click the map to place the pin.")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .textSelection(.enabled)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Use This Location") {
                    if let pin { onChoose(GPSCoordinate(latitude: pin.latitude, longitude: pin.longitude)) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(pin == nil)
            }
            .padding(12)
        }
        .frame(width: 560, height: 560)
        .onAppear {
            if let initial {
                let coordinate = CLLocationCoordinate2D(latitude: initial.latitude, longitude: initial.longitude)
                pin = coordinate
                position = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 5000, longitudinalMeters: 5000))
            }
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searching = true
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        do {
            let response = try await MKLocalSearch(request: request).start()
            results = Array(response.mapItems.prefix(8))
            searchError = results.isEmpty ? "No places found." : nil
        } catch {
            results = []
            searchError = "Search isn’t available right now. You can still click the map."
        }
    }

    private func choose(_ item: MKMapItem) {
        let coordinate = item.location.coordinate
        pin = coordinate
        position = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 3000, longitudinalMeters: 3000))
        results = []
    }
}
