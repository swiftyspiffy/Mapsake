//
//  PassportChipTests.swift
//  MapsakeBenchTests
//
//  Offline ePassport access-key, encrypted-vault, privacy, data-durability, and era benchmarks.
//

import XCTest
import SwiftUI
import UniformTypeIdentifiers
@testable import Mapsake

@MainActor
final class PassportChipTests: XCTestCase {
    private let key = Data((0..<32).map(UInt8.init))

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func record(id: UUID = UUID(), suffix: String = "02C3") -> PassportChipRecord {
        PassportChipRecord(
            id: id, scannedAt: date(2026, 8, 20), documentType: "P", issuingISO2: "DE",
            nationalityISO2: "DE", givenNames: "Private Fixture", surname: "PassportSecret",
            dateOfBirth: date(1974, 8, 12), dateOfIssue: date(2022, 4, 15),
            dateOfExpiration: date(2032, 4, 15), documentNumberSuffix: suffix, gender: "X",
            portraitJPEG: Data("private-portrait-fixture".utf8),
            security: PassportChipSecurity(
                accessProtocol: "PACE", dataIntegrityVerified: true,
                documentSignatureVerified: true, activeAuthentication: true,
                chipAuthentication: true, issuerTrustChecked: true, issuerTrustVerified: true,
                dataGroups: ["DG1", "DG2", "DG14", "SOD"])
        )
    }

    private func temporaryVault() throws -> (directory: URL, file: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-passport-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return (directory, directory.appendingPathComponent("vault.bin"))
    }

    private func td3Tokens(iso3: String, documentNumber: String,
                           birth: String = "900101", expiration: String = "300101") -> [RecognizedToken] {
        let name = String(("P<\(iso3)EXAMPLE<<TRAVELER<<<<<<<<<<<<<<<<<<<<<<")
            .prefix(44)).padding(toLength: 44, withPad: "<", startingAt: 0)
        let field = String(documentNumber.prefix(9)).padding(toLength: 9, withPad: "<", startingAt: 0)
        let line2 = field + PassportChipAccess.checkDigit(field)
            + iso3 + birth + PassportChipAccess.checkDigit(birth)
            + "X" + expiration + PassportChipAccess.checkDigit(expiration)
            + "<<<<<<<<<<<<<<<"
        return [RecognizedToken(text: name, box: .zero), RecognizedToken(text: line2, box: .zero)]
    }

    func testICAOAccessKeyMatchesThePublishedTD3Example() throws {
        let access = PassportChipAccess(
            passportNumber: "L898902C3", dateOfBirth: date(1974, 8, 12),
            dateOfExpiration: date(2012, 4, 15))
        XCTAssertEqual(try access.validated().mrzKey, "L898902C3674081221204159")
        XCTAssertEqual(PassportChipAccess.checkDigit("L898902C3"), "6")
        XCTAssertEqual(PassportChipAccess.checkDigit("740812"), "2")
        XCTAssertEqual(PassportChipAccess.checkDigit("120415"), "9")
    }

    func testPinnedTrustSnapshotIsBundledAndHasReviewedCoverage() throws {
        let url = try XCTUnwrap(PassportChipTrustStore.verifiedURL())
        let data = try Data(contentsOf: url)
        XCTAssertEqual(PassportChipTrustStore.expectedSHA256,
                       "31f4c7c556599b96171d8a90d2389f5874ddad15c63fd23e9d17075603918b89")
        XCTAssertEqual(String(decoding: data, as: UTF8.self)
            .components(separatedBy: "BEGIN CERTIFICATE").count - 1, 720)
    }

