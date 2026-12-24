//
//  AppLock.swift
//  Mapsake
//
//  Optional, device-local privacy gate. It never reads, rewrites, encrypts, or migrates travel
//  data. A Mapsake PIN verifier lives only in the device-bound Keychain.
//

import CryptoKit
import Foundation
import LocalAuthentication
import Observation
import OSLog
import Security
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum AppLockLifecycleEvent: Equatable, Sendable {
    case coldLaunch, inactive, background, active
}

enum AppLockTimeout: String, CaseIterable, Identifiable, Sendable {
    case immediately, oneMinute, fiveMinutes, fifteenMinutes, oneHour

    var id: String { rawValue }
    var seconds: TimeInterval {
        switch self {
        case .immediately: 0
        case .oneMinute: 60
        case .fiveMinutes: 5 * 60
        case .fifteenMinutes: 15 * 60
        case .oneHour: 60 * 60
        }
    }
    var title: LocalizedStringKey {
        switch self {
        case .immediately: "Immediately"
        case .oneMinute: "After 1 minute"
        case .fiveMinutes: "After 5 minutes"
        case .fifteenMinutes: "After 15 minutes"
        case .oneHour: "After 1 hour"
        }
    }
}

enum AppLockPolicy {
    static func shouldLock(
        event: AppLockLifecycleEvent,
        biometricEnabled: Bool,
        pinEnabled: Bool,
        authenticationInProgress: Bool,
        protectedSystemActivityInProgress: Bool = false,
        timeout: AppLockTimeout = .immediately,
        inactiveSince: Date? = nil,
        now: Date = .now
    ) -> Bool {
        guard biometricEnabled || pinEnabled else { return false }
        switch event {
        case .coldLaunch:
            return true
        case .background:
            return timeout == .immediately
        case .inactive:
            return !authenticationInProgress && !protectedSystemActivityInProgress
                && timeout == .immediately
        case .active:
            guard !authenticationInProgress, !protectedSystemActivityInProgress,
                  let inactiveSince else { return false }
            return now.timeIntervalSince(inactiveSince) >= timeout.seconds
        }
    }

    static func requiresPassportScanWarning(isEnabled: Bool, timeout: AppLockTimeout) -> Bool {
        isEnabled && timeout == .immediately
    }
}

enum AppLockAutomaticBiometricPolicy {
    static func shouldSchedule(
        isLocked: Bool,
        biometricEnabled: Bool,
        isAuthenticating: Bool,
        hasAttemptedCurrentLock: Bool
    ) -> Bool {
        isLocked && biometricEnabled && !isAuthenticating && !hasAttemptedCurrentLock
    }

    static func shouldRequest(
        isLocked: Bool,
        biometricEnabled: Bool,
        isAuthenticating: Bool,
        hasAttemptedCurrentLock: Bool,
        applicationIsActive: Bool
    ) -> Bool {
        shouldSchedule(
            isLocked: isLocked,
            biometricEnabled: biometricEnabled,
            isAuthenticating: isAuthenticating,
            hasAttemptedCurrentLock: hasAttemptedCurrentLock)
            && applicationIsActive
    }
}

enum ExportProtectionPolicy {
    static func requiresPIN(hasPIN: Bool, exportProtectionEnabled: Bool) -> Bool {
        hasPIN && exportProtectionEnabled
    }
}

enum AppLockAttemptPolicy {
    static let attemptsBeforeDelay = 5
    static let retryDelay: TimeInterval = 30

    static func retryAfter(failedAttempts: Int, now: Date) -> Date? {
        guard failedAttempts > 0,
              failedAttempts.isMultiple(of: attemptsBeforeDelay) else { return nil }
        return now.addingTimeInterval(retryDelay)
    }
}

struct AppLockPINRecord: Codable, Equatable, Sendable {
    static let currentVersion = 1
    static let defaultRounds = 20_000

    let version: Int
    let rounds: Int
    let salt: Data
    let digest: Data

