//
//  RemoteMCPModels.swift
//  Mapsake
//
//  Portable, encrypted projection used by Remote AI Access. The projection is a read model only:
//  it never becomes a persistence source and can always be rebuilt from the authoritative app data.
//

import Foundation
import CryptoKit

nonisolated enum RemoteMCPProtocol {
    static let version = "1"
    static let snapshotSchemaVersion = 1
    static let relayAAD = Data("mapsake-mcp-relay-v1".utf8)
    static let pairingAAD = Data("mapsake-mcp-pair-v1".utf8)
    static let maxCipherChunkBytes = 620 * 1_024
    static let maxUploadChunkBytes = 450 * 1_024
    static let maxImportBytes = 180 * 1_024 * 1_024

    /// Raw X25519 public key for the Mapsake MCP pairing service. Its private counterpart is kept
    /// only in the website deployment secret store. Rotating it requires an additive key-id field;
    /// already-connected clients use their relay key and are unaffected.
    static let pairingPublicKeyBase64 = "HK1JcF1/zmPdRgXskqkqbOZe/ls94TqdkwSv9Cz2EC0="

    static func seal(_ plaintext: Data, relayKey: Data) throws -> Data {
        guard relayKey.count == 32 else { throw RemoteMCPError.invalidRelayKey }
        let box = try ChaChaPoly.seal(
            plaintext, using: SymmetricKey(data: relayKey), authenticating: relayAAD)
        return box.combined
    }

    static func open(_ ciphertext: Data, relayKey: Data) throws -> Data {
        guard relayKey.count == 32 else { throw RemoteMCPError.invalidRelayKey }
        return try ChaChaPoly.open(
            ChaChaPoly.SealedBox(combined: ciphertext),
            using: SymmetricKey(data: relayKey), authenticating: relayAAD)
    }

    static func pairingEnvelope(_ value: RemoteMCPPairEnvelope) throws -> Data {
        guard let serverPublicData = Data(base64Encoded: pairingPublicKeyBase64),
              serverPublicData.count == 32 else { throw RemoteMCPError.invalidPairingKey }
        let serverPublic = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: serverPublicData)
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let secret = try ephemeral.sharedSecretFromKeyAgreement(with: serverPublic)
        let key = secret.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data(), sharedInfo: pairingAAD, outputByteCount: 32)
        let plaintext = try encoder.encode(value)
        let box = try ChaChaPoly.seal(plaintext, using: key, authenticating: pairingAAD)
        return ephemeral.publicKey.rawRepresentation + box.combined
    }

    static func chunk(_ data: Data, maximum: Int = maxCipherChunkBytes) -> [Data] {
        guard !data.isEmpty, maximum > 0 else { return [] }
        return stride(from: 0, to: data.count, by: maximum).map { start in
            data.subdata(in: start..<min(start + maximum, data.count))
        }
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func pairingRecordName(code: String) -> String {
        let normalized = normalizePairingCode(code)
        let prefix = SHA256.hash(data: Data(normalized.utf8)).prefix(16)
        return "mcp-pair-" + prefix.map { String(format: "%02x", $0) }.joined()
    }

    static func normalizePairingCode(_ code: String) -> String {
        code.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// Fresh coders make background projection work independent of any shared mutable formatter
    /// state while preserving the exact wire format used by the compatibility tests.
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
}

nonisolated enum RemoteMCPError: LocalizedError {
    case disabled
    case iCloudUnavailable
    case invalidRelayKey
    case invalidPairingKey
    case incompatibleCommand
    case expiredCommand
    case malformedCommand
    case staleRecord
    case ambiguousPlace([RemoteMCPPlaceCandidate])
    case noMatchingPlace
    case invalidConfirmation
    case importTooLarge
    case importInvalid(String)
    case exportProtected
    case existingPlaceRequiresExactUpdate
    case provenanceUnavailable
    case sourceRestricted

    var errorDescription: String? {
        switch self {
        case .disabled: String(localized: "Remote AI Access is off.")
        case .provenanceUnavailable: String(localized: "Mapsake could not verify the data sources for Remote AI Access. Refresh from the app and try again.")
        case .sourceRestricted: String(localized: "This data needs to be reviewed in Mapsake because its source is not eligible for Remote AI Access.")
        case .iCloudUnavailable: String(localized: "Remote AI Access needs iCloud to be available for Mapsake.")
        case .invalidRelayKey: String(localized: "The encrypted relay key is invalid.")
        case .invalidPairingKey: String(localized: "Mapsake could not create a secure pairing envelope.")
        case .incompatibleCommand: String(localized: "This request was created by an incompatible Mapsake protocol version.")
        case .expiredCommand: String(localized: "This remote request expired before Mapsake could process it.")
        case .malformedCommand: String(localized: "The encrypted request is incomplete or malformed.")
        case .staleRecord: String(localized: "This place changed on another device. Read it again before editing it.")
        case .ambiguousPlace: String(localized: "More than one place matches. Choose one of the returned candidates.")
        case .noMatchingPlace: String(localized: "Mapsake could not find that place in its offline catalog.")
        case .invalidConfirmation: String(localized: "The confirmation does not match the reviewed operation.")
        case .importTooLarge: String(localized: "That import is larger than Mapsake's safe remote-import limit.")
        case .importInvalid(let detail): detail
        case .exportProtected: String(localized: "Mapsake's export PIN protection is on. Open Mapsake and export from Manage Data.")
        case .existingPlaceRequiresExactUpdate: String(localized: "That place is already marked. Read its exact record, then use update_place so Mapsake can protect newer manual edits.")
        }
    }
}

nonisolated struct RemoteMCPPairEnvelope: Codable, Sendable {
    var relayID: String
    var relayKey: String
    var tokenVersion: String
    var scopes: [String]

    enum CodingKeys: String, CodingKey {
        case relayID = "relay_id"
        case relayKey = "relay_key"
        case tokenVersion = "token_version"
        case scopes
    }
}

nonisolated struct RemoteMCPSnapshot: Codable, Sendable {
    var schemaVersion: Int
    var dataPolicyVersion: Int = 2
    var generatedAt: Date
    var locale: String
    var profile: Profile
    var marks: [Mark]
    var trips: [Trip]
    var stamps: [Stamp]
    var statistics: [String: Int]

    struct Profile: Codable, Sendable {
        var displayName: String?
        var homeName: String?
        var homeCountryISO2: String?
        var homeRegionCode: String?
        var homeLatitude: Double?
        var homeLongitude: Double?
    }

    struct Mark: Codable, Sendable {
        var id: UUID
        var status: String
        var kind: String
        var gazetteerID: String?
        var name: String
        var subtitle: String?
        var latitude: Double?
        var longitude: Double?
        var countryISO2: String?
        var regionCode: String?
        var continentCode: String?
        var startDate: Date?
        var endDate: Date?
        var note: String?
        var source: String
        var createdAt: Date
        var updatedAt: Date
        var presenceDays: [Date]?
        var photoCount: Int?
        var daysSpent: Int?
    }

    struct Trip: Codable, Sendable {
        var id: UUID
        var stopIDs: [UUID]
        var title: String?
        var notes: String?
        var startDate: Date?
        var endDate: Date?
        var hidden: Bool?
        var excludedStopIDs: [UUID]?
        var createdAt: Date
        var updatedAt: Date
    }

    struct Stamp: Codable, Sendable {
        var id: UUID
        var countryISO2: String
        var gazetteerID: String?
        var placeMarkID: UUID?
        var pointOfEntryName: String?
        var method: String?
        var type: String?
        var entryDate: Date?
        var note: String?
        var pageNumber: Int?
        var favorite: Bool?
    }
}

nonisolated struct RemoteMCPCommand: Codable, Sendable {
    var schemaVersion: Int
    var operationID: String
    var kind: String
    var createdAt: Date
    var arguments: JSONValue
}

/// Small JSON value used only at the encrypted command boundary. Domain writes immediately decode
/// the object into a typed payload; arbitrary values never reach SwiftData.
nonisolated enum JSONValue: Codable, Sendable, Equatable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([String: JSONValue].self) { self = .object(value) }
        else { self = .array(try container.decode([JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    var objectValue: [String: JSONValue]? { if case .object(let value) = self { value } else { nil } }
    var stringValue: String? { if case .string(let value) = self { value } else { nil } }
    var boolValue: Bool? { if case .bool(let value) = self { value } else { nil } }
    var intValue: Int? {
        if case .number(let value) = self, value.isFinite { return Int(exactly: value) }
        return nil
    }
}

nonisolated struct RemoteMCPPlaceCandidate: Codable, Sendable, Equatable {
    var gazetteerID: String
    var kind: String
    var name: String
    var subtitle: String
    var countryISO2: String?
    var regionCode: String?
}

nonisolated struct RemoteMCPImportPlan: Codable, Sendable {
    var previewOperationID: String
    var confirmationToken: String
    var filename: String
    var source: String
    var createdAt: Date
    var marks: [BackupService.MarkDTO]
    var backups: [BackupService.BackupFile]
    var restoreBackupSidecars: Bool
    var inputSHA256: String
    /// The encrypted source upload stays in CloudKit until commit/expiry so another one of the
    /// user's Mapsake devices can reconstruct the exact reviewed plan before applying it.
    var uploadID: String? = nil
    var uploadChunkCount: Int? = nil
}