    func testMRZCheckDigitsFlagCameraErrorsBeforeNFC() {
        let valid = [
            RecognizedToken(text: "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<", box: .zero),
            RecognizedToken(text: "L898902C36UTO7408122F1204159ZE184226B<<<<<10", box: .zero),
        ]
        XCTAssertEqual(PassportMRZParser.parse(tokens: valid).mrzAccessChecksPassed, true)
        var invalid = valid
        invalid[1] = RecognizedToken(text: "L898902C30UTO7408122F1204159ZE184226B<<<<<10", box: .zero)
        XCTAssertEqual(PassportMRZParser.parse(tokens: invalid).mrzAccessChecksPassed, false)
        XCTAssertNil(PassportMRZParser.parse(tokens: invalid).mrzAccessKey)
    }

    func testCameraMRZPreservesTheExactCheckedChipAccessKey() throws {
        let tokens = [
            RecognizedToken(text: "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<", box: .zero),
            RecognizedToken(text: "L898902C36UTO7408122F1204159ZE184226B<<<<<10", box: .zero),
        ]
        let parsed = PassportMRZParser.parse(tokens: tokens)
        XCTAssertEqual(parsed.mrzAccessKey, "L898902C3674081221204159")

        let access = PassportChipAccess(
            passportNumber: try XCTUnwrap(parsed.passportNumber),
            dateOfBirth: try XCTUnwrap(parsed.dateOfBirth),
            dateOfExpiration: try XCTUnwrap(parsed.dateOfExpiration))
        let captured = try XCTUnwrap(PassportChipCapturedAccess(
            access: access, exactMRZKey: try XCTUnwrap(parsed.mrzAccessKey)))
        XCTAssertEqual(try captured.resolvedMRZKey(for: access), "L898902C3674081221204159")

        var corrected = access
        corrected.passportNumber = "L898902C4"
        XCTAssertEqual(try captured.resolvedMRZKey(for: corrected), corrected.mrzKey,
                       "Editing a scanned field must discard the captured access key")
    }

    func testRedactedMRZCorpusCoversPriorityPassportIssuers() {
        let issuers = [
            ("USA", "US"), ("CAN", "CA"), ("DEU", "DE"), ("FRA", "FR"),
            ("GBR", "GB"), ("AUS", "AU"), ("NZL", "NZ"), ("JPN", "JP"),
        ]
        for (index, issuer) in issuers.enumerated() {
            let number = String(format: "T%08d", index + 1)
            let parsed = PassportMRZParser.parse(tokens: td3Tokens(iso3: issuer.0, documentNumber: number))
            XCTAssertEqual(parsed.issuingISO2, issuer.1, issuer.0)
            XCTAssertEqual(parsed.nationalityISO2, issuer.1, issuer.0)
            XCTAssertEqual(parsed.passportNumber, number, issuer.0)
            XCTAssertEqual(parsed.mrzAccessChecksPassed, true, issuer.0)
        }
    }

    func testMalformedMRZOCRFuzzNeverInventsAnUncheckedAccessTuple() {
        var state: UInt64 = 0x50_41_53_53_50_4f_52_54
        let alphabet = Array("ABCxyz019< 🛂é/_-")
        for sample in 0..<1_000 {
            state = state &* 2_862_933_555_777_941_757 &+ 3_037_000_493
            let tokenCount = Int(state % 7)
            let tokens = (0..<tokenCount).map { token -> RecognizedToken in
                let length = Int((state >> UInt64(token % 23)) % 70)
                var text = ""
                for index in 0..<length {
                    let position = Int((state >> UInt64((index + token) % 31)) % UInt64(alphabet.count))
                    text.append(alphabet[position])
                }
                return RecognizedToken(text: text, box: .zero)
            }
            let parsed = PassportMRZParser.parse(tokens: tokens)
            if parsed.mrzAccessChecksPassed == true {
                XCTAssertNotNil(parsed.passportNumber, "sample \(sample)")
                XCTAssertNotNil(parsed.dateOfBirth, "sample \(sample)")
                XCTAssertNotNil(parsed.dateOfExpiration, "sample \(sample)")
            }
        }
    }

