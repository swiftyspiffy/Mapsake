import Foundation
import Security
import XCTest
@testable import Mapsake

@MainActor
final class CalendarCredentialTests: XCTestCase {
    func testPendingGoogleReviewRejectsAuthorizationWithoutChangingExistingCredentialsOrSelection() async throws {
        #if DEBUG || (GOOGLE_CALENDAR_REVIEW && targetEnvironment(simulator))
        throw XCTSkip("Consent is enabled only for a development or review simulator build")
        #else
        guard !GoogleCalendarConfig.allowsNewConnections else {
            XCTFail("Shipping and benchmark builds must block new Calendar consent")
            return
        }
        let key = "tests.calendar.review.\(UUID().uuidString)"
        let previousOptions = CalendarNextOptions.current
        defer { Keychain.setDeviceOnly(nil, for: key); CalendarNextOptions.current = previousOptions }
        let data = try JSONSerialization.data(withJSONObject: [
            "refreshToken": "fixture-refresh", "scopes": GoogleCalendarConfig.scopes.sorted()])
        let value = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(Keychain.setDeviceOnlyForBackground(value, for: key))
        var options = CalendarNextOptions()
        options.googleCalendarIDs = ["fixture-calendar"]
        options.automatic = true
        CalendarNextOptions.current = options
        let auth = GoogleCalendarAuth(credentialKey: key)
        XCTAssertTrue(auth.connected)
        do {
            try await auth.signIn()
            XCTFail("Unverified Calendar authorization must fail before opening a browser")
        } catch {
            XCTAssertEqual(error as? CalendarNextError, .googleReviewPending)
        }
        XCTAssertTrue(auth.connected)
        XCTAssertEqual(Keychain.get(key), value)
        XCTAssertEqual(CalendarNextOptions.current, options)
        #endif
    }

    func testUnavailableCredentialCanBeRestoredWithoutSigningInAgain() throws {
        let key = "tests.calendar.restore.\(UUID().uuidString)"
        defer { Keychain.setDeviceOnly(nil, for: key) }
        let auth = GoogleCalendarAuth(credentialKey: key)
        XCTAssertFalse(auth.connected)
        let data = try JSONSerialization.data(withJSONObject: [
            "refreshToken": "fixture-refresh", "scopes": GoogleCalendarConfig.scopes.sorted()])
        let value = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(Keychain.setDeviceOnly(value, for: key))
        auth.restoreConnectionIfAvailable()
        XCTAssertTrue(auth.connected)
        XCTAssertEqual(Keychain.get(key), value)
        var attributes: CFTypeRef?
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key, kSecReturnAttributes as String: true]
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &attributes), errSecSuccess)
        XCTAssertEqual((attributes as? [String: Any])?[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    func testBackgroundCredentialMigrationKeepsAppLockCredentialsUnlockedOnly() throws {
        let background = "tests.calendar.background.\(UUID().uuidString)"
        let appLock = "tests.calendar.applock.\(UUID().uuidString)"
        defer { Keychain.setDeviceOnly(nil, for: background); Keychain.setDeviceOnly(nil, for: appLock) }
        XCTAssertTrue(Keychain.setDeviceOnly("fixture-refresh", for: background))
        XCTAssertTrue(Keychain.setDeviceOnly("fixture-lock", for: appLock))
        XCTAssertTrue(Keychain.setDeviceOnlyForBackground("fixture-refresh", for: background))
        XCTAssertEqual(Keychain.get(background), "fixture-refresh")
        for (key, expected) in [(background, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly),
                                (appLock, kSecAttrAccessibleWhenUnlockedThisDeviceOnly)] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var result: CFTypeRef?
            XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
            let attributes = try XCTUnwrap(result as? [String: Any])
            XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String, expected as String)
            XCTAssertNotEqual(attributes[kSecAttrSynchronizable as String] as? Bool, true)
        }
    }
}
