//
//  MarksMutationBench.swift
//  MapsakeBenchTests
//
//  MarkController benchmarks: side-effect-free duplicate projection and the toggle tap path
//  (unmark / re-mark a country with its ancestor cascade, each leg paying a save + reload).
//

import SwiftData
import XCTest
@testable import Mapsake

final class MarksMutationBench: XCTestCase {

    func testManualPlaceReannounceOnlyTouchesManualRecords() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let original = Date(timeIntervalSince1970: 1_700_000_000)
        let manual = PlaceMark(status: .visited, kind: .city, gazetteerID: "manual",
                               name: "Manual", source: .manual, updatedAt: original)
        let photo = PlaceMark(status: .visited, kind: .city, gazetteerID: "photo",
                              name: "Photo", source: .photo, updatedAt: original)
        context.insert(manual)
        context.insert(photo)
        try context.save()

        XCTAssertEqual(ICloudSyncRepair.reannounceManualPlaces(in: [manual, photo]), 1)
        XCTAssertEqual(manual.updatedAt.timeIntervalSince(original), 0.001, accuracy: 0.000_001)
        XCTAssertEqual(photo.updatedAt, original)
    }

    func testTargetedICloudRepairTouchesOnlyVerifiedMissingAddedRows() throws {
        let original = Date(timeIntervalSince1970: 1_700_000_000)
        let missingManual = PlaceMark(
            status: .visited, kind: .city, name: "Missing manual",
            note: "Never change this", source: .manual, updatedAt: original)
        let missingImport = PlaceMark(
            status: .visited, kind: .city, name: "Missing import",
            presenceDays: [original], source: .imported, updatedAt: original)
        let syncedManual = PlaceMark(
            status: .visited, kind: .city, name: "Already synced",
            source: .manual, updatedAt: original)
        let missingPhoto = PlaceMark(
            status: .visited, kind: .city, name: "Local photo",
            source: .photo, updatedAt: original)

        let count = ICloudSyncRepair.reannounceMissingAddedPlaces(
            in: [missingManual, missingImport, syncedManual, missingPhoto],
            missingIDs: [missingManual.id, missingImport.id, missingPhoto.id])

        XCTAssertEqual(count, 2)
        XCTAssertEqual(missingManual.updatedAt.timeIntervalSince(original), 0.001, accuracy: 0.000_001)
        XCTAssertEqual(missingImport.updatedAt.timeIntervalSince(original), 0.001, accuracy: 0.000_001)
        XCTAssertEqual(syncedManual.updatedAt, original)
        XCTAssertEqual(missingPhoto.updatedAt, original)
        XCTAssertEqual(missingManual.note, "Never change this")
        XCTAssertEqual(missingImport.presenceDays, [original])
    }

    /// Cross-device dedupe over a store with planted duplicates: 120 of 800 marks share a
    /// (kind, gazetteerID, status) identity under a different UUID (the two-devices-synced
    /// shape). Projection chooses one representative without rewriting either stored row, so each
    /// iteration seeds a fresh duplicated batch and explicitly clears every seeded row afterward.
    func test_dedupe_seeded() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext

        let baseCount = 680
        let dupCount = 120
        let day: TimeInterval = 86_400
        // Deterministic UUIDs so the smallest-UUID survivor choice is identical run to run.
        func uuid(_ n: Int) -> UUID {
            UUID(uuidString: String(format: "00000000-0000-4000-8000-%012llX", Int64(n)))!
        }

        var survivors: [PlaceMark] = []
        // Keep the historical id so coverage comparisons remain continuous; suiteVersion marks
        // the changed measurement semantics (this is now projection, never destructive dedupe).
        Bench.measure("marks.dedupe.seeded@\(tier.rawValue)", tier: tier,
                      iterations: 5, warmup: 1) {
            var all: [PlaceMark] = []
            all.reserveCapacity(baseCount + dupCount)
            for i in 0..<(baseCount + dupCount) {
                let base = i % baseCount   // the last 120 reuse the first 120 identities
                let a = BenchFixtures.anchors[base % BenchFixtures.anchors.count]
                let mark = PlaceMark(
                    id: uuid(i + 1),
                    status: .visited,
                    kind: .city,
                    gazetteerID: "bench-dupe-\(base)",
                    name: "Dupe City \(base)",
                    countryISO2: a.iso2,
                    regionCode: a.region,
                    startDate: BenchFixtures.baseDate.addingTimeInterval(-Double(i % 200) * day),
                    presenceDays: [BenchFixtures.baseDate.addingTimeInterval(-Double(i % 50) * day)],
                    photoCount: (i * 3) % 60,
                    source: .imported)
                context.insert(mark)
                all.append(mark)
            }
            survivors = MarkController.deduplicate(all, context: context)
            // Projection is deliberately non-mutating. Clear every seeded row explicitly so each
            // pass sees the same world and the benchmark itself does not leak duplicates.
            for mark in all { context.delete(mark) }
            context.saveLogging("bench duplicate projection cleanup")
        }
        XCTAssertEqual(survivors.count, baseCount, "projection should collapse every planted duplicate")
    }

    /// The tap path: toggle a country off then back on. Each leg deletes / inserts the mark
    /// (re-marking cascades to the continent ancestor) and pays a save + reload, so one
    /// iteration is two full mutation round-trips. France starts marked in the seeded world;
    /// toggling twice returns membership to its starting state every iteration (the warmup
    /// absorbs the one-time continent ancestor insert). No op of its own: the body spans two
    /// toggles, each containing a "marks.reload".
    func test_toggleCascade() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        let world = BenchWorld.seededMarks(tier: tier)
        let france = try XCTUnwrap(
            GazetteerService.shared.search("France").first(where: { $0.kind == .country }),
            "gazetteer should find the country France")
        XCTAssertTrue(world.marks.isMarked(france, .visited), "fixture should seed France as visited")

        Bench.measure("marks.toggleCascade@\(tier.rawValue)", tier: tier,
                      iterations: 10, warmup: 1) {
            world.marks.toggle(france, .visited)   // unmark
            world.marks.toggle(france, .visited)   // re-mark (+ ancestor cascade)
        }
        XCTAssertTrue(world.marks.isMarked(france, .visited), "world should end where it started")
        XCTAssertTrue(world.marks.countryCodes(status: .visited).contains("FR"))
    }
}
