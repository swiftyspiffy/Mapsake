//
//  UserDataIntegrity.swift
//  MapsakeBenchTests
//
//  Canonical, field-by-field snapshots of every user-data model in the app schema. Tests compare
//  changes as table/id/field names so failures never print a user's actual values.
//

import Foundation
import SwiftData
import XCTest
@testable import Mapsake

struct UserDataSnapshot: Equatable {
    struct Record: Equatable {
        var id: String
        var fields: [String: String]
    }

    var tables: [String: [Record]]

    @MainActor
    static func capture(_ context: ModelContext) throws -> UserDataSnapshot {
        var tables: [String: [Record]] = [:]

        tables["PlaceMark"] = try context.fetch(FetchDescriptor<PlaceMark>()).map { mark in
            record(mark.id, [
                "statusRaw": value(mark.statusRaw), "kindRaw": value(mark.kindRaw),
                "sourceRaw": value(mark.sourceRaw), "gazetteerID": value(mark.gazetteerID),
                "name": value(mark.name), "subtitle": value(mark.subtitle),
                "latitude": value(mark.latitude), "longitude": value(mark.longitude),
                "countryISO2": value(mark.countryISO2), "regionCode": value(mark.regionCode),
                "continentCode": value(mark.continentCode), "startDate": value(mark.startDate),
                "endDate": value(mark.endDate), "note": value(mark.note),
                "presenceDays": value(mark.presenceDays), "dayCountOverride": value(mark.dayCountOverride),
                "usesVisitDates": mark.usesVisitDates.map(Self.value) ?? "nil",
                "photoCount": value(mark.photoCount), "createdAt": value(mark.createdAt),
                "updatedAt": value(mark.updatedAt), "profileID": value(mark.profile?.id)
            ])
        }

        tables["Profile"] = try context.fetch(FetchDescriptor<Profile>()).map { profile in
            record(profile.id, [
                "displayName": value(profile.displayName), "createdAt": value(profile.createdAt),
                "isActive": value(profile.isActive), "avatarData": value(profile.avatarData),
                "bannerData": value(profile.bannerData),
                "additionalHomesData": value(profile.additionalHomesData),
                "shareCode": value(profile.shareCode), "homeName": value(profile.homeName),
                "homeSubtitle": value(profile.homeSubtitle), "homeCountryISO2": value(profile.homeCountryISO2),
                "homeRegionCode": value(profile.homeRegionCode), "homeLatitude": value(profile.homeLatitude),
                "homeLongitude": value(profile.homeLongitude),
                "shareHomeWithFriends": value(profile.shareHomeWithFriends),
                "publicShareId": value(profile.publicShareId), "publicManageKey": value(profile.publicManageKey),
                "isPublicShareOn": value(profile.isPublicShareOn),
                "publicShareLenses": value(profile.publicShareLenses),
                "publicShareSurfaces": value(profile.publicShareSurfaces),
                "publicShareExpiresAt": value(profile.publicShareExpiresAt),
                "publicShareHasPassword": value(profile.publicShareHasPassword),
                "publicShareUpdatedAt": value(profile.publicShareUpdatedAt)
            ])
        }

        tables["PhotoImportBatch"] = try context.fetch(FetchDescriptor<PhotoImportBatch>()).map { batch in
            record(batch.id, [
                "importedAt": value(batch.importedAt), "photoCount": value(batch.photoCount),
                "createdMarkIDs": batch.createdMarkIDs.map(\.uuidString).joined(separator: ","),
                "note": value(batch.note)
            ])
        }

        tables["Friend"] = try context.fetch(FetchDescriptor<Friend>()).map { friend in
            record(friend.id, [
                "displayName": value(friend.displayName), "addedAt": value(friend.addedAt),
                "colorHue": value(friend.colorHue), "isOutgoing": value(friend.isOutgoing),
                "shareVisited": value(friend.shareVisited), "shareLived": value(friend.shareLived),
                "shareNext": value(friend.shareNext), "cloudShareURL": value(friend.cloudShareURL),
                "shareZoneName": value(friend.shareZoneName), "shareRecordName": value(friend.shareRecordName),
                "isIncoming": value(friend.isIncoming), "cachedStatsJSON": value(friend.cachedStatsJSON),
                "shareCode": value(friend.shareCode), "notifyVisited": value(friend.notifyVisited),
                "notifyLived": value(friend.notifyLived), "notifyNext": value(friend.notifyNext),
                "notifyCooldownHours": value(friend.notifyCooldownHours),
                "lastNotifiedAt": value(friend.lastNotifiedAt)
            ])
        }

        tables["PassportBook"] = try context.fetch(FetchDescriptor<PassportBook>()).map { book in
            record(book.id, [
                "name": value(book.name), "issuingCountryISO2": value(book.issuingCountryISO2),
                "validFrom": value(book.validFrom), "validTo": value(book.validTo),
                "isCurrent": value(book.isCurrent), "coverStyleRaw": value(book.coverStyleRaw),
                "docType": value(book.docType), "passportNumber": value(book.passportNumber),
                "surname": value(book.surname), "givenNames": value(book.givenNames),
                "nationalityISO2": value(book.nationalityISO2), "dateOfBirth": value(book.dateOfBirth),
                "placeOfBirth": value(book.placeOfBirth), "photoSourceRaw": value(book.photoSourceRaw),
                "photoAssetLocalID": value(book.photoAssetLocalID),
                "photoAssetCloudID": value(book.photoAssetCloudID),
                "createdAt": value(book.createdAt), "updatedAt": value(book.updatedAt)
            ])
        }

        tables["PassportStamp"] = try context.fetch(FetchDescriptor<PassportStamp>()).map { stamp in
            record(stamp.id, [
                "countryISO2": value(stamp.countryISO2), "gazetteerID": value(stamp.gazetteerID),
                "placeMarkID": value(stamp.placeMarkID), "sourceRaw": value(stamp.sourceRaw),
                "assetLocalID": value(stamp.assetLocalID), "assetCloudID": value(stamp.assetCloudID),
                "pointOfEntryName": value(stamp.pointOfEntryName),
                "pointOfEntryGazetteerID": value(stamp.pointOfEntryGazetteerID),
                "methodRaw": value(stamp.methodRaw), "directionRaw": value(stamp.directionRaw),
                "entryDate": value(stamp.entryDate), "note": value(stamp.note),
                "pageNumber": value(stamp.pageNumber), "isFavorite": value(stamp.isFavorite),
                "bookID": value(stamp.bookID), "ocrText": value(stamp.ocrText),
                "cropRect": value(stamp.cropRect), "createdAt": value(stamp.createdAt),
                "updatedAt": value(stamp.updatedAt)
            ])
        }

        tables["SyncedConfigurationRecord"] = try context.fetch(
            FetchDescriptor<SyncedConfigurationRecord>()).map { configuration in
            record(configuration.id, [
                "key": value(configuration.key), "payload": value(configuration.payload),
                "updatedAt": value(configuration.updatedAt), "isDeleted": value(configuration.isDeleted),
                "isInitialSeed": value(configuration.isInitialSeed),
                "isDefaultValue": value(configuration.isDefaultValue)
            ])
        }

        tables["MaplightChunk"] = try context.fetch(FetchDescriptor<MaplightChunk>()).map { chunk in
            record(chunk.id, [
                "profileID": value(chunk.profileID), "generationID": value(chunk.generationID),
                "tileKey": value(chunk.tileKey), "encodedOrigins": value(chunk.encodedOrigins),
                "createdAt": value(chunk.createdAt), "updatedAt": value(chunk.updatedAt)
            ])
        }

        tables["MovementChunk"] = try context.fetch(FetchDescriptor<MovementChunk>()).map { chunk in
            record(chunk.id, ["deviceID": value(chunk.deviceID), "generation": value(chunk.generation),
                "start": value(chunk.start), "end": value(chunk.end), "payload": value(chunk.payload),
                "digest": value(chunk.digest), "compacted": value(chunk.compacted), "privacyRevision": value(chunk.privacyRevision), "updatedAt": value(chunk.updatedAt)])
        }
        tables["MovementChange"] = try context.fetch(FetchDescriptor<MovementChange>()).map { change in
            record(change.id, ["key": value(change.key), "kind": value(change.kind), "payload": value(change.payload), "updatedAt": value(change.updatedAt)])
        }
        for key in tables.keys {
            let ordered = (tables[key] ?? []).sorted {
                if $0.id != $1.id { return $0.id < $1.id }
                return stableFields($0.fields) < stableFields($1.fields)
            }
            let counts = Dictionary(grouping: ordered, by: \.id).mapValues(\.count)
            var occurrences: [String: Int] = [:]
            tables[key] = ordered.map { record in
                guard counts[record.id, default: 0] > 1 else { return record }
                let occurrence = occurrences[record.id, default: 0]
                occurrences[record.id] = occurrence + 1
                return Record(id: "\(record.id)#\(occurrence)", fields: record.fields)
            }
        }
        return UserDataSnapshot(tables: tables)
    }

