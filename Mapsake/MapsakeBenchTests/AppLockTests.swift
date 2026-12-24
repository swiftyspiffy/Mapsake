//
//  AppLockTests.swift
//  MapsakeBenchTests
//
//  App Lock is presentation-only. These gates cover lifecycle behavior, PIN verification, and
//  the invariant that enabling/using it cannot rewrite irreplaceable travel data.
//

import XCTest
@testable import Mapsake

final class AppLockTests: XCTestCase {
    func testPINValidationAcceptsOnlyFourToEightDigits() {
        XCTAssertFalse(AppLockPINRecord.isValid("123"))
        XCTAssertTrue(AppLockPINRecord.isValid("1234"))
        XCTAssertTrue(AppLockPINRecord.isValid("12345678"))
        XCTAssertFalse(AppLockPINRecord.isValid("123456789"))
        XCTAssertFalse(AppLockPINRecord.isValid("12a4"))
    }

    func testSaltedPINRecordAcceptsOnlyTheOriginalPIN() {
        let record = AppLockPINRecord.make(pin: "246810", rounds: 50)
        XCTAssertTrue(record.matches("246810"))
        XCTAssertFalse(record.matches("246811"))
        XCTAssertNotEqual(record.digest, Data("246810".utf8))
        XCTAssertEqual(record.version, AppLockPINRecord.currentVersion)
    }

    func testAppLockLifecycleCoversColdLaunchInactiveAndBackground() {
        for event in [
            AppLockLifecycleEvent.coldLaunch,
            AppLockLifecycleEvent.inactive,
            AppLockLifecycleEvent.background,
        ] {
            XCTAssertTrue(AppLockPolicy.shouldLock(
                event: event,
                biometricEnabled: true,
                pinEnabled: false,
                authenticationInProgress: false))
            XCTAssertTrue(AppLockPolicy.shouldLock(
                event: event,
                biometricEnabled: false,
                pinEnabled: true,
                authenticationInProgress: false))
        }
        XCTAssertFalse(AppLockPolicy.shouldLock(
            event: .active,
            biometricEnabled: true,
            pinEnabled: true,
            authenticationInProgress: false))
        XCTAssertFalse(AppLockPolicy.shouldLock(
            event: .inactive,
            biometricEnabled: true,
            pinEnabled: false,
            authenticationInProgress: true),
            "The system biometric sheet briefly inactivates the scene and must not relock itself")
    }

    func testDisabledAppLockNeverCoversTheApp() {
        for event in [
            AppLockLifecycleEvent.coldLaunch,
            AppLockLifecycleEvent.inactive,
            AppLockLifecycleEvent.background,
            AppLockLifecycleEvent.active,
        ] {
            XCTAssertFalse(AppLockPolicy.shouldLock(
                event: event,
                biometricEnabled: false,
                pinEnabled: false,
                authenticationInProgress: false))
        }
    }

    func testAutomaticBiometricsRequestExactlyOnceForAnActiveLock() {
        XCTAssertTrue(AppLockAutomaticBiometricPolicy.shouldSchedule(
            isLocked: true,
            biometricEnabled: true,
            isAuthenticating: false,
            hasAttemptedCurrentLock: false),
            "The shield may schedule while the app is becoming active; the delayed request rechecks state")
        XCTAssertTrue(AppLockAutomaticBiometricPolicy.shouldRequest(
            isLocked: true,
            biometricEnabled: true,
            isAuthenticating: false,
            hasAttemptedCurrentLock: false,
            applicationIsActive: true))

        let blockedStates: [(Bool, Bool, Bool, Bool, Bool)] = [
            (false, true, false, false, true),  // unlocked
            (true, false, false, false, true),  // biometrics disabled
            (true, true, true, false, true),    // request already in progress
            (true, true, false, true, true),    // automatic attempt already consumed
            (true, true, false, false, false),  // background/inactive
        ]
        for state in blockedStates {
            XCTAssertFalse(AppLockAutomaticBiometricPolicy.shouldRequest(
                isLocked: state.0,
                biometricEnabled: state.1,
                isAuthenticating: state.2,
                hasAttemptedCurrentLock: state.3,
                applicationIsActive: state.4))
        }

        XCTAssertFalse(AppLockAutomaticBiometricPolicy.shouldRequest(
            isLocked: true,
            biometricEnabled: true,
            isAuthenticating: false,
            hasAttemptedCurrentLock: false,
            applicationIsActive: false),
            "Local Authentication must not present until Mapsake is active")
    }

