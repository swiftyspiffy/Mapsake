import Foundation

/// One located photo's filter-relevant metadata.
nonisolated struct PhotoMeta: Codable, Sendable, Equatable {
    static let unknownDevice = "Unknown device"
    var lat: Double
    var lon: Double
    var date: Date?
    var device: String?      // TIFF model, e.g. "iPhone 15 Pro"; nil when unknown / not local
    var altitude: Double?    // meters; nil when GPS altitude is unknown
    var speed: Double?       // meters/second; nil when unknown (most still photos)
    var screenshot: Bool
    var edited: Bool
    /// PhotoKit modification watermark. A changed asset is re-read instead of skipped forever.
    var modifiedAt: Date? = nil
}

