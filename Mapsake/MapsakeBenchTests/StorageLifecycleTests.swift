//
//  StorageLifecycleTests.swift
//  MapsakeBenchTests
//
//  Correctness coverage for authoritative photo-derived data reconciliation.
//

import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class StorageLifecycleTests: XCTestCase {

    func testCloudBackedEmptyDeviceDoesNotDeleteAnotherDevicesPhotoPlaces() throws {
        let originalMode = DataSyncStatus.shared.modelStoreMode
        DataSyncStatus.shared.setModelStoreMode(.cloud)
        defer { DataSyncStatus.shared.setModelStoreMode(originalMode) }
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext

        context.insert(PlaceMark(status: .visited,
                                 kind: .country,
                                 gazetteerID: "AT",
                                 name: "Austria",
                                 countryISO2: "AT",
                                 startDate: Date(timeIntervalSince1970: 1_000),
                                 endDate: Date(timeIntervalSince1970: 2_000),
                                 presenceDays: [Date(timeIntervalSince1970: 1_000)],
                                 photoCount: 8,
                                 source: .photo))

        // This represents a second device that has received the PlaceMark through CloudKit but
        // has never indexed the originating device's photo library.
        let emptyLocalDerivation = ImportEngine.PhotoMarkDerivation(
            coveredKeys: [], previouslyCoveredKeys: [], filtered: [], cachedAssetCount: 0)
        let existing = try context.fetch(FetchDescriptor<PlaceMark>())
        ImportEngine.applyPhotoMarks(emptyLocalDerivation, into: context,
                                     existing: existing, profile: nil)
        try context.save()

        let remaining = try context.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining[0].gazetteerID, "AT")
        XCTAssertEqual(remaining[0].photoCount, 8)
    }

    func testCloudBackedOlderPhotoIndexDoesNotReplaceNewerSyncedEvidence() throws {
        let originalMode = DataSyncStatus.shared.modelStoreMode
        DataSyncStatus.shared.setModelStoreMode(.cloud)
        defer { DataSyncStatus.shared.setModelStoreMode(originalMode) }
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let older = Date(timeIntervalSince1970: 1_000)
        let newer = Date(timeIntervalSince1970: 9_000)
        let synced = PlaceMark(status: .visited,
                               kind: .country,
                               gazetteerID: "AT",
                               name: "Austria",
                               countryISO2: "AT",
                               startDate: older,
                               endDate: newer,
                               presenceDays: [older, newer],
                               photoCount: 8,
                               source: .photo)
        context.insert(synced)

        let olderLocalValue = ResolvedLocale(
            kind: .country, gazetteerID: "AT", name: "Austria", countryISO2: "AT",
            regionCode: nil, continentCode: "EU", lat: nil, lon: nil,
            firstDate: older, lastDate: older, photoCount: 2, days: [older])
        let localDerivation = ImportEngine.PhotoMarkDerivation(
            coveredKeys: ["country:AT"], previouslyCoveredKeys: ["country:AT"],
            filtered: [olderLocalValue], cachedAssetCount: 2)

        ImportEngine.applyPhotoMarks(localDerivation, into: context,
                                     existing: [synced], profile: nil)
        try context.save()

        XCTAssertEqual(synced.startDate, older)
        XCTAssertEqual(synced.endDate, newer)
        XCTAssertEqual(Set(synced.presenceDays), Set([older, newer]))
        XCTAssertEqual(synced.photoCount, 8)
    }

    func testEmptyPhotoDerivationRemovesStalePhotoPlacesAndCounts() throws {
        let originalMode = DataSyncStatus.shared.modelStoreMode
        DataSyncStatus.shared.setModelStoreMode(.local)
        defer { DataSyncStatus.shared.setModelStoreMode(originalMode) }
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext

        context.insert(PlaceMark(status: .visited,
                                 kind: .country,
                                 gazetteerID: "RU",
                                 name: "Russia",
                                 countryISO2: "RU",
                                 photoCount: 1,
                                 source: .photo))
        context.insert(PlaceMark(status: .visited,
                                 kind: .country,
                                 gazetteerID: "BY",
                                 name: "Belarus",
                                 countryISO2: "BY",
                                 photoCount: 4,
                                 source: .imported))

        let derivation = ImportEngine.PhotoMarkDerivation(
            coveredKeys: [],
            previouslyCoveredKeys: ["country:RU", "country:BY"],
            filtered: [],
            cachedAssetCount: 0)
        let existing = try context.fetch(FetchDescriptor<PlaceMark>())
        ImportEngine.applyPhotoMarks(derivation, into: context, existing: existing, profile: nil)
        try context.save()

        let remaining = try context.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertFalse(remaining.contains { $0.gazetteerID == "RU" })
        XCTAssertEqual(remaining.first { $0.gazetteerID == "BY" }?.photoCount, 0)
    }

    func testPhotoDerivationReplacesDatesAndCountsInsteadOfOnlyWidening() throws {
        let originalMode = DataSyncStatus.shared.modelStoreMode
        DataSyncStatus.shared.setModelStoreMode(.local)
        defer { DataSyncStatus.shared.setModelStoreMode(originalMode) }
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let oldStart = Date(timeIntervalSince1970: 1_000)
        let oldEnd = Date(timeIntervalSince1970: 9_000)
        let newStart = Date(timeIntervalSince1970: 4_000)
        let newEnd = Date(timeIntervalSince1970: 5_000)

        let mark = PlaceMark(status: .visited,
                             kind: .country,
                             gazetteerID: "RU",
                             name: "Russia",
                             countryISO2: "RU",
                             startDate: oldStart,
                             endDate: oldEnd,
                             presenceDays: [oldStart, oldEnd],
                             photoCount: 8,
                             source: .photo)
        context.insert(mark)
        let locale = ResolvedLocale(kind: .country,
                                    gazetteerID: "RU",
                                    name: "Russia",
                                    countryISO2: "RU",
                                    regionCode: nil,
                                    continentCode: "EU",
                                    lat: nil,
                                    lon: nil,
                                    firstDate: newStart,
                                    lastDate: newEnd,
                                    photoCount: 2,
                                    days: [newStart, newEnd])
        let derivation = ImportEngine.PhotoMarkDerivation(
            coveredKeys: ["country:RU"],
            previouslyCoveredKeys: ["country:RU"],
            filtered: [locale],
            cachedAssetCount: 2)

        ImportEngine.applyPhotoMarks(derivation, into: context, existing: [mark], profile: nil)
        try context.save()

        XCTAssertEqual(mark.photoCount, 2)
        XCTAssertEqual(mark.startDate, newStart)
        XCTAssertEqual(mark.endDate, newEnd)
        XCTAssertEqual(Set(mark.presenceDays), Set([newStart, newEnd]))
    }
}
