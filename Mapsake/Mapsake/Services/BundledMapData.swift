import Foundation

/// Lossless bundle resources, expanded only in memory for the existing decoders. No cache files,
/// downloaded data, user-store migration, coordinate rounding or persistent duplicate copies.
nonisolated enum BundledMapData {
    static func load(_ name: String, bundle: Bundle = .main) throws -> Data {
        try Log.measure("storage.mapResourceDecode") {
            if let url = bundle.url(forResource: name, withExtension: "lzfse") {
                let packed = try Data(contentsOf: url, options: .mappedIfSafe)
                return try (packed as NSData).decompressed(using: .lzfse) as Data
            }
            // Allows older/test resource bundles. Never hide a corrupt packed resource behind
            // a second disk copy; shipped targets contain the compressed file only.
            guard let url = bundle.url(forResource: name, withExtension: nil) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return try Data(contentsOf: url, options: .mappedIfSafe)
        }
    }
}