    private static func stableFields(_ fields: [String: String]) -> String {
        fields.keys.sorted().map { "\($0)=\(fields[$0] ?? "")" }.joined(separator: "\u{1f}")
    }

    private static func record(_ id: UUID, _ fields: [String: String]) -> Record {
        Record(id: id.uuidString, fields: fields)
    }

    private static func value(_ value: String?) -> String { value.map { "s:\($0)" } ?? "nil" }
    private static func value(_ value: String) -> String { "s:\(value)" }
    private static func value(_ value: UUID?) -> String { value.map { "u:\($0.uuidString)" } ?? "nil" }
    private static func value(_ value: UUID) -> String { "u:\(value.uuidString)" }
    private static func value(_ value: Date?) -> String { value.map(Self.value) ?? "nil" }
    private static func value(_ value: Date) -> String { "t:\(value.timeIntervalSinceReferenceDate.bitPattern)" }
    private static func value(_ value: Double?) -> String { value.map { "d:\($0.bitPattern)" } ?? "nil" }
    private static func value(_ value: Double) -> String { "d:\(value.bitPattern)" }
    private static func value(_ value: Int?) -> String { value.map { "i:\($0)" } ?? "nil" }
    private static func value(_ value: Int) -> String { "i:\(value)" }
    private static func value(_ value: Bool) -> String { value ? "b:1" : "b:0" }
    private static func value(_ value: Data?) -> String { value.map { "x:\($0.base64EncodedString())" } ?? "nil" }
    private static func value(_ value: [Date]) -> String { value.map(Self.value).joined(separator: ",") }
}

