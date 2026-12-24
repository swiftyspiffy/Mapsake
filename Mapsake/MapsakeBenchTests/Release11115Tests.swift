//
//  Release11115Tests.swift
//  MapsakeBenchTests
//
//  iPad/photo-cover and interactive World Time widget regressions. Every projection is
//  read-only over travel records, and local cover recovery may only fill an empty device cache.
//

import XCTest
import UIKit
@testable import Mapsake

final class Release11115Tests: XCTestCase {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    func testHourPickerStartsWithLiveTimeThenSevenWholeHours() throws {
        let live = try XCTUnwrap(isoDate("2026-08-26T09:56:00Z")) // 11:56 in Berlin
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = berlin

        let choices = TravelClockReferenceProjection.hourChoices(
            after: live, calendar: calendar)

        XCTAssertEqual(choices.count, 7)
        XCTAssertEqual(calendar.component(.hour, from: choices[0]), 12)
        XCTAssertEqual(calendar.component(.minute, from: choices[0]), 0)
        XCTAssertEqual(calendar.component(.hour, from: choices[4]), 16)
        XCTAssertTrue(zip(choices, choices.dropFirst()).allSatisfy { $0.0 < $0.1 })
        XCTAssertEqual(
            TravelClockReferenceProjection.effectiveDate(
                liveDate: live, selectedDate: choices[4]),
            choices[4])
    }

    func testHourPickerCrossesMidnightAndDaylightSavingWithoutInventingTimes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = berlin
        let nearMidnight = try XCTUnwrap(isoDate("2026-08-26T21:45:00Z")) // 23:45
        let midnightChoices = TravelClockReferenceProjection.hourChoices(
            after: nearMidnight, calendar: calendar)
        XCTAssertEqual(calendar.component(.hour, from: midnightChoices[0]), 0)
        XCTAssertEqual(calendar.component(.day, from: midnightChoices[0]), 27)

