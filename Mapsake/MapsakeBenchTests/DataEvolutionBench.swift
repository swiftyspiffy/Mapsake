//
//  DataEvolutionBench.swift
//  MapsakeBenchTests
//
//  Release-blocking compatibility and mutation coverage. Every measured operation is bracketed by
//  a canonical snapshot; undeclared changes to any SwiftData user table fail the lane.
//

import Foundation
import CoreLocation
import CloudKit
import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class DataEvolutionBench: XCTestCase {
    /// Draw commits may add privacy receipts only for the rows whose data they changed.
    /// Existing unverified rows must remain unverified after a date edit.
    private func declareDrawOriginReceipts(
        _ contract: inout UserDataMutationContract, before: UserDataSnapshot,
        after: UserDataSnapshot, context: ModelContext
    ) throws {
        let delta = UserDataMutationDiff.between(before, after)
        let changed = (delta.inserted["PlaceMark"] ?? []).union(delta.updatedFields["PlaceMark"]?.keys.map { $0 } ?? [])
        let originalIDs = Set((before.tables["PlaceMark"] ?? []).map(\.id))
        let originalConfigIDs = Set((before.tables["SyncedConfigurationRecord"] ?? []).map(\.id))
        let configs = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>()).filter {
            !originalConfigIDs.contains($0.id.uuidString)
        }
        var expectedKeys = Set<String>()
        for mark in try context.fetch(FetchDescriptor<PlaceMark>()) where changed.contains(mark.id.uuidString) {
            if originalIDs.contains(mark.id.uuidString) {
                XCTAssertFalse(try RemoteAIProvenance.load(context: context).allows(mark))
                continue
            }
            let key = RemoteAIProvenance.markKey(mark.id)
            expectedKeys.insert(key)
            let record = try XCTUnwrap(configs.first { $0.key == key })
            let value = try JSONDecoder().decode(RemoteAIProvenance.Receipt.self, from: XCTUnwrap(record.payload))
            XCTAssertEqual(value.origin, .independent)
            XCTAssertEqual(value.fingerprint, RemoteAIProvenance.fingerprint(BackupService.MarkDTO(mark)))
        }
        XCTAssertEqual(Set(configs.map(\.key)), expectedKeys)
        XCTAssertEqual(configs.count, expectedKeys.count)
        contract.inserted["SyncedConfigurationRecord"] = Set(configs.map { $0.id.uuidString })
    }

    func test_visitInstanceSelectionIsFastExactAndReadOnly() throws {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let container = BenchFixtures.makeInMemoryContainer()
            BenchWorld.retain(container)
            let context = container.mainContext
            let profile = BenchFixtures.seed(into: context, tier: tier, dataProfile: .manualOnly)
            let place = try XCTUnwrap(GazetteerService.shared.cityNamed("Vienna", inCountry: "AT"))
            let first = PlaceMark(
                status: .visited, kind: place.kind, gazetteerID: place.rawID, name: place.name,
                countryISO2: place.countryISO2, regionCode: place.regionCode,
                startDate: Date(timeIntervalSince1970: 1_681_862_400), source: .manual
            )
            let second = PlaceMark(
                status: .visited, kind: place.kind, gazetteerID: place.rawID, name: place.name,
                countryISO2: place.countryISO2, regionCode: place.regionCode,
                startDate: Date(timeIntervalSince1970: 1_774_483_200), source: .manual
            )
            for mark in [first, second] { mark.profile = profile; context.insert(mark) }
            try context.save()
            let marks = MarkController()
            marks.configure(context: context, profile: profile)
            BenchWorld.retain(marks)
            let before = try UserDataSnapshot.capture(context)
            var selected: PlaceMark?

            Bench.measure(
                "dataIntegrity.visitInstanceSelection@\(tier.rawValue)",
                op: "marks.selectVisit", tier: tier,
                iterations: tier == .stress ? 4 : 10, batch: 1_000
            ) {
                selected = marks.mark(for: place, status: .visited, preferredID: second.id)
            }

            XCTAssertEqual(selected?.id, second.id)
            assertUserDataMutation(
                from: before, to: try UserDataSnapshot.capture(context)
            )
        }
    }

    func test_legacyPlaceAliasResolutionCache() {
        guard BenchTiers.includes(.small) else { return }
        let aliases = [
            PlaceMark(status: .visited, kind: .city, name: "Belgrad",
                      countryISO2: "RS", source: .imported),
            PlaceMark(status: .visited, kind: .city, name: "Thessaloniki",
                      countryISO2: "GR", source: .imported),
            PlaceMark(status: .visited, kind: .region, name: "Zentralmakedonien",
                      countryISO2: "GR", source: .imported),
            PlaceMark(status: .visited, kind: .region, name: "Zagreb",
                      countryISO2: "HR", source: .imported),
        ]
        var resolved = 0
        Bench.measure(
            "dataEvolution.legacyPlaceResolution@small",
            op: "canonicalPlace.legacyAlias", tier: .small, iterations: 7, warmup: 1
        ) {
            resolved = 0
            for _ in 0..<250 {
                resolved += aliases.compactMap(CanonicalPlaceResolver.place(for:)).count
            }
        }
        XCTAssertEqual(resolved, 1_000)
    }

    func test_duplicateRepairMergesOnlyCompatibleRowsAndPreservesManualMetadata() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Repair")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            countryISO2: "FR", startDate: date, endDate: date, note: "Family visit",
            presenceDays: [date], source: .manual
        )
        let restoredManualCopy = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            latitude: 48.8566, longitude: 2.3522, countryISO2: "FR",
            startDate: date, endDate: date, presenceDays: [date.addingTimeInterval(3_600)],
            photoCount: 12, source: .manual
        )
        for mark in [manual, restoredManualCopy] { mark.profile = profile; context.insert(mark) }
        context.insert(profile); try context.save()

        let preview = DuplicatePlaceRepair.preview([manual, restoredManualCopy])
        XCTAssertEqual(preview.groups.count, 1)
        XCTAssertEqual(preview.rowsRemoved, 1)
        XCTAssertEqual(preview.skippedConflicts, 0)
        XCTAssertEqual(try DuplicatePlaceRepair.apply(preview, context: context), 1)
        let remaining = try XCTUnwrap(context.fetch(FetchDescriptor<PlaceMark>()).first)
        XCTAssertEqual(remaining.id, manual.id)
        XCTAssertEqual(remaining.note, "Family visit")
        XCTAssertEqual(remaining.photoCount, 12)
        XCTAssertEqual(Set(remaining.presenceDays).count, 2)
        XCTAssertEqual(remaining.latitude, 48.8566)
    }

    func test_duplicateRepairProtectsConflictingNotesAndSeparateDatedVisits() throws {
        let first = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            startDate: Date(timeIntervalSince1970: 100), note: "First", source: .manual)
        let otherDate = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            startDate: Date(timeIntervalSince1970: 200), note: "First", source: .imported)
        let otherNote = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "FR.11", name: "Île-de-France",
            note: "One", source: .manual)
        let conflictingNote = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "FR.11", name: "Île-de-France",
            note: "Two", source: .manual)

        let preview = DuplicatePlaceRepair.preview([first, otherDate, otherNote, conflictingNote])
        XCTAssertTrue(preview.groups.isEmpty)
        XCTAssertEqual(preview.skippedConflicts, 1)
    }

    func test_duplicateRepairPairsTranslatedCopiesByVisitWithoutCombiningRepeatVisits() throws {
        let firstDate = Date(timeIntervalSince1970: 1_700_000_000)
        let secondDate = Date(timeIntervalSince1970: 1_800_000_000)
        func visit(_ name: String, date: Date) -> PlaceMark {
            PlaceMark(
                status: .visited, kind: .city, gazetteerID: "792680", name: name,
                countryISO2: "RS", regionCode: "RS.00", startDate: date, endDate: date,
                note: "car", source: .imported
            )
        }
        let marks = [
            visit("Belgrad", date: firstDate), visit("Belgrade", date: firstDate),
            visit("Belgrad", date: secondDate), visit("Belgrade", date: secondDate),
        ]

        let preview = DuplicatePlaceRepair.preview(marks)

        XCTAssertEqual(preview.groups.count, 2)
        XCTAssertEqual(preview.rowsRemoved, 2)
        XCTAssertEqual(preview.skippedConflicts, 0)
        XCTAssertEqual(Set(preview.groups.map(\.rowCount)), [2])
    }

    func test_duplicateRepairPlansCompatibleSavedTripReferencesForAtomicRepointing() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let german = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "792680", name: "Belgrad",
            countryISO2: "RS", startDate: date, endDate: date, source: .imported
        )
        let english = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "792680", name: "Belgrade",
            countryISO2: "RS", startDate: date, endDate: date, source: .imported
        )
        let oneReferenced = SavedTrip(stopIDs: [english.id], title: "Keep this trip")

        let safe = DuplicatePlaceRepair.preview(
            [german, english], savedTrips: [oneReferenced]
        )
        XCTAssertEqual(safe.groups.count, 1)
        XCTAssertEqual(safe.groups[0].survivorID, english.id)

        let bothReferenced = DuplicatePlaceRepair.preview(
            [german, english],
            savedTrips: [oneReferenced, SavedTrip(stopIDs: [german.id], title: "Also keep")]
        )
        XCTAssertEqual(bothReferenced.groups.count, 1)
        XCTAssertEqual(bothReferenced.rowsRemoved, 1)
        XCTAssertTrue([german.id, english.id].contains(bothReferenced.groups[0].survivorID))
        XCTAssertEqual(bothReferenced.skippedConflicts, 0)
    }

    func test_duplicateRepairRefusesAStalePreviewWithoutRollingBackTheUsersEdit() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let first = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            note: "Original", source: .manual)
        let duplicate = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            note: "Original", source: .manual)
        context.insert(first)
        context.insert(duplicate)
        try context.save()

        let preview = DuplicatePlaceRepair.preview([first, duplicate])
        first.note = "Edited after review"

        XCTAssertThrowsError(try DuplicatePlaceRepair.apply(preview, context: context))
        XCTAssertEqual(first.note, "Edited after review")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlaceMark>()), 2)
    }

    func test_duplicateRepairSafetyBackupVerifiesEveryPlaceField() throws {
        let mark = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            latitude: 48.8566, longitude: 2.3522, countryISO2: "FR",
            startDate: Date(timeIntervalSince1970: 100),
            endDate: Date(timeIntervalSince1970: 200), note: "Important manual note",
            presenceDays: [Date(timeIntervalSince1970: 150)], photoCount: 12, source: .manual,
            createdAt: Date(timeIntervalSince1970: 50),
            updatedAt: Date(timeIntervalSince1970: 250)
        )
        mark.dayCountOverride = 7
        let data = BackupService.exportJSON(
            marks: [mark], profileName: "Safety", profile: nil, settings: nil
        )
        XCTAssertTrue(BackupService.verifiesJSONBackup(data, marks: [mark]))

        let originalNote = mark.note
        mark.note = "Changed after export"
        XCTAssertFalse(BackupService.verifiesJSONBackup(data, marks: [mark]))
        mark.note = originalNote
        mark.latitude = 0
        XCTAssertFalse(BackupService.verifiesJSONBackup(data, marks: [mark]))
    }

    func testLegacyImportedRegionHighlightsWithoutRewritingAndReviewsManualDuplicate() throws {
        let canonical = try XCTUnwrap(GazetteerService.shared.region(code: "GR.ESYE12"))
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let imported = PlaceMark(
            status: .visited, kind: .region, name: "Zentralmakedonien",
            countryISO2: "GR", source: .imported)
        context.insert(imported)
        try context.save()
        let before = try UserDataSnapshot.capture(context)

        let controller = MarkController()
        controller.configure(context: context, profile: nil)
        BenchWorld.retain(controller)

        XCTAssertTrue(controller.isMarked(canonical, .visited))
        XCTAssertTrue(controller.regionCodes(status: .visited).contains(canonical.rawID))
        XCTAssertEqual(controller.mark(for: canonical, status: .visited)?.id, imported.id)
        XCTAssertNil(imported.gazetteerID, "read-time compatibility must not rewrite an old row")
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))

        let range = MarkDateRange(
            start: Date(timeIntervalSince1970: 1_000),
            end: Date(timeIntervalSince1970: 2_000)
        )
        try controller.ensureMarkedAtomically(all: [canonical], .visited, dateRange: range)
        let saved = try context.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertEqual(
            saved.filter { CanonicalPlaceResolver.place(for: $0)?.rawID == canonical.rawID }.count,
            1,
            "reviewing the canonical region must update the imported row, not add a copy"
        )
        XCTAssertEqual(imported.startDate, range.start)
        XCTAssertEqual(imported.endDate, range.end)

        let manual = PlaceMark(
            status: .visited, kind: .region, gazetteerID: canonical.rawID,
            name: canonical.name, latitude: canonical.latitude, longitude: canonical.longitude,
            countryISO2: canonical.countryISO2, regionCode: canonical.regionCode,
            startDate: range.start, endDate: range.end, source: .manual)
        context.insert(manual)
        try context.save()
        let preview = DuplicatePlaceRepair.preview([imported, manual])
        XCTAssertEqual(preview.groups.count, 0)
        XCTAssertEqual(preview.rowsRemoved, 0)
        XCTAssertEqual(preview.protectedCrossSourceGroups, 1)
    }

    func test_noOpReloadPreservesEveryUserDataTable() throws {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            let context = world.container.mainContext
            let before = try UserDataSnapshot.capture(context)
            Bench.measure(
                "dataIntegrity.noOpReload@\(tier.rawValue)",
                op: "marks.reload", tier: tier,
                iterations: tier == .stress ? 3 : 10,
                warmup: 1
            ) {
                world.marks.reload()
            }
            let after = try UserDataSnapshot.capture(context)
            assertUserDataMutation(from: before, to: after)
        }
    }

    func test_snapshotCoverageScalesToLargeLibraries() throws {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let context = BenchWorld.seededMarks(tier: tier).container.mainContext
            let expected = try UserDataSnapshot.capture(context)
            var captured = expected
            try Bench.measure(
                "dataIntegrity.snapshot@\(tier.rawValue)",
                tier: tier, iterations: tier == .stress ? 3 : 7, warmup: 1
            ) {
                captured = try UserDataSnapshot.capture(context)
            }
            assertUserDataMutation(from: expected, to: captured)
        }
    }

    func test_backupCompatibilityPlanningIsIdempotentAndReadOnly() throws {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            let context = world.container.mainContext
            let incoming = world.marks.marks.map(BackupService.MarkDTO.init)
            let before = try UserDataSnapshot.capture(context)
            var plan = BackupService.mergePlan([], existing: [])
            Bench.measure(
                "dataEvolution.backupMergePlan@\(tier.rawValue)",
                op: "backup.mergePlan", tier: tier,
                iterations: tier == .stress ? 3 : 7, warmup: 1
            ) {
                plan = BackupService.mergePlan(incoming, existing: world.marks.marks)
            }
            XCTAssertEqual(plan.summary.unchanged, incoming.count)
            XCTAssertEqual(plan.summary.changed, 0)
            let after = try UserDataSnapshot.capture(context)
            assertUserDataMutation(from: before, to: after)
        }
    }

    func test_reloadAndDuplicateProjectionNeverRewriteManualMetadata() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Integrity fixture")
        let first = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            note: "My first visit", presenceDays: [Date(timeIntervalSince1970: 100)],
            source: .manual, createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 20))
        first.dayCountOverride = 9
        let second = PlaceMark(
            id: first.id,
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            note: "A separate journal entry", presenceDays: [Date(timeIntervalSince1970: 200)],
            source: .manual, createdAt: Date(timeIntervalSince1970: 30),
            updatedAt: Date(timeIntervalSince1970: 40))
        first.profile = profile
        second.profile = profile
        context.insert(profile)
        context.insert(first)
        context.insert(second)
        try context.save()

        let marks = MarkController()
        marks.configure(context: context, profile: profile)
        BenchWorld.retain(marks)
        let before = try UserDataSnapshot.capture(context)
        marks.reload(deduplicating: true)
        let projection = MarkController.deduplicate(marks.marks, context: context)
        let after = try UserDataSnapshot.capture(context)

        XCTAssertEqual(marks.marks.count, 2)
        XCTAssertEqual(projection.count, 1)
        assertUserDataMutation(from: before, to: after)
    }

    func test_exactRegionDeleteCannotDeleteItsCityOrCountry() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Integrity fixture")
        let country = PlaceMark(status: .visited, kind: .country, gazetteerID: "VA",
                                name: "Vatican City", countryISO2: "VA")
        let region = PlaceMark(status: .visited, kind: .region, gazetteerID: "VA.01",
                               name: "Vatican", countryISO2: "VA", regionCode: "VA.01")
        let city = PlaceMark(status: .visited, kind: .city, gazetteerID: "3164670",
                             name: "Vatican City", countryISO2: "VA", regionCode: "VA.01")
        for mark in [country, region, city] { mark.profile = profile; context.insert(mark) }
        context.insert(profile)
        try context.save()
        let marks = MarkController()
        marks.configure(context: context, profile: profile)
        BenchWorld.retain(marks)

        let before = try UserDataSnapshot.capture(context)
        marks.delete(region)
        let after = try UserDataSnapshot.capture(context)
        var contract = UserDataMutationContract()
        contract.deleted["PlaceMark"] = [region.id.uuidString]
        assertUserDataMutation(from: before, to: after, contract: contract)
        let remainingIDs = Set(marks.marks.map(\.id))
        let expectedIDs: Set<UUID> = [country.id, city.id]
        XCTAssertEqual(remainingIDs, expectedIDs)
    }

    func test_atomicDrawCommitOnlyInsertsReviewedPlaces() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Integrity fixture")
        let existing = PlaceMark(
            status: .visited, kind: .custom, gazetteerID: "kept", name: "Keep me",
            note: "User-authored note", source: .manual)
        existing.dayCountOverride = 12
        existing.profile = profile
        context.insert(profile)
        context.insert(existing)
        try context.save()
        let marks = MarkController()
        marks.configure(context: context, profile: profile)
        BenchWorld.retain(marks)
        let selected = [
            GazetteerPlace(rawID: "draw-one", kind: .custom, name: "Draw one", subtitle: "",
                           countryISO2: nil, regionCode: nil, continentCode: nil,
                           latitude: 1, longitude: 2),
            GazetteerPlace(rawID: "draw-two", kind: .custom, name: "Draw two", subtitle: "",
                           countryISO2: nil, regionCode: nil, continentCode: nil,
                           latitude: 3, longitude: 4)
        ]

        let before = try UserDataSnapshot.capture(context)
        try marks.ensureMarkedAtomically(all: selected, .visited)
        let after = try UserDataSnapshot.capture(context)
        var contract = UserDataMutationContract()
        contract.allowAnyInsertionIn = ["PlaceMark"]
        try declareDrawOriginReceipts(&contract, before: before, after: after, context: context)
        assertUserDataMutation(from: before, to: after, contract: contract)
        XCTAssertEqual(marks.marks.count, 3)
        XCTAssertEqual(existing.note, "User-authored note")
        XCTAssertEqual(existing.dayCountOverride, 12)
    }

    func test_atomicDrawDatesPreserveExistingRecordsAndNeverDateImplicitAncestors() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Draw date safety fixture")
        let paris = try XCTUnwrap(GazetteerService.shared.cityNamed("Paris", inCountry: "FR"))
        let vienna = try XCTUnwrap(GazetteerService.shared.cityNamed("Vienna", inCountry: "AT"))
        let existingStart = Date(timeIntervalSince1970: 100)
        let existing = PlaceMark(
            status: .visited, kind: paris.kind, gazetteerID: paris.rawID, name: paris.name,
            countryISO2: paris.countryISO2, regionCode: paris.regionCode,
            startDate: existingStart, endDate: existingStart.addingTimeInterval(86_400),
            note: "Keep my original Paris dates and note", source: .manual
        )
        existing.profile = profile
        context.insert(profile)
        context.insert(existing)
        try context.save()
        let marks = MarkController()
        marks.configure(context: context, profile: profile)
        BenchWorld.retain(marks)
        let range = MarkDateRange(
            start: Date(timeIntervalSince1970: 1_000),
            end: Date(timeIntervalSince1970: 2_000)
        )

        XCTAssertEqual(marks.dateConflictCount(for: [paris], status: .visited, range: range), 1)
        XCTAssertEqual(marks.dateConflictCount(for: [paris, vienna, paris], status: .visited, range: range), 1)
        XCTAssertEqual(marks.dateConflictCount(for: [paris, vienna], status: .next, range: range), 0)
        let before = try UserDataSnapshot.capture(context)
        try marks.ensureMarkedAtomically(
            all: [paris, vienna], .visited, dateRange: range,
            existingDatePolicy: .preserveExisting
        )
        let after = try UserDataSnapshot.capture(context)
        var contract = UserDataMutationContract()
        contract.allowAnyInsertionIn = ["PlaceMark"]
        try declareDrawOriginReceipts(&contract, before: before, after: after, context: context)
        assertUserDataMutation(from: before, to: after, contract: contract)

        let viennaMark = try XCTUnwrap(marks.mark(for: vienna, status: .visited))
        XCTAssertEqual(viennaMark.startDate, range.start)
        XCTAssertEqual(viennaMark.endDate, range.end)
        XCTAssertEqual(existing.startDate, existingStart)
        XCTAssertEqual(existing.note, "Keep my original Paris dates and note")
        let implicitAncestors = marks.ancestors(of: vienna).compactMap {
            marks.mark(for: $0, status: .visited)
        }
        XCTAssertFalse(implicitAncestors.isEmpty)
        XCTAssertTrue(implicitAncestors.allSatisfy { $0.startDate == nil && $0.endDate == nil })
    }

    func test_atomicDrawDateReplacementChangesOnlyChosenDateFields() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Draw date replacement fixture")
        let paris = try XCTUnwrap(GazetteerService.shared.cityNamed("Paris", inCountry: "FR"))
        let mark = PlaceMark(
            status: .visited, kind: paris.kind, gazetteerID: paris.rawID, name: paris.name,
            countryISO2: paris.countryISO2, regionCode: paris.regionCode,
            startDate: Date(timeIntervalSince1970: 100), endDate: Date(timeIntervalSince1970: 200),
            note: "Never replace this journal", presenceDays: [Date(timeIntervalSince1970: 150)],
            source: .manual, updatedAt: Date(timeIntervalSince1970: 300)
        )
        mark.profile = profile
        context.insert(profile)
        context.insert(mark)
        try context.save()
        let marks = MarkController()
        marks.configure(context: context, profile: profile)
        BenchWorld.retain(marks)
        let range = MarkDateRange(
            start: Date(timeIntervalSince1970: 1_000),
            end: Date(timeIntervalSince1970: 2_000)
        )

        let before = try UserDataSnapshot.capture(context)
        try marks.ensureMarkedAtomically(
            all: [paris], .visited, dateRange: range,
            existingDatePolicy: .replaceExisting
        )
        let after = try UserDataSnapshot.capture(context)
        var contract = UserDataMutationContract()
        contract.allowAnyInsertionIn = ["PlaceMark"]
        contract.updatedFields["PlaceMark"] = [
            mark.id.uuidString: ["startDate", "endDate", "usesVisitDates", "updatedAt"]
        ]
        try declareDrawOriginReceipts(&contract, before: before, after: after, context: context)
        assertUserDataMutation(from: before, to: after, contract: contract)
        XCTAssertEqual(mark.startDate, range.start)
        XCTAssertEqual(mark.endDate, range.end)
        XCTAssertEqual(mark.usesVisitDates, true)
        XCTAssertEqual(mark.note, "Never replace this journal")
        XCTAssertEqual(mark.presenceDays, [Date(timeIntervalSince1970: 150)])
        XCTAssertTrue(marks.ancestors(of: paris).compactMap {
            marks.mark(for: $0, status: .visited)
        }.allSatisfy { $0.startDate == nil && $0.endDate == nil })
    }

    func test_drawAreaAndRoutePreviewNeverMutateAnyUserTable() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Draw preview fixture")
        let manual = PlaceMark(status: .visited, kind: .city, gazetteerID: "5391959",
                               name: "San Francisco", note: "Keep this exact note", source: .manual)
        manual.profile = profile
        context.insert(profile)
        context.insert(manual)
        try context.save()
        let before = try UserDataSnapshot.capture(context)

        let area = [
            CLLocationCoordinate2D(latitude: 37.4, longitude: -122.8),
            CLLocationCoordinate2D(latitude: 37.4, longitude: -122.0),
            CLLocationCoordinate2D(latitude: 38.1, longitude: -122.0),
            CLLocationCoordinate2D(latitude: 38.1, longitude: -122.8),
        ]
        _ = DrawPlacesResolver.candidates(inside: [area], minimumPopulation: 100_000)
        _ = DrawPlacesResolver.candidates(
            near: [area[0], area[2]], distanceKilometers: 100,
            minimumPopulation: 100_000)

        let after = try UserDataSnapshot.capture(context)
        assertUserDataMutation(from: before, to: after)
        XCTAssertEqual(manual.note, "Keep this exact note")
    }

    func test_iCloudRetryProbeChangesOnlyItsIgnoredConfigurationRecord() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Retry fixture")
        let manual = PlaceMark(status: .visited, kind: .custom, gazetteerID: "manual",
                               name: "Manual place", note: "Never touch this", source: .manual)
        manual.profile = profile
        context.insert(profile)
        context.insert(manual)
        context.insert(SyncedConfigurationRecord(
            key: "settings:features", payload: Data("existing".utf8),
            updatedAt: Date(timeIntervalSince1970: 10)))
        try context.save()

        let defaults = UserDefaults.standard
        let installKey = "diagnostics.installIdentifier"
        let previousInstallID = defaults.object(forKey: installKey)
        defaults.set("benchmark-install", forKey: installKey)
        defer {
            if let previousInstallID { defaults.set(previousInstallID, forKey: installKey) }
            else { defaults.removeObject(forKey: installKey) }
        }

        let beforeInsert = try UserDataSnapshot.capture(context)
        try ICloudSyncRecovery.queueProbe(context: context, at: Date(timeIntervalSince1970: 100))
        let afterInsert = try UserDataSnapshot.capture(context)
        var insertContract = UserDataMutationContract()
        insertContract.allowAnyInsertionIn = ["SyncedConfigurationRecord"]
        assertUserDataMutation(from: beforeInsert, to: afterInsert, contract: insertContract)

        let probe = try XCTUnwrap(try context.fetch(FetchDescriptor<SyncedConfigurationRecord>())
            .first { $0.key == "diagnostic:sync-probe:benchmark-install" })
        let beforeUpdate = try UserDataSnapshot.capture(context)
        try ICloudSyncRecovery.queueProbe(context: context, at: Date(timeIntervalSince1970: 200))
        let afterUpdate = try UserDataSnapshot.capture(context)
        var updateContract = UserDataMutationContract()
        updateContract.updatedFields["SyncedConfigurationRecord"] = [
            probe.id.uuidString: ["payload", "updatedAt"]
        ]
        assertUserDataMutation(from: beforeUpdate, to: afterUpdate, contract: updateContract)
        XCTAssertEqual(manual.note, "Never touch this")
    }

    func test_iCloudRetryContextCannotCommitAnUnrelatedPendingUserEdit() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let editingContext = container.mainContext
        let profile = Profile(displayName: "Retry isolation fixture")
        let manual = PlaceMark(
            status: .visited, kind: .custom, gazetteerID: "pending-edit",
            name: "Pending edit", note: "Persisted note", source: .manual
        )
        manual.profile = profile
        editingContext.insert(profile)
        editingContext.insert(manual)
        try editingContext.save()
        let before = try UserDataSnapshot.capture(editingContext)
        manual.note = "Unsaved editor text"

        let recoveryContext = ModelContext(container)
        let defaults = UserDefaults.standard
        let installKey = "diagnostics.installIdentifier"
        let previousInstallID = defaults.object(forKey: installKey)
        defaults.set("isolated-benchmark-install", forKey: installKey)
        defer {
            if let previousInstallID { defaults.set(previousInstallID, forKey: installKey) }
            else { defaults.removeObject(forKey: installKey) }
        }
        try ICloudSyncRecovery.queueProbe(
            context: recoveryContext, at: Date(timeIntervalSince1970: 400)
        )

        let verificationContext = ModelContext(container)
        let after = try UserDataSnapshot.capture(verificationContext)
        var contract = UserDataMutationContract()
        contract.allowAnyInsertionIn = ["SyncedConfigurationRecord"]
        assertUserDataMutation(from: before, to: after, contract: contract)
        let persisted = try XCTUnwrap(try verificationContext.fetch(FetchDescriptor<PlaceMark>())
            .first { $0.id == manual.id })
        XCTAssertEqual(persisted.note, "Persisted note")
        XCTAssertEqual(manual.note, "Unsaved editor text")
    }

    func test_build43TransientImportRecoveryPreservesEveryAddedPlaceField() async throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Build 43 iCloud fixture")
        context.insert(profile)
        for index in 0..<62 {
            let mark = PlaceMark(
                status: index.isMultiple(of: 7) ? .lived : .visited,
                kind: .custom,
                gazetteerID: "manual-\(index)",
                name: "Manual place \(index)",
                startDate: Date(timeIntervalSince1970: TimeInterval(1_000 + index)),
                endDate: Date(timeIntervalSince1970: TimeInterval(2_000 + index)),
                note: "Irreplaceable manual note \(index)",
                source: .manual
            )
            mark.profile = profile
            context.insert(mark)
        }
        for index in 0..<5 {
            let mark = PlaceMark(
                status: .visited,
                kind: .custom,
                gazetteerID: "imported-\(index)",
                name: "Imported place \(index)",
                note: "Imported note \(index)",
                source: .imported
            )
            mark.profile = profile
            context.insert(mark)
        }
        try context.save()
        let before = try UserDataSnapshot.capture(context)
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)

        status.recordMirroringEvent(
            type: "import", completedAt: Date(timeIntervalSince1970: 100),
            succeeded: false,
            errorSummary: "NSCocoaErrorDomain 134419: The operation couldn’t be completed.",
            errorDomain: NSCocoaErrorDomain,
            errorCode: 134_419
        )
        status.recordMirroringEvent(
            type: "export", completedAt: Date(timeIntervalSince1970: 116),
            succeeded: true, errorSummary: nil
        )

        let after = try UserDataSnapshot.capture(context)
        assertUserDataMutation(from: before, to: after)
        XCTAssertNil(status.activeIssue)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlaceMark>()).count, 67)
    }

    func test_beenImportParsingAndResolutionAreReadOnlyUntilConfirmation() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Been safety fixture")
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            note: "Preserve my journal", source: .manual
        )
        manual.profile = profile
        context.insert(profile)
        context.insert(manual)
        try context.save()
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "been-synthetic", withExtension: "txt"
        ))

        let before = try UserDataSnapshot.capture(context)
        let parsed = try XCTUnwrap(BackupService.parseImportDocument(fixture))
        let resolved = BackupService.resolveImportedLocations(parsed.marks)
        let after = try UserDataSnapshot.capture(context)

        XCTAssertEqual(parsed.marks.count, 21)
        XCTAssertEqual(resolved.marks.count, 21)
        assertUserDataMutation(from: before, to: after)
        XCTAssertEqual(manual.note, "Preserve my journal")
    }

    func test_threeManualTripsRoundTripWithoutInventingAnotherCountryOrPlace() throws {
        let sourceContainer = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(sourceContainer)
        let sourceContext = sourceContainer.mainContext
        let profile = Profile(displayName: "Three-trip fixture")
        let dates = [100.0, 200.0, 300.0]
        let sourceMarks = [
            PlaceMark(status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
                      countryISO2: "FR", startDate: Date(timeIntervalSince1970: dates[0]),
                      endDate: Date(timeIntervalSince1970: dates[0] + 86_400),
                      note: "First manual trip", source: .manual),
            PlaceMark(status: .visited, kind: .city, gazetteerID: "3194360", name: "Skopje",
                      countryISO2: "MK", startDate: Date(timeIntervalSince1970: dates[1]),
                      endDate: Date(timeIntervalSince1970: dates[1] + 86_400),
                      note: "Second manual trip", source: .manual),
            PlaceMark(status: .visited, kind: .city, gazetteerID: "2766824", name: "Salzburg",
                      countryISO2: "AT", startDate: Date(timeIntervalSince1970: dates[2]),
                      endDate: Date(timeIntervalSince1970: dates[2] + 86_400),
                      note: "Third manual trip", source: .manual),
        ]
        sourceContext.insert(profile)
        for mark in sourceMarks { mark.profile = profile; sourceContext.insert(mark) }
        try sourceContext.save()

        let data = BackupService.exportJSON(
            marks: sourceMarks, profileName: profile.displayName, profile: nil, settings: nil
        )
        let file = try XCTUnwrap(BackupService.decodeJSON(data))
        XCTAssertEqual(file.marks.count, 3)
        XCTAssertFalse(file.marks.contains { $0.countryISO2 == "DE" })

        let destinationContainer = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(destinationContainer)
        let destinationContext = destinationContainer.mainContext
        let destinationProfile = Profile(displayName: "Restore target")
        destinationContext.insert(destinationProfile)
        let summary = try BackupService.mergePlan(file.marks, existing: [])
            .apply(context: destinationContext, profile: destinationProfile)
        let restored = try destinationContext.fetch(FetchDescriptor<PlaceMark>())

        XCTAssertEqual(summary.inserted, 3)
        XCTAssertEqual(restored.count, 3)
        XCTAssertEqual(Set(restored.map(\.id)), Set(sourceMarks.map(\.id)))
        XCTAssertEqual(Set(restored.map(\.name)), Set(sourceMarks.map(\.name)))
        XCTAssertEqual(Set(restored.compactMap(\.countryISO2)), Set(["AT", "FR", "MK"]))
        XCTAssertFalse(restored.contains { $0.countryISO2 == "DE" },
                       "a backup restore must never synthesize a Germany record")
    }

    func test_conflictingBackupPreservesLocalAndCreatesIdempotentRecoveredCopy() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Restore target")
        let local = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            note: "Local journal", presenceDays: [Date(timeIntervalSince1970: 100)],
            source: .manual, createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 20))
        local.profile = profile
        context.insert(profile)
        context.insert(local)
        try context.save()
        var restored = BackupService.MarkDTO(local)
        restored.note = "Backup journal"

        let before = try UserDataSnapshot.capture(context)
        let summary = try BackupService.mergePlan([restored], existing: [local])
            .apply(context: context, profile: profile)
        let after = try UserDataSnapshot.capture(context)
        var contract = UserDataMutationContract()
        contract.allowAnyInsertionIn = ["PlaceMark"]
        assertUserDataMutation(from: before, to: after, contract: contract)
        XCTAssertEqual(summary.recoveredConflicts, 1)
        XCTAssertEqual(local.note, "Local journal")

        let all = try context.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertEqual(all.count, 2)
        XCTAssertTrue(all.contains { $0.id != local.id && $0.note == "Backup journal" })
        let secondPlan = BackupService.mergePlan([restored], existing: all)
        XCTAssertEqual(secondPlan.summary.unchanged, 1)
        XCTAssertEqual(secondPlan.summary.changed, 0)
    }

    func test_backupPlanningPreservesMalformedDuplicateIDsWithoutTrapping() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Duplicate-ID fixture")
        let sharedID = UUID()
        let first = PlaceMark(id: sharedID, status: .visited, kind: .city,
                              gazetteerID: "one", name: "One", note: "First")
        let second = PlaceMark(id: sharedID, status: .visited, kind: .city,
                               gazetteerID: "two", name: "Two", note: "Second")
        for mark in [first, second] { mark.profile = profile; context.insert(mark) }
        context.insert(profile)
        try context.save()
        var restored = BackupService.MarkDTO(first)
        restored.note = "Backup value"

        let before = try UserDataSnapshot.capture(context)
        let plan = BackupService.mergePlan([restored], existing: [first, second])
        XCTAssertEqual(plan.summary.recoveredConflicts, 1)
        _ = try plan.apply(context: context, profile: profile)
        let after = try UserDataSnapshot.capture(context)
        var contract = UserDataMutationContract()
        contract.allowAnyInsertionIn = ["PlaceMark"]
        assertUserDataMutation(from: before, to: after, contract: contract)
        XCTAssertEqual(first.note, "First")
        XCTAssertEqual(second.note, "Second")
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlaceMark>()).count, 3)
    }

    func test_backupSidecarsFillMissingValuesWithoutReplacingLocalOrganization() {
        let tripID = UUID(), localStop = UUID(), restoredStop = UUID()
        let localTrip = SavedTrip(
            id: tripID, stopIDs: [localStop], title: "Local title", notes: "Local notes",
            startDate: Date(timeIntervalSince1970: 100), updatedAt: Date(timeIntervalSince1970: 200))
        let restoredTrip = SavedTrip(
            id: tripID, stopIDs: [restoredStop], title: "Backup title", notes: "Backup notes",
            startDate: Date(timeIntervalSince1970: 300), endDate: Date(timeIntervalSince1970: 400),
            excludedStopIDs: [restoredStop], updatedAt: Date(timeIntervalSince1970: 500))

        let trips = SavedTripStore.mergingBackup([restoredTrip], into: [localTrip])

        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips[0].title, "Local title")
        XCTAssertEqual(trips[0].notes, "Local notes")
        XCTAssertEqual(trips[0].startDate, localTrip.startDate)
        XCTAssertEqual(trips[0].endDate, restoredTrip.endDate)
        XCTAssertEqual(Set(trips[0].stopIDs), [localStop, restoredStop])
        XCTAssertEqual(trips[0].excludedStopIDSet, [restoredStop])

        let localAnnotation = PhotoUserAnnotation(
            note: "Local photo note", tags: ["local"], rating: 5, colorLabel: .blue,
            favoriteLocations: ["city:one": "Local city"], updatedAt: Date(timeIntervalSince1970: 200))
        let restoredAnnotation = PhotoUserAnnotation(
            note: "Backup photo note", generalFavorite: true, tags: ["backup"], rating: 2,
            colorLabel: .red, favoriteLocations: ["city:two": "Backup city"],
            updatedAt: Date(timeIntervalSince1970: 500))
        let current = PhotoLibraryBackup(
            photos: ["asset": localAnnotation], locationNotes: ["city:one": "Local place note"])
        let backup = PhotoLibraryBackup(
            photos: ["asset": restoredAnnotation],
            locationNotes: ["city:one": "Backup place note", "city:two": "New place note"])

        let photoLibrary = PhotoLibraryUserStore.mergingBackup(backup, into: current)
        let annotation = try! XCTUnwrap(photoLibrary.photos["asset"])
        XCTAssertEqual(annotation.note, "Local photo note")
        XCTAssertEqual(annotation.rating, 5)
        XCTAssertEqual(annotation.colorLabel, .blue)
        XCTAssertEqual(Set(annotation.tags), ["local", "backup"])
        XCTAssertTrue(annotation.generalFavorite)
        XCTAssertEqual(photoLibrary.locationNotes["city:one"], "Local place note")
        XCTAssertEqual(photoLibrary.locationNotes["city:two"], "New place note")
    }

    func test_everyHistoricalBackupSchemaStillDecodes() throws {
        var fixtures: [Data] = []
        for schema in 1...BackupService.schemaVersion {
            let json = """
            {
              "app": "visited.lived.next",
              "schemaVersion": \(schema),
              "exportedAt": "2024-01-01T00:00:00Z",
              "profileName": "Compatibility fixture",
              "marks": [{
                "id": "00000000-0000-4000-8000-000000000001",
                "status": "visited",
                "kind": "city",
                "gazetteerID": "2988507",
                "name": "Paris",
                "source": "manual",
                "createdAt": "2024-01-01T00:00:00Z",
                "updatedAt": "2024-01-02T00:00:00Z"
              }]
            }
            """
            let data = Data(json.utf8)
            fixtures.append(data)
            let decoded = BackupService.decodeJSON(data)
            XCTAssertEqual(decoded?.schemaVersion, schema, "schema \(schema) must remain readable")
            XCTAssertEqual(decoded?.marks.first?.note, nil)
            XCTAssertEqual(decoded?.marks.first?.presenceDays, nil)
        }
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            var decodedCount = 0
            Bench.measure(
                "dataEvolution.legacyBackupDecode@\(tier.rawValue)",
                tier: tier, iterations: 10, warmup: 1, batch: 10
            ) {
                decodedCount = fixtures.compactMap(BackupService.decodeJSON).count
            }
            XCTAssertEqual(decodedCount, BackupService.schemaVersion)
        }
    }

    func test_savedTripSidecarRemainsBackwardReadableAndExclusionsAreReversible() throws {
        let tripID = UUID(uuidString: "00000000-0000-4000-8000-000000000010")!
        let first = UUID(uuidString: "00000000-0000-4000-8000-000000000011")!
        let second = UUID(uuidString: "00000000-0000-4000-8000-000000000012")!
        let legacy = """
        {
          "id": "\(tripID.uuidString)",
          "stopIDs": ["\(first.uuidString)", "\(second.uuidString)"],
          "title": "Legacy trip",
          "notes": "User notes",
          "createdAt": 0,
          "updatedAt": 0
        }
        """
        let decoded = try JSONDecoder().decode(SavedTrip.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.stopIDs, [first, second])
        XCTAssertFalse(decoded.isHiddenFromHistory)
        XCTAssertEqual(decoded.excludedStopIDSet, [])

        let edited = SavedTrip(
            id: decoded.id, stopIDs: decoded.stopIDs, title: decoded.title, notes: decoded.notes,
            excludedStopIDs: [second], createdAt: decoded.createdAt, updatedAt: decoded.updatedAt)
        let roundTrip = try JSONDecoder().decode(
            SavedTrip.self, from: JSONEncoder().encode(edited))
        XCTAssertEqual(roundTrip.excludedStopIDSet, [second])
        XCTAssertEqual(roundTrip.stopIDs, [first, second], "hiding a stop must not delete membership")
    }
}