struct UserDataMutationContract {
    var inserted: [String: Set<String>] = [:]
    var deleted: [String: Set<String>] = [:]
    var updatedFields: [String: [String: Set<String>]] = [:]
    var allowAnyInsertionIn: Set<String> = []
}

struct UserDataMutationDiff {
    var inserted: [String: Set<String>] = [:]
    var deleted: [String: Set<String>] = [:]
    var updatedFields: [String: [String: Set<String>]] = [:]

    var isEmpty: Bool {
        inserted.values.allSatisfy(\.isEmpty)
            && deleted.values.allSatisfy(\.isEmpty)
            && updatedFields.values.allSatisfy { $0.values.allSatisfy(\.isEmpty) }
    }

    static func between(_ before: UserDataSnapshot, _ after: UserDataSnapshot) -> Self {
        var result = Self()
        for table in Set(before.tables.keys).union(after.tables.keys) {
            let old = Dictionary(uniqueKeysWithValues: (before.tables[table] ?? []).map { ($0.id, $0) })
            let new = Dictionary(uniqueKeysWithValues: (after.tables[table] ?? []).map { ($0.id, $0) })
            let oldIDs = Set(old.keys), newIDs = Set(new.keys)
            result.inserted[table] = newIDs.subtracting(oldIDs)
            result.deleted[table] = oldIDs.subtracting(newIDs)
            for id in oldIDs.intersection(newIDs) {
                let oldFields = Set(old[id]?.fields.keys.map { $0 } ?? [])
                let newFields = Set(new[id]?.fields.keys.map { $0 } ?? [])
                let fieldNames = oldFields.union(newFields)
                let changes = Set(fieldNames.filter { old[id]?.fields[$0] != new[id]?.fields[$0] })
                if !changes.isEmpty { result.updatedFields[table, default: [:]][id] = changes }
            }
        }
        return result
    }

    func unexpected(under contract: UserDataMutationContract) -> [String] {
        var failures: [String] = []
        for (table, ids) in inserted where !contract.allowAnyInsertionIn.contains(table) {
            for id in ids.subtracting(contract.inserted[table] ?? []) {
                failures.append("unexpected insert \(table)/\(id)")
            }
        }
        for (table, ids) in deleted {
            for id in ids.subtracting(contract.deleted[table] ?? []) {
                failures.append("unexpected delete \(table)/\(id)")
            }
        }
        for (table, records) in updatedFields {
            for (id, fields) in records {
                for field in fields.subtracting(contract.updatedFields[table]?[id] ?? []) {
                    failures.append("unexpected update \(table)/\(id).\(field)")
                }
            }
        }
        return failures.sorted()
    }
}

extension XCTestCase {
    func assertUserDataMutation(
        from before: UserDataSnapshot,
        to after: UserDataSnapshot,
        contract: UserDataMutationContract = .init(),
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let failures = UserDataMutationDiff.between(before, after).unexpected(under: contract)
        if !failures.isEmpty {
            XCTFail(failures.joined(separator: "\n"), file: file, line: line)
        }
    }
}
