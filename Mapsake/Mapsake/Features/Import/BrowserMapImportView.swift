import SwiftUI
import OSLog

/// A fixed-origin, bounded read before entering the native no-write import preview.
struct BrowserMapImportView: View {
    let id: String
    let prepare: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: Snapshot?
    @State private var error: String?

    struct Snapshot: Decodable, Sendable {
        let version: Int
        let title: String
        let places: [Place]
    }
    struct Place: Decodable, Sendable {
        let kind: String
        let id: String
        let name: String
        let countryISO2: String
        let regionCode: String?
        let latitude: Double
        let longitude: Double
        let status: String
    }

    static func mapID(from url: URL) -> String? {
        let parts = url.path.split(separator: "/").map(String.init)
        let id: String
        if url.scheme == "https", url.host == "mapsake.app", parts.count == 3,
           parts[0] == "open", parts[1] == "map" { id = parts[2] }
        else if DeepLink.isAppURL(url), url.host == "map", parts.count == 1 { id = parts[0] }
        else { return nil }
        guard id.utf8.count == 12, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { return nil }
        return id
    }

    var body: some View {
        NavigationStack {
            List {
                if let snapshot {
                    Section {
                        Label(snapshot.title, systemImage: "globe.americas.fill").font(.title2.bold())
                        Text("Review the places and their lists before adding them. Nothing changes until you approve the import.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(TravelStatus.allCases) { status in
                        let places = snapshot.places.filter { $0.status == status.rawValue }
                        if !places.isEmpty {
                            Section {
                                ForEach(Array(places.enumerated()), id: \.offset) { _, place in
                                    Label(place.name, systemImage: PlaceKind(rawValue: place.kind)?.systemImage ?? PlaceKind.custom.systemImage)
                                }
                            } header: { Text(status.localizedTitle) }
                        }
                    }
                    Section {
                        Button("Review additions in Mapsake") { continueImport(snapshot) }
                            .font(.headline).accessibilityIdentifier("browserMap.review")
                    } footer: { Text("Existing records and repeat visits are preserved. You can cancel the review.") }
                } else if let error {
                    ContentUnavailableView("Couldn't load this map", systemImage: "globe", description: Text(error))
                    Button("Try again") { Task { await load() } }
                } else { ProgressView("Loading shared map") }
            }
            .navigationTitle("Add a travel map")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { await load() }
        }
    }

    private func load() async {
        error = nil
        do {
            let url = URL(string: "https://mapsake.app/s/\(id)/data")!
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            let (bytes, response) = try await URLSession.sameOriginHTTPS.bytes(for: request)
            guard let response = response as? HTTPURLResponse, response.statusCode == 200,
                  response.url?.isHTTPS == true, response.url?.host == "mapsake.app", response.expectedContentLength <= 512_000 else {
                throw ImportTemplateEngineError.unreadableFile
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 512_000 else { throw ImportTemplateEngineError.fileTooLarge }
                data.append(byte)
            }
            let value = try JSONDecoder().decode(Snapshot.self, from: data)
            guard value.version == 1, !value.places.isEmpty, value.places.count <= 1000,
                  value.places.allSatisfy({ ["country", "region", "city"].contains($0.kind)
                    && TravelStatus(rawValue: $0.status) != nil && $0.latitude.isFinite && $0.longitude.isFinite
                    && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude) }) else {
                throw ImportTemplateEngineError.unsupportedFormat
            }
            snapshot = value
            Log.imports.info("Shared browser map loaded for review: \(value.places.count, privacy: .public) places")
        } catch {
            self.error = error.localizedDescription
            Log.imports.error("Shared browser map read failed: \(error.localizedDescription)")
        }
    }

    private func continueImport(_ snapshot: Snapshot) {
        do {
            let marks = snapshot.places.map { place -> BackupService.MarkDTO in
                var mark = BackupService.MarkDTO(row: place.status, kind: place.kind, name: place.name,
                    subtitle: nil, countryISO2: place.countryISO2, regionCode: place.regionCode,
                    continentCode: nil, latitude: place.latitude, longitude: place.longitude,
                    startDate: nil, endDate: nil, note: nil)
                mark.gazetteerID = place.id
                return mark
            }
            let file = BackupService.BackupFile(app: BackupService.formatName, schemaVersion: BackupService.schemaVersion,
                exportedAt: .now, profileName: snapshot.title, marks: marks)
            let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
            let url = TemporaryFileStore.makeURL(fileName: "mapsake-web-map.json")
            try encoder.encode(file).write(to: url, options: .atomic)
            prepare(url)
            dismiss()
        } catch { self.error = error.localizedDescription; Log.imports.error("Shared map preparation failed: \(error.localizedDescription)") }
    }
}
