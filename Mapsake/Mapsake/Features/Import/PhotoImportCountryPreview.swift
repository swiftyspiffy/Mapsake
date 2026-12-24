import Foundation
import OSLog

/// Ephemeral display feedback for the photo-reading phase. Uses the same filters and polygon
/// attribution as photo-derived countries, without saving marks or changing the review result.
actor PhotoImportCountryPreview {
    private var cells: [ImportEngine.GeoCell: (iso: String, region: String?)] = [:]
    private var seen: Set<String> = []

    func consume(_ metadata: [String: PhotoMeta]) -> [String] {
        guard !Task.isCancelled else { return [] }
        return Log.measure("import.countryPreview") {
            let points = PhotoMetadataStore.filteredPoints(metadata)
            let resolved = ImportEngine.resolvePhotoRegions(points, reusing: &cells, logResults: false)
            // Preview state is bounded even for a library spread across many thousands of cells.
            if cells.count > 8_192 { cells.removeAll(keepingCapacity: true) }
            guard !Task.isCancelled else { return [] }
            let discovered = Set(resolved.filter { $0.kind == .country }.map(\.countryISO2))
                .subtracting(seen).sorted()
            seen.formUnion(discovered)
            if !discovered.isEmpty {
                Log.imports.debug("Import preview discovered \(discovered.count, privacy: .public) new country(s)")
            }
            return discovered
        }
    }
}