    static func make(pin: String, rounds: Int = defaultRounds) -> AppLockPINRecord {
        var salt = Data(count: 16)
        salt.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            _ = SecRandomCopyBytes(kSecRandomDefault, buffer.count, base)
        }
        return AppLockPINRecord(
            version: currentVersion,
            rounds: rounds,
            salt: salt,
            digest: derive(pin: pin, salt: salt, rounds: rounds))
    }

    func matches(_ pin: String) -> Bool {
        guard version == Self.currentVersion, rounds > 0 else { return false }
        return Self.constantTimeEqual(
            digest,
            Self.derive(pin: pin, salt: salt, rounds: rounds))
    }

    static func isValid(_ pin: String) -> Bool {
        (4...8).contains(pin.count) && pin.allSatisfy(\.isNumber)
    }

    private static func derive(pin: String, salt: Data, rounds: Int) -> Data {
        var initial = Data(pin.utf8)
        initial.append(salt)
        var value = Data(SHA256.hash(data: initial))
        if rounds > 1 {
            for _ in 1..<rounds {
                var block = value
                block.append(salt)
                value = Data(SHA256.hash(data: block))
            }
        }
        return value
    }

    private static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for (left, right) in zip(lhs, rhs) { difference |= left ^ right }
        return difference == 0
    }
}

enum AppLockPINStore {
    static let key = "mapsake.security.appLock.pin.v1"

    static var hasPIN: Bool { record != nil }

    static func save(_ pin: String) -> Bool {
        guard AppLockPINRecord.isValid(pin),
              let encoded = try? JSONEncoder().encode(AppLockPINRecord.make(pin: pin)),
              let value = String(data: encoded, encoding: .utf8) else { return false }
        return Keychain.setDeviceOnly(value, for: key)
    }

    static func matches(_ pin: String) -> Bool { record?.matches(pin) == true }

    static func remove() -> Bool { Keychain.setDeviceOnly(nil, for: key) }

    private static var record: AppLockPINRecord? {
        guard let value = Keychain.get(key), let data = value.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(AppLockPINRecord.self, from: data)
    }
}

enum AppLockBiometryKind: Sendable {
    case faceID, touchID, unavailable
}

@Observable
@MainActor
final class AppLockController {
    static let shared = AppLockController()

    private static let biometricKey = "security.appLock.biometricEnabled"
    private static let pinKey = "security.appLock.pinEnabled"
    private static let pinAppLockKey = "security.appLock.pinProtectsApp"
    private static let exportProtectionKey = "security.appLock.pinProtectsExports"
    private static let timeoutKey = "security.appLock.timeout"
    private static let inactiveSinceKey = "security.appLock.inactiveSince"
    private let defaults: UserDefaults
    private var testPIN: String?
    @ObservationIgnored private var automaticAuthenticationTask: Task<Void, Never>?
    #if DEBUG || BENCH
    @ObservationIgnored private var testBiometricAuthenticationDelay: UInt64?
    #endif

    private(set) var biometricEnabled: Bool
    private(set) var pinEnabled: Bool
    private(set) var pinProtectsApp: Bool
    private(set) var exportProtectionEnabled: Bool
    private(set) var timeout: AppLockTimeout
    private(set) var isLocked: Bool
    private(set) var isPrivacyShielded = false
    private(set) var isAuthenticating = false
    private(set) var failedPINAttempts = 0
    private(set) var pinRetryAfter: Date?
    private(set) var protectedSystemActivityDepth = 0
    private(set) var automaticBiometricAttemptedForCurrentLock = false
    var errorMessage: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let requestedPIN = defaults.bool(forKey: Self.pinKey)

        #if DEBUG || BENCH
        if defaults.string(forKey: "appLockFixture") == "pin" {
            testPIN = defaults.string(forKey: "appLockTestPIN") ?? "2468"
            biometricEnabled = false
            pinEnabled = true
            pinProtectsApp = true
            exportProtectionEnabled = false
            timeout = .immediately
            isLocked = true
            return
        }
        if defaults.string(forKey: "appLockFixture") == "export" {
            testPIN = defaults.string(forKey: "appLockTestPIN") ?? "2468"
            biometricEnabled = false
            pinEnabled = true
            pinProtectsApp = false
            exportProtectionEnabled = true
            timeout = .immediately
            isLocked = false
            return
        }
        if defaults.string(forKey: "appLockFixture") == "passportImmediate" {
            testPIN = defaults.string(forKey: "appLockTestPIN") ?? "2468"
            biometricEnabled = false
            pinEnabled = true
            pinProtectsApp = true
            exportProtectionEnabled = false
            timeout = .immediately
            isLocked = false
            return
        }
        if defaults.string(forKey: "appLockFixture") == "biometricAuto" {
            biometricEnabled = true
            pinEnabled = false
            pinProtectsApp = false
            exportProtectionEnabled = false
            timeout = .immediately
            isLocked = true
            // XCUITest's launch handshake can outlive a very short simulated response. Keep the
            // shield present long enough for the test process to observe it; production still
            // hands control to Local Authentication after the normal 300 ms presentation delay.
            testBiometricAuthenticationDelay = 5_000_000_000
            return
        }
        #endif

