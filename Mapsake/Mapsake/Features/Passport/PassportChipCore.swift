//
//  PassportChipCore.swift
//  Mapsake
//
//  Device-only data model and storage for the opt-in ePassport reader. Passport chip data is
//  deliberately separate from SwiftData/CloudKit and every existing sharing/export surface.
//

import Foundation
import CryptoKit
import Observation
import OSLog

struct PassportChipSecurity: Codable, Equatable, Sendable {
    var accessProtocol: String
    var dataIntegrityVerified: Bool
    var documentSignatureVerified: Bool
    var activeAuthentication: Bool?
    var chipAuthentication: Bool?
    var issuerTrustChecked: Bool
    var issuerTrustVerified: Bool?
    var dataGroups: [String]
}

/// Offline, build-pinned CSCA trust bundle used for passive authentication. The build copies the
/// bundle from the exact NFCPassportReader 2.3.3 source checkout only after matching this SHA-256;
/// app updates are therefore the only update channel and a changed dependency cannot silently
/// replace the trust anchors.
enum PassportChipTrustStore {
    static let expectedSHA256 = "31f4c7c556599b96171d8a90d2389f5874ddad15c63fd23e9d17075603918b89"
    static let sourceVersion = "NFCPassportReader 2.3.3 trust snapshot"

    static func verifiedURL(bundle: Bundle = .main) -> URL? {
        guard let url = bundle.url(forResource: "ePassport-master-list", withExtension: "pem"),
              let data = try? Data(contentsOf: url) else { return nil }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == expectedSHA256 else {
            Log.data.error("Pinned ePassport trust bundle failed its SHA-256 check")
            return nil
        }
        return url
    }
}

struct PassportChipRecord: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var scannedAt: Date
    var documentType: String
    var issuingISO2: String?
    var nationalityISO2: String?
    var givenNames: String
    var surname: String
    var dateOfBirth: Date?
    var dateOfIssue: Date?
    var dateOfExpiration: Date
    /// Only the final four characters are retained. The full document number and MRZ are never saved.
    var documentNumberSuffix: String
    var gender: String?
    var portraitJPEG: Data?
    var security: PassportChipSecurity

    var displayName: String {
        [givenNames, surname].filter { !$0.isEmpty }.joined(separator: " ")
    }

    var maskedDocumentNumber: String {
        PassportCensoredSharePolicy.maskedDocumentNumber(suffix: documentNumberSuffix)
    }

    func retaining(_ choices: PassportChipSaveChoices) -> PassportChipRecord {
        var copy = self
        if !choices.name { copy.givenNames = ""; copy.surname = "" }
        if !choices.birthDate { copy.dateOfBirth = nil }
        if !choices.gender { copy.gender = nil }
        if !choices.portrait { copy.portraitJPEG = nil }
        if !choices.documentSuffix { copy.documentNumberSuffix = "" }
        return copy
    }

    /// Redacted by construction: issuing country and aggregate travel counts are the only
    /// passport-derived values that can leave the private detail screen.
    func redactedEraSummary(_ summary: PassportEraSummary?) -> String {
        let country = issuingISO2.flatMap { Locale.current.localizedString(forRegionCode: $0) }
            ?? String(localized: "my passport")
        guard let summary else {
            return String(localized: "My \(country) Passport Era, made with Mapsake")
        }
        return String(localized: "My \(country) Passport Era: \(summary.countries) countries, \(summary.cities) cities, \(summary.travelDays) travel days, and \(summary.photos) photos. Made with Mapsake.")
    }
}

enum PassportCensoredSharePolicy {
    static let visibleDocumentSuffixCount = 4

    static func maskedDocumentNumber(suffix: String) -> String {
        let visible = String(suffix.suffix(visibleDocumentSuffixCount))
        return visible.isEmpty ? String(localized: "Not saved") : "•••• \(visible)"
    }
}

/// The complete, explicit field list permitted in the user-requested censored passport image.
/// Security details, MRZ material, chip identifiers, and a full document number cannot enter it.
struct PassportCensoredShareContent: Equatable, Sendable {
    var displayName: String
    var issuingISO2: String?
    var portraitJPEG: Data?
    var dateOfBirth: Date?
    var dateOfExpiration: Date
    var maskedDocumentNumber: String

    init(record: PassportChipRecord) {
        displayName = record.displayName
        issuingISO2 = record.issuingISO2
        portraitJPEG = record.portraitJPEG
        dateOfBirth = record.dateOfBirth
        dateOfExpiration = record.dateOfExpiration
        maskedDocumentNumber = PassportCensoredSharePolicy.maskedDocumentNumber(
            suffix: record.documentNumberSuffix)
    }
}