        // Europe/Berlin skips 02:00 on this date. Calendar arithmetic must advance to 03:00,
        // not create a nonexistent wall-clock instant.
        let springForward = try XCTUnwrap(isoDate("2026-03-29T00:56:00Z")) // 01:56 CET
        let dstChoices = TravelClockReferenceProjection.hourChoices(
            after: springForward, calendar: calendar)
        XCTAssertEqual(calendar.component(.hour, from: dstChoices[0]), 3)
        XCTAssertEqual(calendar.component(.minute, from: dstChoices[0]), 0)
    }

    func testSelectingSixteenHundredProjectsTheSameInstantAcrossSixCities() throws {
        let live = try XCTUnwrap(isoDate("2026-08-26T09:56:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = berlin
        let selected = TravelClockReferenceProjection.hourChoices(
            after: live, calendar: calendar)[4]
        let zones = [
            "Europe/Berlin": (16, 26),
            "America/Toronto": (10, 26),
            "Asia/Tokyo": (23, 26),
            "America/Vancouver": (7, 26),
            "Australia/Sydney": (0, 27),
            "Africa/Johannesburg": (16, 26),
        ]

        for (identifier, expected) in zones {
            let components = try XCTUnwrap(
                TravelClockReferenceProjection.localTimeComponents(
                    at: selected, timeZoneIdentifier: identifier))
            XCTAssertEqual(components.hour, expected.0, identifier)
            XCTAssertEqual(components.day, expected.1, identifier)
            XCTAssertEqual(components.minute, 0, identifier)
        }
    }

    func testManualReferenceResetsSafelyWhenItBecomesStale() throws {
        let live = try XCTUnwrap(isoDate("2026-08-26T09:56:00Z"))
        let selected = live.addingTimeInterval(4 * 3_600 + 4 * 60)
        XCTAssertEqual(
            TravelClockReferenceProjection.effectiveDate(
                liveDate: live, selectedDate: selected), selected)
        XCTAssertEqual(
            TravelClockReferenceProjection.effectiveDate(
                liveDate: live.addingTimeInterval(26 * 3_600), selectedDate: selected),
            live.addingTimeInterval(26 * 3_600))
        XCTAssertEqual(
            TravelClockReferenceProjection.effectiveDate(
                liveDate: live, selectedDate: live.addingTimeInterval(30 * 3_600)), live)
        XCTAssertEqual(
            TravelClockReferenceProjection.effectiveDate(liveDate: live, selectedDate: nil), live)
    }

    func testClockReferenceProjectionDoesNotMutateManualPlacesOrTrips() throws {
        let mark = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            latitude: 52.52, longitude: 13.405, countryISO2: "DE",
            startDate: try XCTUnwrap(isoDate("2024-05-02T00:00:00Z")),
            note: "Important note", source: .manual)
        let trip = SavedTrip(
            stopIDs: [mark.id], title: "Berlin by train", notes: "Keep this",
            coverImageData: Data([1, 2, 3]), coverAssetCloudID: "cloud-cover")
        let markBefore = BackupService.MarkDTO(mark)
        let tripBefore = trip
        let live = try XCTUnwrap(isoDate("2026-08-26T09:56:00Z"))

        for choice in TravelClockReferenceProjection.hourChoices(after: live) {
            _ = TravelClockReferenceProjection.effectiveDate(
                liveDate: live, selectedDate: choice)
        }

        XCTAssertEqual(BackupService.MarkDTO(mark), markBefore)
        XCTAssertEqual(trip, tripBefore)
    }

    func testPortableCoverRecoveryOnlyTargetsMissingDeviceCaches() {
        let pending = SavedTrip(
            stopIDs: [UUID()], title: "Needs local cover",
            coverAssetCloudID: "cloud-pending")
        let alreadyLocal = SavedTrip(
            stopIDs: [UUID()], title: "Already restored",
            coverImageData: Data([7]), coverAssetLocalID: "local-ready",
            coverAssetCloudID: "cloud-ready")
        let noPortableReference = SavedTrip(
            stopIDs: [UUID()], title: "User chose no cover")

        let candidates = SavedTripCoverRecovery.candidates(
            from: [pending, alreadyLocal, noPortableReference])

        XCTAssertEqual(candidates, [
            .init(tripID: pending.id, cloudIdentifier: "cloud-pending")
        ])
    }

    func testPortableCoverRecoveryFillsOnlyMatchingEmptyCache() {
        let pending = SavedTrip(
            stopIDs: [UUID()], title: "Keep title", notes: "Keep notes",
            coverAssetCloudID: "cloud-original")
        let sibling = SavedTrip(
            stopIDs: [UUID()], title: "Sibling", coverImageData: Data([9]),
            coverAssetLocalID: "local-sibling", coverAssetCloudID: "cloud-sibling")
        let before = [pending, sibling]

        let recovered = SavedTripCoverRecovery.applying(
            tripID: pending.id, expectedCloudIdentifier: "cloud-original",
            localIdentifier: "local-new", imageData: Data([1, 2, 3]), to: before)

        let restored = recovered.first { $0.id == pending.id }
        XCTAssertEqual(restored?.coverImageData, Data([1, 2, 3]))
        XCTAssertEqual(restored?.coverAssetLocalID, "local-new")
        XCTAssertEqual(restored?.title, pending.title)
        XCTAssertEqual(restored?.notes, pending.notes)
        XCTAssertEqual(restored?.updatedAt, pending.updatedAt,
                       "rebuilding a device cache is not a user edit")
        XCTAssertEqual(recovered.first { $0.id == sibling.id }, sibling)
    }

    func testPortableCoverRecoveryFailsClosedAfterConcurrentUserChange() {
        var userEdited = SavedTrip(
            stopIDs: [UUID()], title: "Edited while resolving",
            coverAssetCloudID: "cloud-old")
        userEdited.coverAssetCloudID = "cloud-new"
        userEdited.coverImageData = Data([8, 8])
        userEdited.coverAssetLocalID = "local-user-choice"
        let before = [userEdited]

        let recovered = SavedTripCoverRecovery.applying(
            tripID: userEdited.id, expectedCloudIdentifier: "cloud-old",
            localIdentifier: "local-stale", imageData: Data([1]), to: before)

        XCTAssertEqual(recovered, before,
                       "a late Photos result must never overwrite the user's newer cover")
    }

    func testCrossDeviceMergeFillsAnEmptyIPadCoverWithoutChangingTripData() {
        let stopIDs = [UUID(), UUID()]
        let local = SavedTrip(
            id: UUID(), stopIDs: stopIDs, title: "Alps", notes: "Manual notes",
            startDate: Date(timeIntervalSince1970: 100),
            endDate: Date(timeIntervalSince1970: 200),
            coverImageData: nil, coverAssetCloudID: nil,
            excludedStopIDs: [stopIDs[1]],
            createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 100))
        var incoming = local
        incoming.coverImageData = Data([1, 2, 3, 4])
        incoming.coverPosition = TripCoverPosition(focalX: 0.3, focalY: 0.7, zoom: 1.4)
        incoming.updatedAt = Date(timeIntervalSince1970: 200)

        let merged = SavedTripSyncMerge.resolving(
            incoming: .init(trip: incoming, coverIsPresent: true), local: local)

        XCTAssertEqual(merged.coverImageData, incoming.coverImageData)
        XCTAssertEqual(merged.coverPosition, incoming.coverPosition)
        XCTAssertEqual(merged.stopIDs, stopIDs)
        XCTAssertEqual(merged.title, local.title)
        XCTAssertEqual(merged.notes, local.notes)
        XCTAssertEqual(merged.startDate, local.startDate)
        XCTAssertEqual(merged.endDate, local.endDate)
        XCTAssertEqual(merged.excludedStopIDs, local.excludedStopIDs)
    }

    func testCrossDeviceMergeKeepsHigherQualityLocalCacheForSameCloudPhoto() {
        let localCover = Data(repeating: 7, count: 2_048)
        let fallback = Data(repeating: 3, count: 128)
        let local = SavedTrip(
            id: UUID(), stopIDs: [UUID()], title: "Local", coverImageData: localCover,
            coverAssetLocalID: "ipad-local", coverAssetCloudID: "same-cloud",
            updatedAt: Date(timeIntervalSince1970: 100))
        var incoming = local
        incoming.title = "Synced title"
        incoming.coverImageData = fallback
        incoming.coverAssetLocalID = nil
        incoming.updatedAt = Date(timeIntervalSince1970: 200)

        let merged = SavedTripSyncMerge.resolving(
            incoming: .init(trip: incoming, coverIsPresent: true), local: local)

        XCTAssertEqual(merged.title, "Synced title")
        XCTAssertEqual(merged.coverImageData, localCover)
        XCTAssertEqual(merged.coverAssetLocalID, "ipad-local")
    }

    func testSourceDeviceSyncEchoKeepsHigherQualityLocalCacheWithoutACloudIdentifier() {
        let revision = Date(timeIntervalSince1970: 200)
        let localCover = Data(repeating: 7, count: 2_048)
        let local = SavedTrip(
            id: UUID(), stopIDs: [UUID()], title: "Source device",
            coverImageData: localCover, coverAssetLocalID: "source-local",
            coverAssetCloudID: nil, updatedAt: revision)
        var echo = local
        echo.coverImageData = Data(repeating: 3, count: 128)
        echo.coverAssetLocalID = nil

        let merged = SavedTripSyncMerge.resolving(
            incoming: .init(trip: echo, coverIsPresent: true), local: local)

        XCTAssertEqual(merged.coverImageData, localCover)
        XCTAssertEqual(merged.coverAssetLocalID, "source-local")

        var newerEdit = echo
        newerEdit.coverImageData = Data([9, 9, 9])
        newerEdit.updatedAt = revision.addingTimeInterval(1)
        let newerMerged = SavedTripSyncMerge.resolving(
            incoming: .init(trip: newerEdit, coverIsPresent: true), local: local)
        XCTAssertEqual(newerMerged.coverImageData, newerEdit.coverImageData)
        XCTAssertNil(newerMerged.coverAssetLocalID)
    }

    func testCrossDeviceCoverRemovalDoesNotResurrectOldDeviceCache() {
        let local = SavedTrip(
            id: UUID(), stopIDs: [UUID()], coverImageData: Data([9]),
            coverAssetLocalID: "old-local", coverAssetCloudID: nil,
            updatedAt: Date(timeIntervalSince1970: 100))
        var incoming = local
        incoming.coverImageData = nil
        incoming.coverAssetLocalID = nil
        incoming.updatedAt = Date(timeIntervalSince1970: 200)

        let merged = SavedTripSyncMerge.resolving(
            incoming: .init(trip: incoming, coverIsPresent: false), local: local)

        XCTAssertNil(merged.coverImageData)
        XCTAssertNil(merged.coverAssetLocalID)
        XCTAssertNil(merged.coverAssetCloudID)
    }

    func testLegacyCoverMergeNeverClearsAnExistingDeviceCache() {
        let local = SavedTrip(
            id: UUID(), stopIDs: [UUID()], coverImageData: Data([8]),
            coverAssetLocalID: "local", coverAssetCloudID: nil,
            updatedAt: Date(timeIntervalSince1970: 100))
        var legacyIncoming = local
        legacyIncoming.coverImageData = nil
        legacyIncoming.coverAssetLocalID = nil
        legacyIncoming.updatedAt = Date(timeIntervalSince1970: 200)

        let merged = SavedTripSyncMerge.resolving(
            incoming: .init(trip: legacyIncoming, coverIsPresent: nil), local: local)

        XCTAssertEqual(merged.coverImageData, local.coverImageData)
        XCTAssertEqual(merged.coverAssetLocalID, local.coverAssetLocalID)
    }

    func testPresentButUnportableCoverNeverClearsAnExistingDeviceCache() {
        let local = SavedTrip(
            id: UUID(), stopIDs: [UUID()], coverImageData: Data([8, 7, 6]),
            coverAssetLocalID: "ipad-cache", coverAssetCloudID: nil,
            updatedAt: Date(timeIntervalSince1970: 100))
        var incoming = local
        incoming.coverImageData = nil
        incoming.coverAssetLocalID = nil
        incoming.updatedAt = Date(timeIntervalSince1970: 200)

        let merged = SavedTripSyncMerge.resolving(
            incoming: .init(trip: incoming, coverIsPresent: true), local: local)

        XCTAssertEqual(merged.coverImageData, local.coverImageData)
        XCTAssertEqual(merged.coverAssetLocalID, local.coverAssetLocalID)
        XCTAssertNil(merged.coverRemovedAt)
    }

    func testCoverRemovalTombstonePreventsBackupAndDuplicateResurrection() {
        let id = UUID()
        let stop = UUID()
        let oldCover = SavedTrip(
            id: id, stopIDs: [stop], title: "Keep writing", coverImageData: Data([4, 5]),
            coverAssetLocalID: "old-local", coverAssetCloudID: "old-cloud",
            updatedAt: Date(timeIntervalSince1970: 100))
        let removed = SavedTrip(
            id: id, stopIDs: [stop], title: "Keep writing", coverRemovedAt: Date(timeIntervalSince1970: 200),
            updatedAt: Date(timeIntervalSince1970: 200))

        let backupMerge = SavedTripStore.mergingBackup([oldCover], into: [removed])
        let duplicateMerge = SavedTripStore.coalescingDuplicateIDs([oldCover, removed])

        for result in [backupMerge, duplicateMerge] {
            XCTAssertEqual(result.count, 1)
            XCTAssertNil(result[0].coverImageData)
            XCTAssertNil(result[0].coverAssetLocalID)
            XCTAssertNil(result[0].coverAssetCloudID)
            XCTAssertEqual(result[0].coverRemovedAt, removed.coverRemovedAt)
            XCTAssertEqual(result[0].title, "Keep writing")
            XCTAssertEqual(result[0].stopIDs, [stop])
        }
    }

    func testCoverFallbackProjectionIsBoundedAndDoesNotMutateSourceBytes() {
        let source = Data(repeating: 0xA5, count: SavedTripCoverSync.maximumBytes + 1)
        let before = source

        let fallback = SavedTripCoverSync.fallback(from: source)

        XCTAssertNil(fallback, "invalid oversized image bytes must fail closed")
        XCTAssertEqual(source, before)
    }

    func testOversizedJPEGGetsAUsableBoundedCrossDeviceFallback() throws {
        let width = 1_024, height = 768
        var pixels = Data(count: width * height * 4)
        pixels.withUnsafeMutableBytes { rawBuffer in
            guard let bytes = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            var state: UInt32 = 0x1234_5678
            for offset in stride(from: 0, to: width * height * 4, by: 4) {
                state = state &* 1_664_525 &+ 1_013_904_223
                bytes[offset] = UInt8(truncatingIfNeeded: state)
                bytes[offset + 1] = UInt8(truncatingIfNeeded: state >> 8)
                bytes[offset + 2] = UInt8(truncatingIfNeeded: state >> 16)
                bytes[offset + 3] = 255
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo, provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent))
        let source = try XCTUnwrap(UIImage(cgImage: image).jpegData(compressionQuality: 1))
        XCTAssertGreaterThan(source.count, SavedTripCoverSync.maximumBytes)

        let fallback = try XCTUnwrap(SavedTripCoverSync.fallback(from: source))

        XCTAssertLessThanOrEqual(fallback.count, SavedTripCoverSync.maximumBytes)
        XCTAssertNotNil(UIImage(data: fallback))
        XCTAssertEqual(source.count, UIImage(cgImage: image).jpegData(compressionQuality: 1)?.count)
    }

    func testLegacyWidgetStyleKeepsColorsAndDefaultsInteractiveTimeControlsOn() throws {
        let data = Data(#"""
        {
          "backgroundTop":"010203FF","backgroundBottom":"040506FF",
          "unvisitedLand":"AABBCCFF","accent":"112233FF","text":"FFFFFFFF",
          "layout":"details","showsRegionalDetail":false,"showsProgressBadge":false
        }
        """#.utf8)

        let style = try JSONDecoder().decode(WidgetStylePreference.self, from: data)

        XCTAssertEqual(style.backgroundTop, "010203FF")
        XCTAssertEqual(style.unvisitedLand, "AABBCCFF")
        XCTAssertEqual(style.layout, .details)
        XCTAssertFalse(style.showsProgressBadge)
        XCTAssertTrue(style.showsTimeControls)
    }

    func testClockProjectionAndCoverPlanningStayBoundedAtLargeScale() {
        guard BenchTiers.includes(.stress) else { return }
        let base = Date(timeIntervalSince1970: 1_788_000_000)
        let trips = (0..<50_000).map { index in
            SavedTrip(
                stopIDs: [UUID()], title: "Trip \(index)",
                coverImageData: index.isMultiple(of: 3) ? nil : Data([1]),
                coverAssetCloudID: "cloud-\(index)")
        }
        var checksum = 0
        let clockResult = Bench.measure(
            "worldClock.referenceProjection@stress", op: "worldClock.referenceProjection",
            tier: .stress, iterations: 10, batch: 1
        ) {
            checksum = 0
            for offset in 0..<10_000 {
                let live = base.addingTimeInterval(Double(offset * 60))
                checksum += TravelClockReferenceProjection.hourChoices(after: live).count
            }
        }
        var candidateCount = 0
        let coverResult = Bench.measure(
            "trips.portableCoverRecoveryPlan@stress", op: "trips.portableCoverRecoveryPlan",
            tier: .stress, iterations: 5, batch: 1
        ) {
            candidateCount = SavedTripCoverRecovery.candidates(from: trips).count
        }

        XCTAssertEqual(checksum, 70_000)
        XCTAssertEqual(candidateCount, 16_667)
        XCTAssertLessThan(clockResult.p95, 600)
        XCTAssertLessThan(coverResult.p95, 150)
    }

    func testCoverSyncProjectionStaysBoundedAtLargeScale() {
        guard BenchTiers.includes(.stress) else { return }
        let cover = Data(repeating: 0x7F, count: 32_000)
        let trips = (0..<10_000).map { index in
            SavedTrip(
                stopIDs: [UUID()], title: "Trip \(index)", coverImageData: cover,
                coverAssetCloudID: index.isMultiple(of: 2) ? nil : "cloud-\(index)")
        }
        let before = trips
        var byteCount = 0
        let result = Bench.measure(
            "trips.coverSyncProjection@stress", op: "trips.coverSyncProjection",
            tier: .stress, iterations: 5, batch: 1
        ) {
            byteCount = trips.reduce(into: 0) { total, trip in
                total += SyncedTripPayload(trip).syncCandidate.trip.coverImageData?.count ?? 0
            }
        }

        XCTAssertEqual(byteCount, 320_000_000)
        XCTAssertEqual(trips, before, "sync projection must be read-only over user trip data")
        XCTAssertLessThan(result.p95, 800)
    }

    private func isoDate(_ value: String) -> Date? {
        ISO8601DateFormatter().date(from: value)
    }
}
