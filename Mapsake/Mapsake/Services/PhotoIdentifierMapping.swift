import Photos

/// Identifier mapping opens the Photos database even for an empty request. On iPadOS 27,
/// doing that before consent can synchronously wait for authorization during root bootstrap,
/// preventing the first UI (including onboarding) from rendering. Only explicit import flows
/// may request access. An empty result here means unresolved, never permission to delete data.
nonisolated enum PhotoIdentifierMapping {
    static func resolve<Key: Hashable, Value>(
        _ identifiers: [Key],
        authorization: () -> PHAuthorizationStatus = { PHPhotoLibrary.authorizationStatus(for: .readWrite) },
        lookup: ([Key]) -> [Key: Value]
    ) -> [Key: Value] {
        guard !identifiers.isEmpty else { return [:] }
        let status = authorization()
        guard status == .authorized || status == .limited else { return [:] }
        return lookup(identifiers)
    }

    static func localIdentifiers(for identifiers: [PHCloudIdentifier]) -> [PHCloudIdentifier: Result<String, Error>] {
        resolve(identifiers) { requested in
            Log.measure("photos.identifierMapping") {
                PHPhotoLibrary.shared().localIdentifierMappings(for: requested)
            }
        }
    }

    static func cloudIdentifiers(for identifiers: [String]) -> [String: Result<PHCloudIdentifier, Error>] {
        resolve(identifiers) { requested in
            Log.measure("photos.identifierMapping") {
                PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: requested)
            }
        }
    }

    /// Absence is not deletion when a cloud reference is unresolved, or access changed
    /// during the lookup. In particular, a permission guard returning [:] must keep stamps.
    static func confirmsMissingAsset(
        localIdentifier: String?, cloudIdentifier: String?,
        authorization: () -> PHAuthorizationStatus,
        localAssetExists: (String) -> Bool,
        resolveCloudIdentifier: (String) -> String?
    ) -> Bool {
        guard authorization() == .authorized else { return false }
        if let localIdentifier, localAssetExists(localIdentifier) { return false }
        if let cloudIdentifier {
            guard let resolved = resolveCloudIdentifier(cloudIdentifier) else { return false }
            if localAssetExists(resolved) { return false }
        } else if localIdentifier == nil {
            return false
        }
        return authorization() == .authorized
    }
}