struct PassportChipSaveChoices: Equatable, Sendable {
    var name = true
    var portrait = true
    var birthDate = false
    var gender = false
    var documentSuffix = true
}

enum PassportChipScanPhase: String, Equatable, Sendable {
    case consent, accessDetails, reading, review, completed, cancelled, failed
}

enum PassportChipScanEvent: Equatable, Sendable {
    case consented, beginRead, readSucceeded, readFailed, retry, save, cancel
}

/// Pure transition policy for cancellation/retry regression tests. Core NFC owns its system sheet,
/// while Mapsake owns what happens before and after it; invalid/out-of-order callbacks are ignored.
enum PassportChipScanPolicy {
    static func transition(from phase: PassportChipScanPhase, event: PassportChipScanEvent) -> PassportChipScanPhase {
        switch (phase, event) {
        case (.consent, .consented): .accessDetails
        case (.accessDetails, .beginRead): .reading
        case (.reading, .readSucceeded): .review
        case (.reading, .readFailed): .failed
        case (.failed, .retry): .accessDetails
        case (.review, .save): .completed
        case (.consent, .cancel), (.accessDetails, .cancel), (.reading, .cancel),
             (.review, .cancel), (.failed, .cancel): .cancelled
        default: phase
        }
    }
}

enum PassportChipVaultError: LocalizedError, Equatable {
    case unavailable
    case keyUnavailable
    case unreadable
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "Private passport storage is unavailable on this device.")
        case .keyUnavailable: String(localized: "Mapsake couldn't secure the passport vault key.")
        case .unreadable: String(localized: "The private passport vault couldn't be opened. Its existing data was left untouched.")
        case .writeFailed: String(localized: "The passport couldn't be saved. Existing passport data was left untouched.")
        }
    }
}

/// Small encrypted vault. The AES key is device-bound (`WhenUnlockedThisDeviceOnly`), the ciphertext
/// has complete file protection and is excluded from iCloud/device backup. Atomic writes ensure a
/// failed update never destroys the last readable vault.
enum PassportChipVaultStore {
    static let keychainKey = "passportChip.vaultKey.v1"
    static let filename = "passport-chip-vault-v1.bin"

