//
//  RemoteMCPSettings.swift
//  Mapsake
//
//  Opt-in policy and durable relay credentials. Relay identity/key live in the synchronizable
//  Keychain so the user's own Mapsake devices can process the same encrypted inbox after iCloud
//  merges their authoritative travel store. No credential enters a backup export.
//

import Foundation
import Security

enum RemoteMCPSettings {
    static let enabledKey = "remoteMCP.enabled"
    static let relayIDKey = "remoteMCP.relayID"
    static let relayKeyKey = "remoteMCP.relayKey"
    static let tokenVersionKey = "remoteMCP.tokenVersion"
    static let includeNotesKey = "remoteMCP.includeNotes"
    static let includePhotoMetadataKey = "remoteMCP.includePhotoMetadata"
    static let includeStampsKey = "remoteMCP.includeStamps"
    static let allowWriteKey = "remoteMCP.allowWrite"
    static let allowImportKey = "remoteMCP.allowImport"
    static let allowExportKey = "remoteMCP.allowExport"
    static let lastSnapshotDateKey = "remoteMCP.lastSnapshotDate"
    static let lastSnapshotSignatureKey = "remoteMCP.lastSnapshotSignature"
    static let lastErrorKey = "remoteMCP.lastError"
    static let processedOperationsKey = "remoteMCP.processedOperations"
    static let lastCleanupDateKey = "remoteMCP.lastCleanupDate"

    static var isEnabled: Bool {
        get { Keychain.get(enabledKey, synced: true) == "1" }
        set { Keychain.set(newValue ? "1" : nil, for: enabledKey, synced: true) }
    }

    static var includeNotes: Bool {
        get { syncedPolicy(includeNotesKey, default: false) }
        set { setSyncedPolicy(newValue, for: includeNotesKey) }
    }

    static var includePhotoMetadata: Bool {
        get { syncedPolicy(includePhotoMetadataKey, default: true) }
        set { setSyncedPolicy(newValue, for: includePhotoMetadataKey) }
    }

    static var includeStamps: Bool {
        get { syncedPolicy(includeStampsKey, default: false) }
        set { setSyncedPolicy(newValue, for: includeStampsKey) }
    }

    static var allowWrite: Bool {
        get { syncedPolicy(allowWriteKey, default: true) }
        set { setSyncedPolicy(newValue, for: allowWriteKey) }
    }

    static var allowImport: Bool {
        get { syncedPolicy(allowImportKey, default: true) }
        set { setSyncedPolicy(newValue, for: allowImportKey) }
    }

    static var allowExport: Bool {
        get { syncedPolicy(allowExportKey, default: true) }
        set { setSyncedPolicy(newValue, for: allowExportKey) }
    }

    /// Relay credentials are shared through iCloud Keychain, so privacy/action policy must travel
    /// with them. Otherwise a second Mapsake device with local defaults could silently widen a
    /// scope the user disabled elsewhere. The UserDefaults fallback migrates any prerelease value
    /// and preserves a local narrowing if synchronizable Keychain is temporarily unavailable.
    private static func syncedPolicy(_ key: String, default defaultValue: Bool) -> Bool {
        if let value = Keychain.get(key, synced: true) { return value == "1" }
        if let legacy = UserDefaults.standard.object(forKey: key) as? Bool {
            if Keychain.set(legacy ? "1" : "0", for: key, synced: true) {
                UserDefaults.standard.removeObject(forKey: key)
            }
            return legacy
        }
        return defaultValue
    }

    private static func setSyncedPolicy(_ value: Bool, for key: String) {
        if Keychain.set(value ? "1" : "0", for: key, synced: true) {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(value, forKey: key)
        }
    }

    static var scopes: [String] {
        var result = ["mapsake.read"]
        if allowWrite { result.append("mapsake.write") }
        if allowImport { result.append("mapsake.import") }
        if allowExport { result.append("mapsake.export") }
        return result
    }

    static func credentials(createIfMissing: Bool) -> (relayID: String, relayKey: Data, tokenVersion: String)? {
        let existingID = Keychain.get(relayIDKey, synced: true)
        let existingKey = Keychain.get(relayKeyKey, synced: true).flatMap { Data(base64Encoded: $0) }
        let version = Keychain.get(tokenVersionKey, synced: true) ?? "1"
        if let existingID, existingID.count == 32, let existingKey, existingKey.count == 32 {
            return (existingID, existingKey, version)
        }
        guard createIfMissing else { return nil }
        var idBytes = Data(count: 16)
        var keyBytes = Data(count: 32)
        let idStatus = idBytes.withUnsafeMutableBytes { bytes in
            SecRandomCopyBytes(kSecRandomDefault, 16, bytes.baseAddress!)
        }
        let keyStatus = keyBytes.withUnsafeMutableBytes { bytes in
            SecRandomCopyBytes(kSecRandomDefault, 32, bytes.baseAddress!)
        }
        guard idStatus == errSecSuccess, keyStatus == errSecSuccess else { return nil }
        let id = idBytes.map { String(format: "%02x", $0) }.joined()
        // Write the two recovery values before the enabled marker. A partial Keychain failure can
        // therefore never advertise a relay whose encryption key is missing.
        guard Keychain.set(id, for: relayIDKey, synced: true),
              Keychain.set(keyBytes.base64EncodedString(), for: relayKeyKey, synced: true),
              Keychain.set(version, for: tokenVersionKey, synced: true) else { return nil }
        return (id, keyBytes, version)
    }

    static func rotateCredentials() -> (relayID: String, relayKey: Data, tokenVersion: String)? {
        let next = (Int(Keychain.get(tokenVersionKey, synced: true) ?? "1") ?? 1) + 1
        // Remove the identity only after disabling access. A new identity is generated on demand;
        // a failed generation leaves Remote AI Access safely off, never half-rekeyed.
        isEnabled = false
        Keychain.set(nil, for: relayIDKey, synced: true)
        Keychain.set(nil, for: relayKeyKey, synced: true)
        Keychain.set(String(next), for: tokenVersionKey, synced: true)
        return credentials(createIfMissing: true)
    }

    static var lastSnapshotDate: Date? {
        get {
            let value = UserDefaults.standard.double(forKey: lastSnapshotDateKey)
            return value > 0 ? Date(timeIntervalSince1970: value) : nil
        }
        set { UserDefaults.standard.set(newValue?.timeIntervalSince1970 ?? 0, forKey: lastSnapshotDateKey) }
    }

    static var lastError: String? {
        get { UserDefaults.standard.string(forKey: lastErrorKey) }
        set { UserDefaults.standard.set(newValue, forKey: lastErrorKey) }
    }

    static func recordProcessed(_ operationID: String) {
        var values = processedOperations
        values.removeAll { $0 == operationID }
        values.append(operationID)
        if values.count > 400 { values.removeFirst(values.count - 400) }
        UserDefaults.standard.set(values, forKey: processedOperationsKey)
    }

    static var processedOperations: [String] {
        UserDefaults.standard.stringArray(forKey: processedOperationsKey) ?? []
    }
}