    func testAccessKeyNormalizesBenignFormattingButRejectsLossyInput() throws {
        let access = PassportChipAccess(
            passportNumber: " l89-890 2c3 ", dateOfBirth: date(1974, 8, 12),
            dateOfExpiration: date(2032, 4, 15))
        XCTAssertEqual(try access.validated().passportNumber, "L898902C3")
        XCTAssertThrowsError(try PassportChipAccess(
            passportNumber: "TOO-LONG-1234", dateOfBirth: date(1974, 8, 12),
            dateOfExpiration: date(2032, 4, 15)).validated())
        XCTAssertThrowsError(try PassportChipAccess(
            passportNumber: "L898902C3", dateOfBirth: date(2035, 8, 12),
            dateOfExpiration: date(2032, 4, 15)).validated())
    }

    func testAccessKeyFuzzNeverProducesAnInvalidLengthOrCharacter() {
        var state: UInt64 = 0x4d_41_50_53_41_4b_45
        let alphabet = Array("ABCxyz019- <🛂é/_")
        for _ in 0..<2_000 {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            let length = Int(state % 22)
            var raw = ""
            for index in 0..<length {
                let position = Int((state >> UInt64(index % 31)) % UInt64(alphabet.count))
                raw.append(alphabet[position])
            }
            let normalized = PassportChipAccess.normalizeDocumentNumber(raw)
            XCTAssertTrue(normalized.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) })
            if normalized.count <= 9, !normalized.isEmpty {
                let access = PassportChipAccess(passportNumber: raw, dateOfBirth: date(1990, 1, 1),
                                                dateOfExpiration: date(2030, 1, 1))
                XCTAssertEqual(try? access.validated().mrzKey.count, 24)
            }
        }
    }

    func testCancellationAndRetryStateMachineCannotSkipConsentOrReview() {
        XCTAssertEqual(PassportChipScanPolicy.transition(from: .consent, event: .beginRead), .consent)
        XCTAssertEqual(PassportChipScanPolicy.transition(from: .consent, event: .consented), .accessDetails)
        XCTAssertEqual(PassportChipScanPolicy.transition(from: .accessDetails, event: .beginRead), .reading)
        XCTAssertEqual(PassportChipScanPolicy.transition(from: .reading, event: .readFailed), .failed)
        XCTAssertEqual(PassportChipScanPolicy.transition(from: .failed, event: .retry), .accessDetails)
        XCTAssertEqual(PassportChipScanPolicy.transition(from: .reading, event: .readSucceeded), .review)
        XCTAssertEqual(PassportChipScanPolicy.transition(from: .review, event: .save), .completed)
        XCTAssertEqual(PassportChipScanPolicy.transition(from: .reading, event: .cancel), .cancelled)
    }

    func testSaveChoicesDefaultToDataMinimizationAndNeverRetainForbiddenFields() {
        let choices = PassportChipSaveChoices()
        let saved = record().retaining(choices)
        XCTAssertNotNil(saved.portraitJPEG)
        XCTAssertFalse(saved.displayName.isEmpty)
        XCTAssertNil(saved.dateOfBirth)
        XCTAssertNil(saved.gender)
        XCTAssertEqual(saved.documentNumberSuffix, "02C3")

        let minimal = record().retaining(PassportChipSaveChoices(
            name: false, portrait: false, birthDate: false, gender: false, documentSuffix: false))
        XCTAssertTrue(minimal.displayName.isEmpty)
        XCTAssertNil(minimal.portraitJPEG)
        XCTAssertNil(minimal.dateOfBirth)
        XCTAssertNil(minimal.gender)
        XCTAssertTrue(minimal.documentNumberSuffix.isEmpty)
    }

    func testEncryptedVaultRoundTripsWithoutPlaintextOrMRZLeakage() throws {
        let urls = try temporaryVault()
        let original = [record()]
        try PassportChipVaultStore.save(original, to: urls.file, keyData: key)
        let ciphertext = try Data(contentsOf: urls.file)
        let text = String(decoding: ciphertext, as: UTF8.self)
        XCTAssertFalse(text.contains("PassportSecret"))
        XCTAssertFalse(text.contains("private-portrait-fixture"))
        XCTAssertFalse(text.contains("L898902C3"))
        XCTAssertEqual(try PassportChipVaultStore.load(from: urls.file, keyData: key), original)
    }

    func testWrongKeyOrCorruptionNeverLooksLikeAnEmptyVaultAndNeverChangesCiphertext() throws {
        let urls = try temporaryVault()
        let original = [record()]
        try PassportChipVaultStore.save(original, to: urls.file, keyData: key)
        let before = try Data(contentsOf: urls.file)
        let wrongKey = Data(repeating: 0xA5, count: 32)
        XCTAssertThrowsError(try PassportChipVaultStore.load(from: urls.file, keyData: wrongKey)) { error in
            XCTAssertEqual(error as? PassportChipVaultError, .unreadable)
        }
        XCTAssertEqual(try Data(contentsOf: urls.file), before)

        var corrupted = before
        corrupted[corrupted.startIndex] ^= 0xFF
        try corrupted.write(to: urls.file, options: .atomic)
        XCTAssertThrowsError(try PassportChipVaultStore.load(from: urls.file, keyData: key)) { error in
            XCTAssertEqual(error as? PassportChipVaultError, .unreadable)
        }
        XCTAssertEqual(try Data(contentsOf: urls.file), corrupted,
                       "a failed read must preserve potentially recoverable user ciphertext")
    }

    func testVaultUpdatesAreAdditiveAndDeleteOnlyTheConfirmedRecord() throws {
        let urls = try temporaryVault()
        let first = record(suffix: "1111")
        let second = record(suffix: "2222")
        try PassportChipVaultStore.save([first], to: urls.file, keyData: key)
        try PassportChipVaultStore.save([first, second], to: urls.file, keyData: key)
        XCTAssertEqual(Set(try PassportChipVaultStore.load(from: urls.file, keyData: key).map(\.id)),
                       [first.id, second.id])
        try PassportChipVaultStore.save([second], to: urls.file, keyData: key)
        XCTAssertEqual(try PassportChipVaultStore.load(from: urls.file, keyData: key), [second])
    }

    func testPassportEraProjectionIsReadOnlyAndExcludesUndatedManualMarks() {
        let during = date(2025, 5, 10)
        let berlin = PlaceMark(status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
                               countryISO2: "DE", startDate: during, endDate: during,
                               presenceDays: [during], source: .manual)
        berlin.note = "Irreplaceable manual note"
        let country = PlaceMark(status: .visited, kind: .country, gazetteerID: "DE", name: "Germany",
                                countryISO2: "DE", presenceDays: [during], source: .manual)
        let undated = PlaceMark(status: .visited, kind: .country, gazetteerID: "FR", name: "France",
                                countryISO2: "FR", source: .manual)
        let landmark = FeaturedDestinationCatalog.destinations.first { $0.name == "Eiffel Tower" }!
        let eiffel = PlaceMark(
            status: .visited, kind: .custom,
            gazetteerID: "destination:\(landmark.id)", name: landmark.name,
            countryISO2: landmark.countryISO2, startDate: during, endDate: during,
            presenceDays: [during], source: .manual)
        let marks = [berlin, country, undated, eiffel]
        let before = marks.map(BackupService.MarkDTO.init)
        let photos = [
            "inside": PhotoMeta(lat: 52.5, lon: 13.4, date: during, device: nil, altitude: nil,
                                speed: nil, screenshot: false, edited: false),
            "outside": PhotoMeta(lat: 0, lon: 0, date: date(2010, 1, 1), device: nil, altitude: nil,
                                 speed: nil, screenshot: false, edited: false),
        ]
        let summary = PassportEraSummary.build(record: record(), marks: marks, photos: photos)
        XCTAssertEqual(summary.countries, 1)
        XCTAssertEqual(summary.cities, 1)
        XCTAssertEqual(summary.parksAndHeritage, 1)
        XCTAssertEqual(summary.travelDays, 1)
        XCTAssertEqual(summary.photos, 1)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(berlin.note, "Irreplaceable manual note")
    }

    func testPassportChipDataIsAbsentFromEveryTravelExport() {
        let passport = record()
        let mark = PlaceMark(status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
                             countryISO2: "DE", source: .manual)
        let exports = [
            BackupService.exportJSON(marks: [mark], profileName: "Me", profile: nil, settings: nil),
            BackupService.exportCSV(marks: [mark]),
            BackupService.exportHTML(marks: [mark], profileName: "Me", profile: nil, settings: nil),
            BackupService.exportXLSX(marks: [mark]),
        ]
        for data in exports {
            let bytes = String(decoding: data, as: UTF8.self)
            XCTAssertFalse(bytes.contains(passport.surname))
            XCTAssertFalse(bytes.contains(passport.documentNumberSuffix))
            XCTAssertFalse(bytes.contains("private-portrait-fixture"))
        }
    }

    func testRedactedPassportEraShareCannotContainIdentityOrChipFields() {
        let privateRecord = record()
        let summary = PassportEraSummary(
            start: date(2022, 4, 15), startIsEstimated: false, countries: 12,
            regions: 24, cities: 42, airports: 8, parksAndHeritage: 6,
            travelDays: 91, photos: 1_234, trips: [])
        for shared in [privateRecord.redactedEraSummary(nil), privateRecord.redactedEraSummary(summary)] {
            XCTAssertFalse(shared.contains(privateRecord.givenNames))
            XCTAssertFalse(shared.contains(privateRecord.surname))
            XCTAssertFalse(shared.contains(privateRecord.documentNumberSuffix))
            XCTAssertFalse(shared.contains("1974"))
            XCTAssertFalse(shared.contains("PACE"))
            XCTAssertFalse(shared.contains("DG1"))
        }
    }

    func testCensoredPassportImageContentUsesOnlyTheSavedDocumentSuffix() {
        let privateRecord = record(suffix: "02C3")
        let content = PassportCensoredShareContent(record: privateRecord)
        XCTAssertEqual(PassportCensoredSharePolicy.visibleDocumentSuffixCount, 4)
        XCTAssertEqual(content.maskedDocumentNumber, "•••• 02C3")
        XCTAssertEqual(content.displayName, privateRecord.displayName)
        XCTAssertEqual(content.portraitJPEG, privateRecord.portraitJPEG)
        XCTAssertEqual(content.dateOfBirth, privateRecord.dateOfBirth)
        XCTAssertEqual(content.dateOfExpiration, privateRecord.dateOfExpiration)
    }

    func testCensoredPassportShareRendersAnActualPNGImage() throws {
        let renderer = ImageRenderer(content: PassportCensoredShareCard(
            content: PassportCensoredShareContent(record: record())).frame(width: 390))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.uiImage)
        let png = try XCTUnwrap(image.pngData())
        XCTAssertGreaterThan(png.count, 10_000)
        XCTAssertEqual(Array(png.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
        let item = PassportCensoredShareItem(pngData: png)
        XCTAssertEqual(PassportCensoredShareItem.contentType, .png)
        XCTAssertEqual(item.pngData, png)
    }

    func testPassportEraHonorsIssueYearsWithoutChangingManualTravelData() {
        let stop = date(2017, 6, 8)
        let mark = PlaceMark(status: .visited, kind: .city, gazetteerID: "issue-year-city",
                             name: "Protected manual place", countryISO2: "JP",
                             presenceDays: [stop], source: .manual)
        mark.note = "Manual note that must survive every projection"
        let before = BackupService.MarkDTO(mark)
        for issueYear in [2010, 2015, 2020] {
            var passport = record()
            passport.dateOfIssue = date(issueYear, 1, 1)
            passport.dateOfExpiration = date(issueYear + 10, 1, 1)
            let summary = PassportEraSummary.build(record: passport, marks: [mark], photos: [:])
            XCTAssertEqual(summary.start, passport.dateOfIssue!)
            XCTAssertEqual(summary.cities, issueYear <= 2017 ? 1 : 0)
            XCTAssertEqual(BackupService.MarkDTO(mark), before)
        }
    }

    func testPassportVaultRoundTripBenchmark() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        let urls = try temporaryVault()
        let records = (0..<40).map { record(suffix: String(format: "%04d", $0)) }
        var loaded: [PassportChipRecord] = []
        try Bench.measure("passport.vaultRoundTrip@small", op: "passport.vaultRoundTrip",
                          tier: .small, iterations: 20, warmup: 2) {
            try PassportChipVaultStore.save(records, to: urls.file, keyData: key)
            loaded = try PassportChipVaultStore.load(from: urls.file, keyData: key)
        }
        XCTAssertEqual(loaded, records)
    }

    func testCameraMRZAccessResolutionBenchmark() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        let access = PassportChipAccess(
            passportNumber: "L898902C3", dateOfBirth: date(1974, 8, 12),
            dateOfExpiration: date(2012, 4, 15))
        let captured = try XCTUnwrap(PassportChipCapturedAccess(
            access: access, exactMRZKey: "L898902C3674081221204159"))
        var resolved = ""
        try Bench.measure("passport.cameraMRZAccess@small", op: "passport.cameraMRZAccess",
                          tier: .small, iterations: 100, batch: 1_000) {
            resolved = try captured.resolvedMRZKey(for: access)
        }
        XCTAssertEqual(resolved, "L898902C3674081221204159")
    }

    func testCensoredPassportShareProjectionBenchmark() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        let privateRecord = record(suffix: "02C3")
        var content = PassportCensoredShareContent(record: privateRecord)
        Bench.measure("passport.censoredShareProjection@small",
                      op: "passport.censoredShareProjection", tier: .small,
                      iterations: 100, batch: 1_000) {
            content = PassportCensoredShareContent(record: privateRecord)
        }
        XCTAssertEqual(content.maskedDocumentNumber, "•••• 02C3")
        XCTAssertEqual(content.displayName, privateRecord.displayName)
    }

    func testCensoredPassportShareRenderBenchmark() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        let content = PassportCensoredShareContent(record: record())
        var renderedBytes = 0
        Bench.measure("passport.censoredShareRender@small",
                      op: "passport.censoredShareRender", tier: .small,
                      iterations: 8, warmup: 1) {
            let renderer = ImageRenderer(content: PassportCensoredShareCard(
                content: content).frame(width: 390))
            renderer.scale = 3
            renderedBytes = renderer.uiImage?.pngData()?.count ?? 0
        }
        XCTAssertGreaterThan(renderedBytes, 10_000)
    }

    func testPassportEraProjectionBenchmark() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        let during = date(2025, 5, 10)
        let marks = (0..<4_000).map { index in
            PlaceMark(status: .visited, kind: index.isMultiple(of: 4) ? .country : .city,
                      gazetteerID: "passport-era-\(index)", name: "Place \(index)",
                      countryISO2: "DE", presenceDays: [during], source: .manual)
        }
        let before = marks.map(BackupService.MarkDTO.init)
        var summary: PassportEraSummary?
        Bench.measure("passport.eraProjection@small", op: "passport.eraProjection",
                      tier: .small, iterations: 20, warmup: 2) {
            summary = PassportEraSummary.build(record: record(), marks: marks, photos: [:])
        }
        XCTAssertEqual(summary?.countries, 1_000)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }
}