    static func liveURL(fileManager: FileManager = .default) throws -> URL {
        let root = try fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                       appropriateFor: nil, create: true)
        let directory = root.appendingPathComponent("PrivatePassport", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.protectionKey: FileProtectionType.complete])
        StoragePolicy.excludeFromBackup(directory)
        return directory.appendingPathComponent(filename)
    }

    static func load(from url: URL? = nil, keyData: Data? = nil) throws -> [PassportChipRecord] {
        let target = try url ?? liveURL()
        guard FileManager.default.fileExists(atPath: target.path) else { return [] }
        guard let key = try resolvedKey(existingOnly: true, override: keyData) else {
            throw PassportChipVaultError.keyUnavailable
        }
        do {
            let sealed = try AES.GCM.SealedBox(combined: Data(contentsOf: target))
            let clear = try AES.GCM.open(sealed, using: key)
            return try JSONDecoder.passportChip.decode([PassportChipRecord].self, from: clear)
        } catch {
            Log.data.error("Private passport vault read failed; preserving ciphertext: \(error.localizedDescription, privacy: .public)")
            throw PassportChipVaultError.unreadable
        }
    }

    static func save(_ records: [PassportChipRecord], to url: URL? = nil, keyData: Data? = nil) throws {
        let target = try url ?? liveURL()
        let key = try resolvedKey(existingOnly: false, override: keyData)
            ?? { fatalError("resolvedKey(existingOnly: false) must return a key") }()
        do {
            let clear = try JSONEncoder.passportChip.encode(records)
            let combined = try AES.GCM.seal(clear, using: key).combined!
            // Verify before touching the existing file. This catches an encoding/encryption defect
            // without creating a one-way door for an already-saved passport.
            let check = try AES.GCM.open(AES.GCM.SealedBox(combined: combined), using: key)
            guard check == clear else { throw PassportChipVaultError.writeFailed }
            try combined.write(to: target, options: [.atomic, .completeFileProtection])
            StoragePolicy.excludeFromBackup(target)
        } catch let error as PassportChipVaultError {
            throw error
        } catch {
            Log.data.error("Private passport vault write failed: \(error.localizedDescription, privacy: .public)")
            throw PassportChipVaultError.writeFailed
        }
    }

    /// Factory-reset path. Delete ciphertext first and only then its key; reversing that order
    /// would make a transient file-system failure leave unrecoverable sensitive data behind.
    @discardableResult
    static func reset() -> Bool {
        do {
            let url = try liveURL()
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            return Keychain.setDeviceOnly(nil, for: keychainKey)
        } catch {
            Log.data.error("Private passport vault reset failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private static func resolvedKey(existingOnly: Bool, override: Data?) throws -> SymmetricKey? {
        if let override {
            guard override.count == 32 else { throw PassportChipVaultError.keyUnavailable }
            return SymmetricKey(data: override)
        }
        if let encoded = Keychain.get(keychainKey), let data = Data(base64Encoded: encoded), data.count == 32 {
            return SymmetricKey(data: data)
        }
        guard !existingOnly else { return nil }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        guard Keychain.setDeviceOnly(data.base64EncodedString(), for: keychainKey) else {
            throw PassportChipVaultError.keyUnavailable
        }
        return key
    }
}

private extension JSONEncoder {
    static var passportChip: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var passportChip: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

@MainActor @Observable
final class PassportChipVault {
    private(set) var records: [PassportChipRecord] = []
    private(set) var loaded = false
    var errorMessage: String?

    func load() {
        guard !loaded else { return }
        do {
            records = try PassportChipVaultStore.load().sorted { $0.dateOfExpiration > $1.dateOfExpiration }
            loaded = true
        } catch {
            // Do not silently reinterpret a failed read as an empty vault: that could let a later
            // save overwrite recoverable ciphertext. Keep `loaded == false` and surface the problem.
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func add(_ record: PassportChipRecord) -> Bool {
        guard loaded else {
            errorMessage = PassportChipVaultError.unavailable.localizedDescription
            return false
        }
        var candidate = records.filter { $0.id != record.id }
        candidate.append(record)
        candidate.sort { $0.dateOfExpiration > $1.dateOfExpiration }
        return commit(candidate)
    }

    @discardableResult
    func delete(_ id: UUID) -> Bool {
        guard loaded else { return false }
        return commit(records.filter { $0.id != id })
    }

    private func commit(_ candidate: [PassportChipRecord]) -> Bool {
        do {
            try PassportChipVaultStore.save(candidate)
            records = candidate
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

struct PassportChipAccess: Equatable, Sendable {
    var passportNumber: String
    var dateOfBirth: Date
    var dateOfExpiration: Date

    enum ValidationError: LocalizedError, Equatable {
        case passportNumber
        case dateOrder

        var errorDescription: String? {
            switch self {
            case .passportNumber: String(localized: "Enter the passport number exactly as printed (up to 9 letters or numbers).")
            case .dateOrder: String(localized: "Check the birth and expiration dates.")
            }
        }
    }

    func validated() throws -> PassportChipAccess {
        let normalized = Self.normalizeDocumentNumber(passportNumber)
        guard !normalized.isEmpty, normalized.count <= 9,
              normalized.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            throw ValidationError.passportNumber
        }
        guard dateOfBirth < dateOfExpiration else { throw ValidationError.dateOrder }
        return PassportChipAccess(passportNumber: normalized, dateOfBirth: dateOfBirth,
                                  dateOfExpiration: dateOfExpiration)
    }

    var mrzKey: String {
        let number = String(Self.normalizeDocumentNumber(passportNumber).prefix(9))
            .padding(toLength: 9, withPad: "<", startingAt: 0)
        let birth = Self.mrzDate.string(from: dateOfBirth)
        let expiry = Self.mrzDate.string(from: dateOfExpiration)
        return number + Self.checkDigit(number) + birth + Self.checkDigit(birth)
            + expiry + Self.checkDigit(expiry)
    }

    static func normalizeDocumentNumber(_ value: String) -> String {
        value.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    static func checkDigit(_ value: String) -> String {
        let weights = [7, 3, 1]
        let sum = value.enumerated().reduce(0) { partial, item in
            let scalar = item.element.asciiValue ?? 60
            let number: Int
            switch scalar {
            case 48...57: number = Int(scalar - 48)
            case 65...90: number = Int(scalar - 65) + 10
            default: number = 0
            }
            return partial + number * weights[item.offset % weights.count]
        }
        return String(sum % 10)
    }

    private static let mrzDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyMMdd"
        return formatter
    }()
}

/// The exact, check-digit-validated key captured from the camera's two MRZ lines. Reusing the
/// checked characters avoids a lossy OCR -> Date -> string round trip. Any manual field edit makes
/// the access tuple differ and automatically falls back to a newly generated key.
struct PassportChipCapturedAccess: Equatable, Sendable {
    let access: PassportChipAccess
    let exactMRZKey: String

    init?(access: PassportChipAccess, exactMRZKey: String) {
        guard let valid = try? access.validated(), Self.isCheckedMRZKey(exactMRZKey) else {
            return nil
        }
        self.access = valid
        self.exactMRZKey = exactMRZKey
    }

    func resolvedMRZKey(for current: PassportChipAccess) throws -> String {
        let valid = try current.validated()
        return valid == access ? exactMRZKey : valid.mrzKey
    }

    private static func isCheckedMRZKey(_ value: String) -> Bool {
        let characters = Array(value)
        guard characters.count == 24,
              characters.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "<") })
        else { return false }
        let document = String(characters[0..<9])
        let birth = String(characters[10..<16])
        let expiration = String(characters[17..<23])
        return String(characters[9]) == PassportChipAccess.checkDigit(document)
            && String(characters[16]) == PassportChipAccess.checkDigit(birth)
            && String(characters[23]) == PassportChipAccess.checkDigit(expiration)
    }
}

struct PassportEraSummary: Equatable, Sendable {
    var start: Date
    var startIsEstimated: Bool
    var countries: Int
    var regions: Int
    var cities: Int
    var airports: Int
    var parksAndHeritage: Int
    var travelDays: Int
    var photos: Int
    var trips: [PassportEraTrip]

    @MainActor
    static func build(record: PassportChipRecord, marks: [PlaceMark], photos: [String: PhotoMeta],
                      savedTrips: [SavedTrip] = []) -> Self {
        let calendar = Calendar(identifier: .gregorian)
        let startIsEstimated = record.dateOfIssue == nil
        let start = record.dateOfIssue
            ?? calendar.date(byAdding: .year, value: -10, to: record.dateOfExpiration)
            ?? record.scannedAt
        let end = record.dateOfExpiration
        let inEra: (Date) -> Bool = { $0 >= start && $0 <= end }
        let scoped = marks.filter { mark in
            guard let from = mark.startDate else { return mark.presenceDays.contains(where: inEra) }
            if from <= end && (mark.endDate ?? from) >= start { return true }
            return !mark.hasVisitRange && mark.presenceDays.contains(where: inEra)
        }
        var places: [PlaceKind: Set<String>] = [:]
        for mark in scoped {
            places[mark.kind, default: []].insert(mark.gazetteerID ?? mark.name)
        }
        func count(_ kind: PlaceKind) -> Int { places[kind]?.count ?? 0 }
        let lower = calendar.startOfDay(for: start)
        let upper = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)) ?? end
        let interval = DateInterval(start: lower, end: max(lower, upper))
        let days = VisitDuration.travelDays(scoped, within: interval, calendar: calendar)
        let destinationIDs = Set(FeaturedDestinationCatalog.destinations.map(\.id))
        let destinations = Set(scoped.compactMap { mark -> String? in
            guard let raw = mark.gazetteerID, raw.hasPrefix("destination:") else { return nil }
            let id = String(raw.dropFirst("destination:".count))
            return destinationIDs.contains(id) ? id : nil
        })
        let trips = savedTrips.filter { trip in
            guard let from = trip.startDate ?? trip.endDate else {
                return !Set(trip.stopIDs).isDisjoint(with: Set(scoped.map(\.id)))
            }
            let to = trip.endDate ?? from
            return from <= end && to >= start
        }.sorted {
            ($0.startDate ?? $0.endDate ?? .distantPast) < ($1.startDate ?? $1.endDate ?? .distantPast)
        }.map {
            PassportEraTrip(id: $0.id,
                            title: $0.title.isEmpty ? String(localized: "Untitled trip") : $0.title,
                            startDate: $0.startDate, endDate: $0.endDate,
                            stopCount: $0.stopIDs.count)
        }
        return Self(
            start: start,
            startIsEstimated: startIsEstimated,
            countries: count(.country), regions: count(.region), cities: count(.city), airports: count(.airport),
            parksAndHeritage: destinations.count, travelDays: days,
            photos: photos.values.reduce(0) { $0 + (($1.date.map(inEra) ?? false) ? 1 : 0) },
            trips: trips
        )
    }
}

struct PassportEraTrip: Identifiable, Equatable, Sendable {
    var id: UUID
    var title: String
    var startDate: Date?
    var endDate: Date?
    var stopCount: Int
}
