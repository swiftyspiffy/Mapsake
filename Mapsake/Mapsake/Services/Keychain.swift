//
//  Keychain.swift
//  Mapsake
//
//  Tiny string store in the Keychain — used for the Immich API key (a credential,
//  so it doesn't belong in UserDefaults).
//

import Foundation
import Security
import OSLog

enum Keychain {
    /// `synced: true` stores the item in the iCloud Keychain (`kSecAttrSynchronizable`): it then
    /// survives app deletion + reinstall AND syncs across the user's devices. Used for recovery
    /// secrets that must never be lost (the public-share manageKey, the Friends share code), so a
    /// dropped SwiftData/CloudKit field can't lock the user out of their own links.
    @discardableResult
    static func set(_ value: String?, for key: String, synced: Bool = false) -> Bool {
        set(value, for: key, synced: synced, accessible: kSecAttrAccessibleAfterFirstUnlock)
    }

    /// Device-bound secret storage for app-lock credentials. Unlike recovery credentials, these
    /// values must not migrate through iCloud Keychain or a device backup.
    @discardableResult
    static func setDeviceOnly(_ value: String?, for key: String) -> Bool {
        set(value, for: key, synced: false, accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
    }

    /// Device-bound credentials for connections that support background refresh. Keep app-lock
    /// credentials on the stricter unlocked-only path above.
    @discardableResult
    static func setDeviceOnlyForBackground(_ value: String?, for key: String) -> Bool {
        set(value, for: key, synced: false, accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    }

    private static func set(
        _ value: String?, for key: String, synced: Bool, accessible: CFString
    ) -> Bool {
        var base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
        ]
        if synced { base[kSecAttrSynchronizable as String] = kCFBooleanTrue as Any }
        guard let value, let data = value.data(using: .utf8) else {
            let status = SecItemDelete(base as CFDictionary)
            if status != errSecSuccess, status != errSecItemNotFound {
                Log.data.error("Keychain delete failed for \(key, privacy: .public): OSStatus \(status)")
            }
            return status == errSecSuccess || status == errSecItemNotFound
        }

        // Update in place first. Deleting before adding creates a one-way door: if the add fails,
        // a previously durable credential or recovery value has already been lost.
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessible,
        ]
        let updateStatus = SecItemUpdate(base as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else {
            Log.data.error("Keychain update failed for \(key, privacy: .public): OSStatus \(updateStatus)")
            return false
        }

        var add = base
        add[kSecValueData as String] = data
        // Recovery values use AfterFirstUnlock for background work. App-lock records pass the
        // stricter WhenUnlockedThisDeviceOnly class and never synchronize or migrate.
        add[kSecAttrAccessible as String] = accessible
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess {
            Log.data.error("Keychain set failed for \(key, privacy: .public): OSStatus \(status)")
        }
        return status == errSecSuccess
    }

    static func get(_ key: String, synced: Bool = false) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if synced { query[kSecAttrSynchronizable as String] = kCFBooleanTrue as Any }
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