    func testDelayedLockStartsAtInactiveTimeAndHonorsBoundary() {
        let leftApp = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(AppLockPolicy.shouldLock(
            event: .inactive, biometricEnabled: true, pinEnabled: false,
            authenticationInProgress: false, timeout: .fiveMinutes,
            inactiveSince: leftApp, now: leftApp))
        XCTAssertFalse(AppLockPolicy.shouldLock(
            event: .active, biometricEnabled: true, pinEnabled: false,
            authenticationInProgress: false, timeout: .fiveMinutes,
            inactiveSince: leftApp, now: leftApp.addingTimeInterval(299)))
        XCTAssertTrue(AppLockPolicy.shouldLock(
            event: .active, biometricEnabled: true, pinEnabled: false,
            authenticationInProgress: false, timeout: .fiveMinutes,
            inactiveSince: leftApp, now: leftApp.addingTimeInterval(300)))
    }

    func testImmediateAppLockWarnsForPassportScanningWithoutLockingDuringCoreNFC() {
        XCTAssertTrue(AppLockPolicy.requiresPassportScanWarning(
            isEnabled: true, timeout: .immediately))
        XCTAssertFalse(AppLockPolicy.requiresPassportScanWarning(
            isEnabled: true, timeout: .oneMinute))
        XCTAssertFalse(AppLockPolicy.requiresPassportScanWarning(
            isEnabled: false, timeout: .immediately))

        XCTAssertFalse(AppLockPolicy.shouldLock(
            event: .inactive, biometricEnabled: true, pinEnabled: false,
            authenticationInProgress: false, protectedSystemActivityInProgress: true),
            "Apple's NFC sheet briefly makes Mapsake inactive and must not lock over the scan")
        XCTAssertTrue(AppLockPolicy.shouldLock(
            event: .background, biometricEnabled: true, pinEnabled: false,
            authenticationInProgress: false, protectedSystemActivityInProgress: true),
            "A genuine background transition must remain protected even during a scan")
    }

    func testEveryLockTimeoutHasAnExplicitStableDuration() {
        XCTAssertEqual(AppLockTimeout.immediately.seconds, 0)
        XCTAssertEqual(AppLockTimeout.oneMinute.seconds, 60)
        XCTAssertEqual(AppLockTimeout.fiveMinutes.seconds, 300)
        XCTAssertEqual(AppLockTimeout.fifteenMinutes.seconds, 900)
        XCTAssertEqual(AppLockTimeout.oneHour.seconds, 3_600)
        XCTAssertEqual(Set(AppLockTimeout.allCases.map(\.rawValue)).count, AppLockTimeout.allCases.count)
    }

    func testExportProtectionCannotBeActiveWithoutAPIN() {
        XCTAssertFalse(ExportProtectionPolicy.requiresPIN(hasPIN: false, exportProtectionEnabled: true))
        XCTAssertFalse(ExportProtectionPolicy.requiresPIN(hasPIN: true, exportProtectionEnabled: false))
        XCTAssertTrue(ExportProtectionPolicy.requiresPIN(hasPIN: true, exportProtectionEnabled: true))
    }

