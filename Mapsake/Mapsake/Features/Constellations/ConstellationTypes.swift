import Foundation

/// A place node in the constellation: a ~25km cell of photos resolved once to its nearest
/// gazetteer city (or kept as a raw cell when nothing is near). Persisted with the index so
/// the engine never has to re-run gazetteer lookups.
nonisolated struct ConstellationPlace: Codable, Sendable, Identifiable, Hashable {
    var key: String            // "city:<gazetteer rawID>" or "cell:<hash>"
    var name: String
    var countryISO2: String?
    var lat: Double
    var lon: Double
    var id: String { key }

    /// Gazetteer-backed city names are localized only for display. The persisted index retains
    /// its stable source name so changing language never invalidates or rewrites photo metadata.
    var localizedName: String {
        guard key.hasPrefix("city:") else { return name }
        return PlaceNameLocalization.name(
            name, kind: .city, countryISO2: countryISO2, locale: .current
        )
    }
}

/// `nonisolated`: lock/file-based and read from detached tasks (the extractor batch loop, the
/// engine's scoring pass); without it the project's MainActor default isolation would hop
/// every background read back to the main actor.
nonisolated enum ConstellationIndex {
    /// One scene-classification hit (raw Vision identifier, NOT a motif: motif mapping happens
    /// at scoring time so vocabulary tuning never forces a re-index).
    struct LabelHit: Codable, Sendable {
        var id: String
        var c: Float
    }

    /// One indexed representative photo's visual features (the feature print lives in its own
    /// binary file, see `printData(for:)`).
    struct IndexedAsset: Codable, Sendable {
        var placeKey: String
        var date: Date?
        var labels: [LabelHit]     // top hits, confidence >= 0.1, descending
        var palette: [UInt32]      // up to 3 dominant colors, 0xRRGGBB, biggest cluster first
        var light: LightClass
        var hasPrint: Bool
    }

}