        let initialBiometric = defaults.bool(forKey: Self.biometricKey)
        let initialPIN = requestedPIN && AppLockPINStore.hasPIN
        // Existing PIN users migrate to the behavior they already selected: PIN protects App Lock.
        let initialPINProtectsApp = initialPIN
            && (defaults.object(forKey: Self.pinAppLockKey) == nil
                || defaults.bool(forKey: Self.pinAppLockKey))
        let initialExportProtection = initialPIN && defaults.bool(forKey: Self.exportProtectionKey)
        let initialTimeout = defaults.string(forKey: Self.timeoutKey)
            .flatMap(AppLockTimeout.init(rawValue:)) ?? .immediately
        biometricEnabled = initialBiometric
        pinEnabled = initialPIN
        pinProtectsApp = initialPINProtectsApp
        exportProtectionEnabled = initialExportProtection
        timeout = initialTimeout
        isLocked = AppLockPolicy.shouldLock(
            event: .coldLaunch,
            biometricEnabled: initialBiometric,
            pinEnabled: initialPINProtectsApp,
            authenticationInProgress: false)
        if requestedPIN && !initialPIN {
            defaults.set(false, forKey: Self.pinKey)
            Log.data.error("App lock PIN preference had no Keychain verifier; PIN lock disabled to prevent a lockout")
        }
    }

    var biometryKind: AppLockBiometryKind {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        else { return .unavailable }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        default: return .unavailable
        }
    }

    var isEnabled: Bool { biometricEnabled || (pinEnabled && pinProtectsApp) }

    var isProtectedSystemActivityInProgress: Bool { protectedSystemActivityDepth > 0 }

    var requiresPassportScanWarning: Bool {
        AppLockPolicy.requiresPassportScanWarning(isEnabled: isEnabled, timeout: timeout)
    }

    var shouldProtectExports: Bool {
        ExportProtectionPolicy.requiresPIN(
            hasPIN: pinEnabled, exportProtectionEnabled: exportProtectionEnabled)
    }

    var canTryPIN: Bool {
        guard let retry = pinRetryAfter else { return true }
        return retry <= Date()
    }

    func handleScenePhase(_ phase: ScenePhase) {
        let event: AppLockLifecycleEvent = switch phase {
        case .active: .active
        case .inactive: .inactive
        case .background: .background
        @unknown default: .background
        }
        handleLifecycleEvent(event)
    }

    func handleLifecycleEvent(_ event: AppLockLifecycleEvent, at now: Date = .now) {
        guard isEnabled else {
            cancelAutomaticBiometricAuthentication()
            isLocked = false
            isPrivacyShielded = false
            defaults.removeObject(forKey: Self.inactiveSinceKey)
            return
        }
        var inactiveSince = defaults.object(forKey: Self.inactiveSinceKey) as? Date
        // Core NFC and the system camera briefly resign app activity while their Apple-owned UI is
        // in front. Do not put Mapsake's alert-level lock window over that trusted system sheet.
        // A real background transition still follows the normal lock policy below.
        if event == .inactive, isProtectedSystemActivityInProgress {
            defaults.removeObject(forKey: Self.inactiveSinceKey)
            isPrivacyShielded = false
            return
        }
        if event == .inactive || event == .background {
            if !isAuthenticating {
                if inactiveSince == nil {
                    // This is a new leave-and-return episode even if UIKit delivered duplicate
                    // scene callbacks or the privacy window was already visible. Give the next
                    // foreground exactly one fresh automatic biometric attempt.
                    cancelAutomaticBiometricAuthentication()
                    automaticBiometricAttemptedForCurrentLock = false
                    inactiveSince = now
                    defaults.set(now, forKey: Self.inactiveSinceKey)
                }
                isPrivacyShielded = true
            }
        }
        if AppLockPolicy.shouldLock(
            event: event,
            biometricEnabled: biometricEnabled,
            pinEnabled: pinEnabled && pinProtectsApp,
            authenticationInProgress: isAuthenticating,
            protectedSystemActivityInProgress: isProtectedSystemActivityInProgress,
            timeout: timeout,
            inactiveSince: inactiveSince,
            now: now) {
            lock()
        }
        if event == .active, !isAuthenticating {
            isPrivacyShielded = isLocked
            defaults.removeObject(forKey: Self.inactiveSinceKey)
        }
    }

    /// Temporarily distinguishes an Apple-owned scanner sheet from leaving Mapsake. Nesting is
    /// supported because the MRZ camera can hand directly into Core NFC. Backgrounding still locks.
    func beginProtectedSystemActivity(reason: String) {
        protectedSystemActivityDepth += 1
        defaults.removeObject(forKey: Self.inactiveSinceKey)
        isPrivacyShielded = false
        #if canImport(UIKit)
        AppLockWindowPresenter.shared.hideAll()
        #endif
        Log.app.info("Protected system activity began: \(reason, privacy: .public)")
    }

    func endProtectedSystemActivity(reason: String) {
        guard protectedSystemActivityDepth > 0 else { return }
        protectedSystemActivityDepth -= 1
        Log.app.info("Protected system activity ended: \(reason, privacy: .public)")
    }

    func lock() {
        guard isEnabled else { return }
        if !isLocked {
            cancelAutomaticBiometricAuthentication()
            automaticBiometricAttemptedForCurrentLock = false
        }
        isLocked = true
        errorMessage = nil
        Log.app.info("App lock engaged")
    }

    /// Called only after the alert-level privacy window has actually been made visible. The short
    /// delay lets UIKit finish activating that window before Local Authentication presents its
    /// system sheet. A cancellation or failure consumes this lock event's one automatic attempt;
    /// the visible unlock button remains available for a user-requested retry.
    func requestAutomaticBiometricAuthentication() {
        guard automaticAuthenticationTask == nil,
              AppLockAutomaticBiometricPolicy.shouldSchedule(
                isLocked: isLocked,
                biometricEnabled: biometricEnabled,
                isAuthenticating: isAuthenticating,
                hasAttemptedCurrentLock: automaticBiometricAttemptedForCurrentLock)
        else { return }

        automaticAuthenticationTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
            guard let self else { return }
            // UIKit can deliver didBecomeActive while applicationState is still transitioning.
            // Keep the one pending request alive briefly instead of losing the automatic unlock
            // until the user taps the button. Authentication itself is never attempted while the
            // app is inactive or in the background.
            for _ in 0..<20 {
                guard !Task.isCancelled,
                      AppLockAutomaticBiometricPolicy.shouldSchedule(
                        isLocked: self.isLocked,
                        biometricEnabled: self.biometricEnabled,
                        isAuthenticating: self.isAuthenticating,
                        hasAttemptedCurrentLock: self.automaticBiometricAttemptedForCurrentLock)
                else {
                    self.automaticAuthenticationTask = nil
                    return
                }
                if self.applicationIsActive {
                    self.automaticAuthenticationTask = nil
                    await self.authenticateIfNeeded()
                    return
                }
                do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            }
            self.automaticAuthenticationTask = nil
        }
    }

    func authenticateIfNeeded() async {
        guard isLocked, biometricEnabled, !isAuthenticating else { return }
        cancelAutomaticBiometricAuthentication()
        automaticBiometricAttemptedForCurrentLock = true
        isAuthenticating = true
        defer { isAuthenticating = false }
        #if DEBUG || BENCH
        if let testBiometricAuthenticationDelay {
            try? await Task.sleep(nanoseconds: testBiometricAuthenticationDelay)
            guard !Task.isCancelled, isLocked else { return }
            unlock(method: "simulated device authentication")
            return
        }
        #endif
        let context = LAContext()
        context.localizedCancelTitle = pinEnabled && pinProtectsApp
            ? String(localized: "Use Mapsake PIN")
            : String(localized: "Cancel")
        do {
            try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: String(localized: "Unlock Mapsake"))
            unlock(method: "device authentication")
        } catch let error as LAError where error.code == .userCancel || error.code == .appCancel {
            Log.app.debug("App lock authentication canceled")
        } catch {
            errorMessage = String(localized: "Authentication was not successful. Try again or use your Mapsake PIN.")
            Log.app.error("App lock authentication failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func enableBiometrics() async -> Bool {
        guard !isAuthenticating else { return false }
        let context = LAContext()
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &policyError)
        else {
            errorMessage = String(localized: "Biometric authentication is not available on this device.")
            return false
        }
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: String(localized: "Turn on biometric lock for Mapsake"))
            biometricEnabled = true
            defaults.set(true, forKey: Self.biometricKey)
            Log.app.info("Biometric app lock enabled")
            return true
        } catch {
            errorMessage = String(localized: "Biometric authentication was not enabled.")
            Log.app.error("Could not enable biometric app lock: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func disableBiometrics() {
        cancelAutomaticBiometricAuthentication()
        biometricEnabled = false
        defaults.set(false, forKey: Self.biometricKey)
        if !(pinEnabled && pinProtectsApp) { isLocked = false; isPrivacyShielded = false }
        Log.app.info("Biometric app lock disabled")
    }

    func setPIN(_ pin: String) -> Bool {
        guard AppLockPINRecord.isValid(pin) else {
            errorMessage = String(localized: "Use 4 to 8 digits.")
            return false
        }
        let saved = Log.measure("security.pinSave") { AppLockPINStore.save(pin) }
        guard saved else {
            errorMessage = String(localized: "Mapsake could not save the PIN securely. Your previous security settings are unchanged.")
            return false
        }
        pinEnabled = true
        defaults.set(true, forKey: Self.pinKey)
        if !pinProtectsApp && !exportProtectionEnabled {
            pinProtectsApp = true
            defaults.set(true, forKey: Self.pinAppLockKey)
        }
        failedPINAttempts = 0
        pinRetryAfter = nil
        Log.app.info("Mapsake PIN enabled")
        return true
    }

    func verifyPIN(_ pin: String) -> Bool {
        guard pinEnabled, pinProtectsApp else { return false }
        guard verifyPINCredential(pin) else { return false }
        unlock(method: "Mapsake PIN")
        return true
    }

    func verifyPINForExport(_ pin: String) -> Bool {
        guard shouldProtectExports else { return true }
        let verified = verifyPINCredential(pin)
        if verified { Log.app.info("Export authorized with Mapsake PIN") }
        return verified
    }

    private func verifyPINCredential(_ pin: String) -> Bool {
        guard canTryPIN else {
            errorMessage = String(localized: "Too many attempts. Try again in a moment.")
            return false
        }
        let matches: Bool
        #if DEBUG || BENCH
        if let testPIN {
            matches = pin == testPIN
        } else {
            matches = Log.measure("security.pinVerify") { AppLockPINStore.matches(pin) }
        }
        #else
        matches = Log.measure("security.pinVerify") { AppLockPINStore.matches(pin) }
        #endif
        guard matches else {
            failedPINAttempts += 1
            if let retry = AppLockAttemptPolicy.retryAfter(
                failedAttempts: failedPINAttempts, now: Date()) {
                pinRetryAfter = retry
                errorMessage = String(localized: "Too many attempts. Try again in a moment.")
            } else {
                errorMessage = String(localized: "Incorrect PIN. Try again.")
            }
            Log.app.debug("Mapsake PIN verification failed")
            return false
        }
        failedPINAttempts = 0
        pinRetryAfter = nil
        errorMessage = nil
        return true
    }

    func matchesPINForSettings(_ pin: String) -> Bool {
        #if DEBUG || BENCH
        if let testPIN { return pin == testPIN }
        #endif
        return Log.measure("security.pinVerify") { AppLockPINStore.matches(pin) }
    }

    func removePIN() -> Bool {
        guard AppLockPINStore.remove() else {
            errorMessage = String(localized: "Mapsake could not remove the PIN securely. The PIN remains enabled.")
            return false
        }
        pinEnabled = false
        pinProtectsApp = false
        exportProtectionEnabled = false
        defaults.set(false, forKey: Self.pinKey)
        defaults.set(false, forKey: Self.pinAppLockKey)
        defaults.set(false, forKey: Self.exportProtectionKey)
        if !biometricEnabled { isLocked = false }
        failedPINAttempts = 0
        pinRetryAfter = nil
        Log.app.info("Mapsake PIN disabled")
        return true
    }

    func setPINProtectsApp(_ enabled: Bool) {
        guard pinEnabled else { return }
        pinProtectsApp = enabled
        defaults.set(enabled, forKey: Self.pinAppLockKey)
        if !isEnabled { isLocked = false; isPrivacyShielded = false }
        Log.app.info("Mapsake PIN App Lock protection set to \(enabled, privacy: .public)")
    }

    func setExportProtectionEnabled(_ enabled: Bool) {
        guard pinEnabled else { return }
        exportProtectionEnabled = enabled
        defaults.set(enabled, forKey: Self.exportProtectionKey)
        Log.app.info("Mapsake PIN export protection set to \(enabled, privacy: .public)")
    }

    func setTimeout(_ value: AppLockTimeout) {
        timeout = value
        defaults.set(value.rawValue, forKey: Self.timeoutKey)
        Log.app.info("App Lock timeout set to \(value.rawValue, privacy: .public)")
    }

    private func unlock(method: String) {
        cancelAutomaticBiometricAuthentication()
        isLocked = false
        isPrivacyShielded = false
        failedPINAttempts = 0
        pinRetryAfter = nil
        errorMessage = nil
        Log.app.info("App unlocked with \(method, privacy: .public)")
    }

    private var applicationIsActive: Bool {
        #if canImport(UIKit)
        UIApplication.shared.applicationState == .active
        #else
        true
        #endif
    }

    private func cancelAutomaticBiometricAuthentication() {
        automaticAuthenticationTask?.cancel()
        automaticAuthenticationTask = nil
    }
}