    func testEveryFiveIncorrectPINAttemptsAddsAThirtySecondDelay() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for attempts in 1..<5 {
            XCTAssertNil(AppLockAttemptPolicy.retryAfter(failedAttempts: attempts, now: now))
        }
        XCTAssertEqual(
            try XCTUnwrap(AppLockAttemptPolicy.retryAfter(failedAttempts: 5, now: now)),
            now.addingTimeInterval(30))
        XCTAssertNil(AppLockAttemptPolicy.retryAfter(failedAttempts: 6, now: now))
        XCTAssertEqual(
            try XCTUnwrap(AppLockAttemptPolicy.retryAfter(failedAttempts: 10, now: now)),
            now.addingTimeInterval(30))
    }

    @MainActor
    func testAppLockPolicyAndPINVerificationCannotMutateTravelData() {
        let date = Date(timeIntervalSince1970: 1_720_000_000)
        let manual = PlaceMark(
            status: .lived, kind: .city, gazetteerID: "2950159", name: "Berlin",
            countryISO2: "DE", startDate: date, endDate: date,
            presenceDays: [date], source: .manual)
        manual.note = "Only copy of this note"
        let imported = PlaceMark(
            status: .visited, kind: .airport, gazetteerID: "BER", name: "Berlin Brandenburg",
            countryISO2: "DE", startDate: date, endDate: date, source: .imported)
        let before = [manual, imported].map(BackupService.MarkDTO.init)

        let record = AppLockPINRecord.make(pin: "1357", rounds: 25)
        _ = record.matches("1357")
        _ = record.matches("0000")
        for event in [
            AppLockLifecycleEvent.coldLaunch,
            AppLockLifecycleEvent.inactive,
            AppLockLifecycleEvent.background,
            AppLockLifecycleEvent.active,
        ] {
            _ = AppLockPolicy.shouldLock(
                event: event,
                biometricEnabled: true,
                pinEnabled: true,
                authenticationInProgress: false)
        }

        XCTAssertEqual([manual, imported].map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(manual.note, "Only copy of this note")
    }

    func testPINVerificationBenchmark() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        let record = AppLockPINRecord.make(pin: "246810")
        var matches = false
        Bench.measure(
            "security.pinVerify@small",
            op: "security.pinVerify",
            tier: .small,
            iterations: 10,
            warmup: 1
        ) {
            matches = record.matches("246810")
        }
        XCTAssertTrue(matches)
    }

    func testAppLockPolicyBenchmark() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        let inactiveSince = Date(timeIntervalSince1970: 1_800_000_000)
        var locked = false
        Bench.measure(
            "security.lockPolicy@small", op: "security.lockPolicy",
            tier: .small, iterations: 100, batch: 1_000
        ) {
            locked = AppLockPolicy.shouldLock(
                event: .active, biometricEnabled: true, pinEnabled: true,
                authenticationInProgress: false, timeout: .fiveMinutes,
                inactiveSince: inactiveSince,
                now: inactiveSince.addingTimeInterval(300))
        }
        XCTAssertTrue(locked)
    }

    @MainActor
    func testExportAuthorizationAndEncodingAreReadOnly() {
        let date = Date(timeIntervalSince1970: 1_720_000_000)
        let manual = PlaceMark(
            status: .visited, kind: .custom, gazetteerID: "destination:de-museum-island",
            name: "Museum Island, Berlin", countryISO2: "DE", startDate: date,
            endDate: date, presenceDays: [date], source: .manual)
        manual.note = "Irreplaceable manual note"
        let before = BackupService.MarkDTO(manual)

        XCTAssertTrue(ExportProtectionPolicy.requiresPIN(hasPIN: true, exportProtectionEnabled: true))
        _ = BackupService.exportJSON(
            marks: [manual], profileName: "Me", profile: nil, settings: nil,
            photoLibrary: nil, trips: [])

        XCTAssertEqual(BackupService.MarkDTO(manual), before)
        XCTAssertEqual(manual.note, "Irreplaceable manual note")
    }
}
