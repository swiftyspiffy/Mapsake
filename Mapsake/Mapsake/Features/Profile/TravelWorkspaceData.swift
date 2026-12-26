#if os(iOS) && !APPCLIP
import Foundation
import CoreLocation

/// A preview row number belongs to its source, even when other files contain the same UUID.
nonisolated struct WorkspaceRow: Identifiable, Sendable {
    let id: Int
    let name: String
    let country: String
    let status: String
    let kind: String
    let coordinate: CLLocationCoordinate2D?

    init(index: Int, row: BackupService.MarkDTO) {
        id = index
        name = row.name
        country = row.countryISO2 ?? ""
        status = row.status
        kind = row.kind
        if let lat = row.latitude, let lon = row.longitude,
           lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) {
            coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        } else { coordinate = nil }
    }

    /// Group selected points by lens. Never include visit dates, notes, or source metadata.
    static func kml(_ rows: [WorkspaceRow]) -> Data {
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document>
        """
        for lens in ["visited", "lived", "next"] {
            let points = rows.filter { $0.status == lens && $0.coordinate != nil }
            guard !points.isEmpty else { continue }
            xml += "<Folder><name>\(lens.capitalized)</name>\n"
            for row in points {
                guard let point = row.coordinate else { continue }
                let name = row.name.unicodeScalars.filter {
                    $0.value >= 32 && $0.value != 0xffff && $0.value != 0xfffe
                }.map(String.init).joined()
                    .replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;")
                xml += "<Placemark><name>\(name)</name><Point><coordinates>\(point.longitude),\(point.latitude)</coordinates></Point></Placemark>\n"
            }
            xml += "</Folder>\n"
        }
        return Data((xml + "</Document></kml>").utf8)
    }
}

nonisolated struct WorkspaceFile: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let copy: URL?
    let rows: [WorkspaceRow]
    var ready: Bool { copy != nil }

    /// Only direct, regular files in the chosen directory. Never follow links or descend into packages.
    static func stage(_ inputs: [URL], capacity: Int) -> [Self] {
        var files: [Self] = []
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        for input in inputs {
            guard !Task.isCancelled, files.count < capacity else { break }
            let scoped = input.startAccessingSecurityScopedResource()
            defer { if scoped { input.stopAccessingSecurityScopedResource() } }
            let values = try? input.resourceValues(forKeys: keys)
            let candidates: [URL]
            if values?.isDirectory == true && values?.isSymbolicLink != true {
                candidates = ((try? manager.contentsOfDirectory(at: input, includingPropertiesForKeys: Array(keys),
                    options: [.skipsHiddenFiles])) ?? []).filter {
                        ["csv", "txt", "xlsx", "json", "html", "htm"].contains($0.pathExtension.lowercased())
                    }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            } else { candidates = [input] }
            for url in candidates.prefix(capacity - files.count) {
                if Task.isCancelled { break }
                let info = try? url.resourceValues(forKeys: keys)
                let name = url.lastPathComponent
                guard info?.isRegularFile == true, info?.isSymbolicLink != true,
                      let copy = TemporaryFileStore.importCopy(of: url) else {
                    files.append(Self(name: name, copy: nil, rows: []))
                    continue
                }
                guard let doc = BackupService.parseImportDocument(copy),
                      !doc.marks.isEmpty || doc.backup?.containsRouteRecords == true else {
                    TemporaryFileStore.remove(copy)
                    files.append(Self(name: name, copy: nil, rows: []))
                    continue
                }
                let places = doc.backup == nil && doc.tripIt == nil
                    ? BackupService.resolveImportedLocations(doc.marks).marks : doc.marks
                let rows = places.enumerated().map { WorkspaceRow(index: $0.offset + 1, row: $0.element) }
                files.append(Self(name: name, copy: copy, rows: rows))
            }
        }
        return files
    }
}
#endif