#if canImport(UIKit)
/// A window-level shield is needed because sheets and full-screen covers are presented above
/// `RootView`. Keeping the same lock UI in a dedicated topmost window protects those screens too,
/// including the app-switcher snapshot. It never owns or reads the user's model container.
@MainActor
final class AppLockWindowPresenter {
    static let shared = AppLockWindowPresenter()

    private var shields: [ObjectIdentifier: UIWindow] = [:]

    func showIfNeeded() {
        let appLock = AppLockController.shared
        guard appLock.isLocked || appLock.isPrivacyShielded else {
            hideAll()
            return
        }
        var presentedShield = false
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            let key = ObjectIdentifier(scene)
            if let shield = shields[key] {
                shield.isHidden = false
                shield.makeKey()
                presentedShield = true
                continue
            }
            let host = UIHostingController(rootView: AppLockWindowShield(appLock: appLock))
            host.view.backgroundColor = .systemBackground
            host.view.accessibilityViewIsModal = true
            // A dedicated alert-level window cannot be overtaken by a sheet or full-screen cover
            // presented after launch. System permission/authentication sheets remain above it.
            let shield = UIWindow(windowScene: scene)
            shield.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
            shield.backgroundColor = .systemBackground
            shield.rootViewController = host
            shield.accessibilityViewIsModal = true
            shield.makeKeyAndVisible()
            shields[key] = shield
            presentedShield = true
        }
        // Showing the privacy shield while resigning active protects the app-switcher snapshot,
        // but an authentication request created in that suspended interval is not guaranteed to
        // resume. Only schedule after UIKit reports an active application. AppDelegate and the
        // SwiftUI scene observer both reconcile again on every foreground transition.
        if presentedShield, UIApplication.shared.applicationState == .active {
            appLock.requestAutomaticBiometricAuthentication()
        }
    }

    func hideAll() {
        for shield in shields.values {
            let scene = shield.windowScene
            shield.isHidden = true
            shield.rootViewController = nil
            scene?.windows.first(where: {
                $0 !== shield && !$0.isHidden && $0.windowLevel == .normal
                    && $0.rootViewController != nil
            })?.makeKey()
        }
        shields.removeAll()
    }
}

private struct AppLockWindowShield: View {
    let appLock: AppLockController

    var body: some View {
        AppLockView(appLock: appLock, accent: .blue)
            .onChange(of: appLock.isLocked) { _, locked in
                if !locked { AppLockWindowPresenter.shared.hideAll() }
            }
    }
}
#endif
