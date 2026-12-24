//
//  Release11112QualityOfLifeTests.swift
//  MapsakeBenchTests
//
//  Data-durability and performance contracts for the 1.11.12 quality-of-life tools.
//

import XCTest
import SwiftData
@testable import Mapsake

final class Release11112QualityOfLifeTests: XCTestCase {
    @MainActor
    func testASCIISearchPreservesRankingAndUnicodeFallback() {
        func document(_ id: String, _ title: String, _ keywords: String) -> GlobalSearchDocument {
            GlobalSearchDocument(id: id, title: title, subtitle: "", category: .setting,
                                 searchableText: keywords, destination: .settings(id))
        }
        let documents = [document("keyword", "Meeting point", "city 24999"),
                         document("prefix", "City 249990", "notes"),
                         document("exact", "City 24999", "notes"),
                         document("international", "München café", "京都 Straße")]
        let original = documents
        XCTAssertEqual(GlobalSearchIndex.search("CITY 24999", in: documents).map(\.id), ["exact", "prefix", "keyword"])
        XCTAssertEqual(GlobalSearchIndex.search("city 24999", in: documents, limit: 2).map(\.id), ["exact", "prefix"])
        for query in ["munchen cafe", "cafe\u{301}", "京都"] {
            XCTAssertEqual(GlobalSearchIndex.search(query, in: documents).map(\.id), ["international"])
        }
        XCTAssertTrue(GlobalSearchIndex.search("not a destination", in: documents).isEmpty)
        XCTAssertEqual(documents, original)
    }

    @MainActor
    func testTimeMapKeepsCoarsePriorityAndZeroFallbackWithoutMutations() {
        func mark(_ country: String, _ kind: PlaceKind, _ days: Int) -> PlaceMark {
            let mark = PlaceMark(status: .visited, kind: kind, name: "Test stop", countryISO2: country)
            mark.dayCountOverride = days
            return mark
        }
        let marks = [mark("US", .country, 0), mark("US", .region, 0), mark("US", .city, 3),
                     mark("US", .city, 2), mark("US", .airport, 7), mark("DE", .country, 4),
                     mark("DE", .city, 9), mark("BG", .region, 2), mark("BG", .city, 8),
                     mark("NZ", .custom, 6)]
        marks.last?.kindRaw = "legacy-kind"
        let before = marks.map(BackupService.MarkDTO.init)
        XCTAssertEqual(DataMapMetric.values(marks, .time), ["US": 5, "DE": 4, "BG": 2, "NZ": 6])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }

    private func city(
        id: UUID = UUID(), geonameID: String, name: String, status: TravelStatus = .visited,
        source: EntrySource, note: String? = nil, start: Date? = nil
    ) -> PlaceMark {
        PlaceMark(
            id: id, status: status, kind: .city, gazetteerID: geonameID, name: name,
            countryISO2: geonameID == "2950159" ? "DE" : "US", startDate: start,
            endDate: start, note: note, presenceDays: start.map { [$0] } ?? [], source: source)
    }

    @MainActor
    func testProvenanceAndDuplicateReviewAreReadOnlyAndPreserveEveryRow() {
        let date = Date(timeIntervalSince1970: 1_735_689_600)
        let marks = [
            city(geonameID: "2950159", name: "Berlin", source: .manual,
                 note: "My note", start: date),
            city(geonameID: "2950159", name: "Berlin", source: .photo, start: date),
            city(geonameID: "4990729", name: "Detroit", source: .imported),
        ]
        let before = marks.map(BackupService.MarkDTO.init)

        let batch = PhotoImportBatch(
            photoCount: 0, createdMarkIDs: [marks[2].id], note: "Imported from Been")
        let summaries = PlaceProvenanceProjection.summaries(marks, importBatches: [batch])
        let duplicatePreview = DuplicatePlaceRepair.preview(marks)

        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(summaries.first { $0.name == "Berlin" }?.sources,
                       Set([.manual, .photo]))
        XCTAssertEqual(summaries.first { $0.name == "Berlin" }?.recordCount, 2)
        XCTAssertEqual(summaries.first { $0.name == "Detroit" }?.sourceNames, ["Been"])
        XCTAssertEqual(duplicatePreview.rowsRemoved, 0)
        XCTAssertEqual(duplicatePreview.protectedCrossSourceGroups, 1)
        XCTAssertEqual(marks.count, 3, "review must never merge automatically")
    }

    @MainActor
    func testProvenanceKeepsSeparateVisitsAndSiblingPlacesDistinct() {
        let first = Date(timeIntervalSince1970: 1_577_836_800)
        let second = Date(timeIntervalSince1970: 1_735_689_600)
        let marks = [
            city(geonameID: "2950159", name: "Berlin", source: .manual, start: first),
            city(geonameID: "2950159", name: "Berlin", source: .imported, start: second),
            city(geonameID: "4990729", name: "Detroit", source: .photo, start: first),
            city(geonameID: "5368361", name: "Los Angeles", source: .photo, start: first),
        ]

        let summaries = PlaceProvenanceProjection.summaries(marks)

        XCTAssertEqual(summaries.count, 3)
        XCTAssertEqual(summaries.first { $0.name == "Berlin" }?.recordCount, 2)
        XCTAssertEqual(marks.filter { $0.name == "Berlin" }.count, 2)
    }

    @MainActor
    func testBulkEditPreviewChangesOnlySelectedFieldsAndRows() throws {
        let selectedID = UUID()
        let otherID = UUID()
        let start = Date(timeIntervalSince1970: 1_735_689_600)
        let selected = city(
            id: selectedID, geonameID: "4990729", name: "Detroit", status: .next,
            source: .manual, note: "Keep this", start: nil)
        let other = city(
            id: otherID, geonameID: "5368361", name: "Los Angeles", status: .visited,
            source: .imported, note: "Never touch", start: nil)
        let before = [selected, other].map(BackupService.MarkDTO.init)

        let plan = try BulkPlaceEdit.preview(
            rows: before, selectedIDs: [selectedID],
            changes: BulkPlaceEdit.Changes(status: .visited, startDate: start, endDate: start))

        XCTAssertEqual(plan.before.count, 1)
        XCTAssertEqual(plan.after.first?.status, TravelStatus.visited.rawValue)
        XCTAssertEqual(plan.after.first?.startDate, start)
        XCTAssertEqual(plan.after.first?.note, "Keep this")
        XCTAssertEqual(plan.after.first?.gazetteerID, "4990729")
        XCTAssertEqual(before[1], BackupService.MarkDTO(other))
        XCTAssertEqual([selected, other].map(BackupService.MarkDTO.init), before)
    }

    @MainActor
    func testBulkEditFailsClosedWhenAnyReviewedRowChanges() throws {
        let id = UUID()
        let mark = city(id: id, geonameID: "2950159", name: "Berlin",
                        source: .manual, note: "Original")
        let plan = try BulkPlaceEdit.preview(
            rows: [BackupService.MarkDTO(mark)], selectedIDs: [id],
            changes: BulkPlaceEdit.Changes(status: .lived))
        mark.note = "Changed after preview"

        XCTAssertThrowsError(try BulkPlaceEdit.validate(
            plan, currentRows: [BackupService.MarkDTO(mark)]))
        XCTAssertEqual(mark.status, .visited)
        XCTAssertEqual(mark.note, "Changed after preview")
    }

    @MainActor
    func testBulkEditCommitChangesOnlyReviewedRowAndFields() async throws {
        let schema = Schema([PlaceMark.self, Profile.self, PhotoImportBatch.self, Friend.self,
                             PassportStamp.self, PassportBook.self, SyncedConfigurationRecord.self,
                             MaplightChunk.self])
        let container = try ModelContainer(
            for: schema, configurations: ModelConfiguration(
                schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let selected = city(
            geonameID: "2950159", name: "Berlin", status: .visited,
            source: .manual, note: "Manual note")
        let sibling = city(
            geonameID: "4990729", name: "Detroit", status: .next,
            source: .imported, note: "Sibling note")
        context.insert(selected); context.insert(sibling)
        try context.save()
        let selectedBefore = BackupService.MarkDTO(selected)
        let siblingBefore = BackupService.MarkDTO(sibling)
        let trips = SavedTripStore.shared.trips
        let plan = try BulkPlaceEdit.preview(
            rows: [selectedBefore, siblingBefore], selectedIDs: [selected.id],
            changes: BulkPlaceEdit.Changes(status: .lived), trips: trips)

        try BulkPlaceEdit.apply(plan, marks: [selected, sibling], context: context)

        XCTAssertEqual(BackupService.MarkDTO(selected), plan.after[0])
        XCTAssertEqual(BackupService.MarkDTO(sibling), siblingBefore)
        XCTAssertEqual(selected.name, "Berlin")
        XCTAssertEqual(selected.note, "Manual note")
        XCTAssertEqual(selected.source, .manual)
        XCTAssertEqual(SavedTripStore.shared.trips, trips)
        await Task.yield()
    }

    @MainActor
    func testBulkTripMembershipPreviewPreservesTripsAndEveryPlaceField() throws {
        let selected = city(
            geonameID: "2950159", name: "Berlin", source: .manual,
            note: "Irreplaceable note")
        let sibling = city(
            geonameID: "4990729", name: "Detroit", source: .imported,
            note: "Sibling note")
        let tripID = UUID()
        let trip = SavedTrip(
            id: tripID, stopIDs: [sibling.id], title: "Summer",
            notes: "Keep the trip notes")
        let rows = [selected, sibling].map(BackupService.MarkDTO.init)

        let plan = try BulkPlaceEdit.preview(
            rows: rows, selectedIDs: [selected.id],
            changes: BulkPlaceEdit.Changes(tripMembership: .addToTrip(tripID)),
            trips: [trip])

        XCTAssertEqual(plan.before, plan.after, "trip membership must not rewrite place rows")
        XCTAssertEqual(plan.tripsBefore, [trip])
        XCTAssertEqual(Set(plan.tripsAfter[0].stopIDs), Set([selected.id, sibling.id]))
        XCTAssertEqual(plan.tripsAfter[0].title, trip.title)
        XCTAssertEqual(plan.tripsAfter[0].notes, trip.notes)
        XCTAssertEqual([selected, sibling].map(BackupService.MarkDTO.init), rows)
        XCTAssertThrowsError(try BulkPlaceEdit.validate(
            plan, currentRows: rows, currentTrips: []))

        let removal = try BulkPlaceEdit.preview(
            rows: rows, selectedIDs: [selected.id],
            changes: BulkPlaceEdit.Changes(tripMembership: .removeFromTrip(tripID)),
            trips: [plan.tripsAfter[0]])
        XCTAssertEqual(removal.before, removal.after)
        XCTAssertEqual(removal.tripsAfter[0].stopIDs, [sibling.id])
        XCTAssertEqual(removal.tripsAfter[0].title, trip.title)
        XCTAssertEqual(removal.tripsAfter[0].notes, trip.notes)

        XCTAssertThrowsError(try BulkPlaceEdit.preview(
            rows: rows, selectedIDs: [sibling.id],
            changes: BulkPlaceEdit.Changes(tripMembership: .removeFromTrip(tripID)),
            trips: [removal.tripsAfter[0]])) { error in
                XCTAssertEqual(error as? BulkPlaceEdit.PlanError, .tripWouldBeEmpty)
            }
    }

    func testBoundedChangeHistoryKeepsNewestEntriesAndExactUndoPrecondition() {
        let entries = (0..<75).map { index in
            TravelChangeHistory.Entry(
                id: UUID(), date: Date(timeIntervalSince1970: Double(index)),
                title: "Change \(index)", before: [], after: [],
                tripsBefore: [], tripsAfter: [])
        }

        let bounded = TravelChangeHistory.bounded(entries, limit: 50)

        XCTAssertEqual(bounded.count, 50)
        XCTAssertEqual(bounded.first?.title, "Change 74")
        XCTAssertEqual(bounded.last?.title, "Change 25")
    }

    @MainActor
    func testGlobalSearchKeepsUnicodeAndMultiwordMatching() {
        let saoPaulo = city(geonameID: "3448439", name: "São Paulo", source: .manual,
                            note: "Café 24999")
        let tokyo = city(geonameID: "1850147", name: "東京", source: .manual,
                         note: "カフェ 100")
        let kyiv = city(geonameID: "703448", name: "Київ", source: .manual,
                        note: "Кав’ярня 24999")
        let marks = [saoPaulo, tokyo, kyiv]
        let before = marks.map(BackupService.MarkDTO.init)
        let index = GlobalSearchIndex.build(marks: marks, trips: [])
        for (query, expected) in [
            ("paulo 24999", saoPaulo), ("24999 paulo", saoPaulo),
            ("SA\u{0303}O 24999", saoPaulo), ("são CAFÉ", saoPaulo),
            ("東京 100", tokyo), ("100 東京", tokyo),
            ("КИЇВ 24999", kyiv), ("24999 Київ", kyiv),
        ] {
            let results = GlobalSearchIndex.search(query, in: index)
            XCTAssertEqual(results.first?.id, "place:\(expected.id.uuidString)", query)
        }
        XCTAssertTrue(GlobalSearchIndex.search("paulo 99999", in: index).isEmpty)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }

    func testGlobalSearchIndexesWithoutChangingTravelData() {
        let berlin = city(geonameID: "2950159", name: "Berlin", source: .manual,
                          note: "Museum Island")
        let detroit = city(geonameID: "4990729", name: "Detroit", source: .imported)
        let before = [berlin, detroit].map(BackupService.MarkDTO.init)
        let trip = SavedTrip(stopIDs: [berlin.id], title: "Germany by train", notes: "ICE")

        let friendID = UUID()
        let index = GlobalSearchIndex.build(
            marks: [berlin, detroit], trips: [trip],
            friends: [GlobalSearchFriend(id: friendID, displayName: "Sample")])
        let results = GlobalSearchIndex.search("museum", in: index)
        let exactBerlin = results.first { result in
            if case .place(let markID, _, _, _) = result.destination {
                return markID == berlin.id
            }
            return false
        }

        XCTAssertEqual(exactBerlin?.title, "Berlin")
        if case .place(let markID, _, _, _)? = exactBerlin?.destination {
            XCTAssertEqual(markID, berlin.id, "search navigation must retain exact visit identity")
        } else {
            XCTFail("expected an exact saved-place result")
        }
        XCTAssertTrue(index.contains { $0.category == .trip && $0.title == "Germany by train" })
        XCTAssertTrue(index.contains { $0.category == .photo })
        XCTAssertTrue(index.contains { $0.category == .park && $0.id == "park:us-yellowstone" })
        XCTAssertTrue(index.contains { $0.category == .game })
        XCTAssertTrue(index.contains {
            $0.category == .friend && $0.destination == .friend(friendID)
        })
        XCTAssertTrue(index.contains { $0.category == .setting })
        XCTAssertEqual(
            GlobalSearchIndex.search("pin export", in: index).first?.destination,
            .settings("security"))
        XCTAssertEqual(
            GlobalSearchIndex.search("Pin the Photo", in: index).first?.destination,
            .travelGames,
            "exact visible titles must remain searchable even when keyword lists omit filler words")
        let offlinePlaces = GazetteerService.shared.search("Detroit", limit: 8)
        let offlineDocuments = GlobalSearchIndex.gazetteerDocuments(offlinePlaces)
        XCTAssertTrue(offlineDocuments.contains {
            if case .gazetteer(let place) = $0.destination {
                return place.kind == .city && place.name == "Detroit"
            }
            return false
        })
        XCTAssertEqual([berlin, detroit].map(BackupService.MarkDTO.init), before)
    }

    func testSettingsResetAndExportCanNeverIncludeTravelDataKeys() throws {
        let keys = SettingsSafetyCatalog.allPreferenceKeys

        XCTAssertFalse(keys.isEmpty)
        XCTAssertTrue(keys.contains(PhotoRouteDistancePolicy.defaultsKey))
        XCTAssertTrue(keys.allSatisfy(SettingsSafetyCatalog.isSafePreferenceKey))
        for forbidden in ["marks", "places", "trips", "passport", "photoLibrary", "maplight"] {
            XCTAssertFalse(SettingsSafetyCatalog.isSafePreferenceKey(forbidden))
        }
        let payload = try SettingsSafetyCatalog.exportPayload(
            featureID: "photoRoutes", values: [
                "map.photoRoutes": true,
                "map.photoRoutes.color": Data([0x01, 0x02, 0x03]),
                "marks": "must not export",
            ])
        XCTAssertTrue(payload.keys.contains("map.photoRoutes"))
        XCTAssertFalse(payload.keys.contains("marks"))
        XCTAssertTrue(JSONSerialization.isValidJSONObject(payload))
    }

    func testSettingsNavigationCatalogPreservesEveryDestinationWithoutWideningDataAccess() {
        let preferenceKeys = SettingsSafetyCatalog.allPreferenceKeys
        let categories = SettingsNavigationCatalog.categories
        let routedIDs = categories.flatMap(\.featureIDs)
        let searchableIDs = SettingsSafetyCatalog.searchableFeatures.map(\.id)

        XCTAssertEqual(categories.map(\.id), ["customize", "security", "data", "support"])
        XCTAssertTrue(categories.allSatisfy { !$0.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                      "Every condensed Settings category needs an explanatory description")
        XCTAssertEqual(Set(categories.map(\.subtitle)).count, categories.count,
                       "Each category description should explain its own destination")
        XCTAssertEqual(Set(routedIDs), Set(searchableIDs),
                       "Reorganizing Settings must not hide or drop an existing destination")
        XCTAssertEqual(routedIDs.count, Set(routedIDs).count,
                       "Every setting must have one predictable category")
        XCTAssertEqual(SettingsSafetyCatalog.allPreferenceKeys, preferenceKeys,
                       "Reading the navigation catalog must not change preferences")
        XCTAssertTrue(routedIDs.allSatisfy {
            SettingsNavigationCatalog.category(containing: $0) != nil
        })
    }

    @MainActor
    func testDataHealthFastDuplicateCountMatchesFailClosedReviewSemantics() {
        let berlinA = city(geonameID: "2950159", name: "Berlin", source: .manual)
        let berlinB = city(geonameID: "2950159", name: "Berlin", source: .manual)
        let parisA = city(geonameID: "2988507", name: "Paris", source: .manual, note: "Spring")
        let parisB = city(geonameID: "2988507", name: "Paris", source: .imported, note: "Autumn")
        let detroit = city(geonameID: "4990729", name: "Detroit", source: .manual)
        let marks = [berlinA, berlinB, parisA, parisB, detroit]

        XCTAssertEqual(
            DuplicatePlaceRepair.candidateRowsRemovedCount(marks),
            DuplicatePlaceRepair.preview(marks).rowsRemoved,
            "counts-only diagnostics must use the exact same conflict policy as reviewed repair")
        XCTAssertEqual(DuplicatePlaceRepair.candidateRowsRemovedCount(marks), 1)
        XCTAssertEqual(DuplicatePlaceRepair.protectedCrossSourceGroupCount(marks), 1)
        XCTAssertEqual(marks.count, 5, "diagnostics must remain read-only")
    }

    @MainActor
    func testDataHealthProjectionIsReadOnlyAndSharedReportContainsNoTravelDetails() {
        let marks = [
            city(geonameID: "2950159", name: "Berlin", source: .manual),
            city(geonameID: "2950159", name: "Berlin", source: .photo),
        ]
        let before = marks.map(BackupService.MarkDTO.init)
        let snapshot = DataHealthProjection.build(
            marks: marks, trips: [], inaccessiblePhotoCount: 4,
            pendingImportCount: 1, storageBytes: 12_345, backupDate: nil,
            iCloudSummary: "Available")

        XCTAssertEqual(snapshot.duplicateCandidateCount, 0)
        XCTAssertEqual(snapshot.protectedSourceMatchCount, 1)
        XCTAssertEqual(snapshot.inaccessiblePhotoCount, 4)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertFalse(snapshot.shareableReport.localizedCaseInsensitiveContains("Berlin"))
        XCTAssertFalse(snapshot.shareableReport.contains("2950159"))
    }

    func testPreciseContentStatesKeepNoDataNoMatchPermissionLoadingAndErrorDistinct() {
        XCTAssertEqual(ContentAvailability.resolve(total: 0, visible: 0), .noData)
        XCTAssertEqual(ContentAvailability.resolve(total: 5, visible: 0), .noMatches)
        XCTAssertEqual(ContentAvailability.resolve(total: 5, visible: 5, isLoading: true), .loading)
        XCTAssertEqual(ContentAvailability.resolve(
            total: 5, visible: 0, permissionDenied: true), .permissionRequired)
        XCTAssertEqual(ContentAvailability.resolve(
            total: 5, visible: 0, errorDescription: "Offline"), .error("Offline"))
    }

    func testAccessibilityPolicyNeverOverridesSystemReduceMotionWithMoreMotion() {
        let defaults = AccessibilityMotionPolicy.Settings.default
        XCTAssertTrue(AccessibilityMotionPolicy.reduceMotion(
            systemReduceMotion: true, settings: defaults))
        XCTAssertFalse(AccessibilityMotionPolicy.allows(
            .confetti, systemReduceMotion: true, settings: defaults))
        var custom = defaults
        custom.confettiEnabled = false
        custom.hapticsEnabled = false
        XCTAssertFalse(AccessibilityMotionPolicy.allows(
            .confetti, systemReduceMotion: false, settings: custom))
        XCTAssertFalse(AccessibilityMotionPolicy.allows(
            .haptics, systemReduceMotion: false, settings: custom))
    }

    @MainActor
    func testUndoRestoresExactDeletedManualRowWithoutChangingSibling() async throws {
        let blacklistSnapshot = RecordSettings.blacklist
        let sentinelBlacklist = ["city:2950159": "Existing exclusion"]
        RecordSettings.blacklist = sentinelBlacklist
        defer { RecordSettings.blacklist = blacklistSnapshot }
        let schema = Schema([PlaceMark.self, Profile.self, PhotoImportBatch.self, Friend.self,
                             PassportStamp.self, PassportBook.self, SyncedConfigurationRecord.self,
                             MaplightChunk.self])
        let container = try ModelContainer(
            for: schema, configurations: ModelConfiguration(
                schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let profile = Profile(displayName: "Tester")
        let deleted = city(
            geonameID: "2950159", name: "Berlin", source: .manual,
            note: "Durable manual note", start: Date(timeIntervalSince1970: 1_735_689_600))
        let sibling = city(
            geonameID: "4990729", name: "Detroit", source: .imported,
            note: "Never change")
        deleted.profile = profile
        sibling.profile = profile
        context.insert(profile); context.insert(deleted); context.insert(sibling)
        try context.save()
        let beforeDeleted = BackupService.MarkDTO(deleted)
        let beforeSibling = BackupService.MarkDTO(sibling)
        context.delete(deleted)
        try context.save()
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-history-\(UUID().uuidString).json")
        var history: TravelChangeHistoryStore? = TravelChangeHistoryStore(fileURL: file)
        let currentTrips = SavedTripStore.shared.trips
        let entry = TravelChangeHistory.Entry(
            id: UUID(), date: .now, title: "Delete Berlin",
            before: [beforeDeleted], after: [],
            tripsBefore: currentTrips, tripsAfter: currentTrips)
        history?.record(entry)

        try history?.undo(entry, marks: [sibling], profile: profile, context: context)

        let restored = try context.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertEqual(restored.count, 2)
        XCTAssertTrue(restored.contains {
            BackupService.MarkDTO($0).isStorageEquivalent(to: beforeDeleted)
        })
        XCTAssertTrue(restored.contains {
            BackupService.MarkDTO($0).isStorageEquivalent(to: beforeSibling)
        })
        XCTAssertEqual(
            RecordSettings.blacklist, sentinelBlacklist,
            "an undo without an explicit blacklist snapshot must not rewrite exclusions")
        XCTAssertTrue(history?.entries.isEmpty == true)
        history = nil
        await Task.yield()
    }

    @MainActor
    func testUndoFailsClosedAfterTheExactRecordDiverges() async throws {
        let schema = Schema([PlaceMark.self, Profile.self, PhotoImportBatch.self, Friend.self,
                             PassportStamp.self, PassportBook.self, SyncedConfigurationRecord.self,
                             MaplightChunk.self])
        let container = try ModelContainer(
            for: schema, configurations: ModelConfiguration(
                schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let mark = city(
            geonameID: "2950159", name: "Berlin", source: .manual,
            note: "Before the edit")
        context.insert(mark)
        try context.save()
        let before = BackupService.MarkDTO(mark)
        mark.note = "Reviewed result"
        mark.updatedAt = Date(timeIntervalSince1970: 1_735_689_600)
        try context.save()
        let after = BackupService.MarkDTO(mark)
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-stale-history-\(UUID().uuidString).json")
        var history: TravelChangeHistoryStore? = TravelChangeHistoryStore(fileURL: file)
        let trips = SavedTripStore.shared.trips
        let entry = TravelChangeHistory.Entry(
            id: UUID(), date: .now, title: "Edit Berlin", before: [before], after: [after],
            tripsBefore: trips, tripsAfter: trips)
        history?.record(entry)
        mark.note = "A newer manual note"
        try context.save()
        let divergent = BackupService.MarkDTO(mark)

        XCTAssertThrowsError(try history?.undo(entry, marks: [mark], context: context))
        XCTAssertTrue(BackupService.MarkDTO(mark).isStorageEquivalent(to: divergent))
        XCTAssertEqual(history?.entries.map(\.id), [entry.id])
        history = nil
        await Task.yield()
    }

    @MainActor
    func testSmallQualityOfLifeProjectionsHaveExplicitBudgets() throws {
        guard BenchTiers.includes(.small) else { return }
        let marks = (0..<10_000).map { index in
            city(
                geonameID: String(2_000_000 + index / 2), name: "Place \(index / 2)",
                status: TravelStatus.allCases[(index / 2) % 3],
                source: index.isMultiple(of: 2) ? .manual : .photo)
        }
        let before = marks.map(BackupService.MarkDTO.init)
        var summaries: [PlaceProvenanceSummary] = []
        let provenance = Bench.measure(
            "qualityOfLife.provenance@small", op: "qualityOfLife.provenance",
            tier: .small, iterations: 10, batch: 1
        ) { summaries = PlaceProvenanceProjection.summaries(marks) }
        var documents: [GlobalSearchDocument] = []
        let indexBuild = Bench.measure(
            "qualityOfLife.searchIndex@small", op: "qualityOfLife.searchIndex",
            tier: .small, iterations: 10, batch: 1
        ) { documents = GlobalSearchIndex.build(marks: marks, trips: []) }
        var matches: [GlobalSearchDocument] = []
        let search = Bench.measure(
            "qualityOfLife.globalSearch@small", op: "qualityOfLife.globalSearch",
            tier: .small, iterations: 15, batch: 1
        ) { matches = GlobalSearchIndex.search("Place 4999", in: documents) }
        var plan: BulkPlaceEdit.Plan?
        let selected = Set(marks.prefix(2_000).map(\.id))
        let bulk = Bench.measure(
            "qualityOfLife.bulkPreview@small", op: "qualityOfLife.bulkPreview",
            tier: .small, iterations: 10, batch: 1
        ) {
            plan = try? BulkPlaceEdit.preview(
                rows: before, selectedIDs: selected,
                changes: BulkPlaceEdit.Changes(status: .lived))
        }
        let featureIDs = SettingsSafetyCatalog.searchableFeatures.map(\.id)
        var navigationChecksum = 0
        let navigation = Bench.measure(
            "settings.navigationLookup@small", op: "settings.navigationLookup",
            tier: .small, iterations: 15, batch: 1
        ) {
            for index in 0..<10_000 {
                navigationChecksum += SettingsNavigationCatalog.category(
                    containing: featureIDs[index % featureIDs.count])?.featureIDs.count ?? 0
            }
        }

        XCTAssertEqual(summaries.count, 5_000)
        XCTAssertFalse(matches.isEmpty)
        XCTAssertEqual(plan?.after.count, 2_000)
        XCTAssertGreaterThan(navigationChecksum, 0)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertLessThan(provenance.p95, 150)
        XCTAssertLessThan(indexBuild.p95, 200)
        XCTAssertLessThan(search.p95, 40)
        XCTAssertLessThan(bulk.p95, 80)
        XCTAssertLessThan(navigation.p95, 20)
    }

    @MainActor
    func testQualityOfLifeReadProjectionsStayBoundedAtLargeLibraryScale() {
        guard BenchTiers.includes(.stress) else { return }
        let marks = (0..<50_000).map { index in
            city(
                geonameID: String(1_000_000 + index / 2), name: "City \(index / 2)",
                status: TravelStatus.allCases[(index / 2) % 3],
                source: index.isMultiple(of: 2) ? .manual : .photo)
        }
        let before = marks.map(BackupService.MarkDTO.init)
        var provenanceCount = 0
        let provenance = Bench.measure(
            "qualityOfLife.provenance@stress", op: "qualityOfLife.provenance",
            tier: .stress, iterations: 5, batch: 1
        ) {
            provenanceCount = PlaceProvenanceProjection.summaries(marks).count
        }
        var index: [GlobalSearchDocument] = []
        let indexBuild = Bench.measure(
            "qualityOfLife.searchIndex@stress", op: "qualityOfLife.searchIndex",
            tier: .stress, iterations: 5, batch: 1
        ) { index = GlobalSearchIndex.build(marks: marks, trips: []) }
        var resultCount = 0
        let search = Bench.measure(
            "qualityOfLife.globalSearch@stress", op: "qualityOfLife.globalSearch",
            tier: .stress, iterations: 10, batch: 1
        ) {
            resultCount = GlobalSearchIndex.search("City 24999", in: index).count
        }
        var bulkPlan: BulkPlaceEdit.Plan?
        let selected = Set(marks.prefix(20_000).map(\.id))
        let bulk = Bench.measure(
            "qualityOfLife.bulkPreview@stress", op: "qualityOfLife.bulkPreview",
            tier: .stress, iterations: 5, batch: 1
        ) {
            bulkPlan = try? BulkPlaceEdit.preview(
                rows: before, selectedIDs: selected,
                changes: BulkPlaceEdit.Changes(status: .next))
        }
        var duplicateCandidates = 0
        var protectedSourceMatches = 0
        let health = Bench.measure(
            "qualityOfLife.dataHealth@stress", op: "qualityOfLife.dataHealth",
            tier: .stress, iterations: 5, batch: 1
        ) {
            let snapshot = DataHealthProjection.build(
                marks: marks, trips: [], inaccessiblePhotoCount: 0,
                pendingImportCount: 0, storageBytes: 0, backupDate: nil,
                iCloudSummary: "Available")
            duplicateCandidates = snapshot.duplicateCandidateCount
            protectedSourceMatches = snapshot.protectedSourceMatchCount
        }
        let featureIDs = SettingsSafetyCatalog.searchableFeatures.map(\.id)
        var navigationChecksum = 0
        let navigation = Bench.measure(
            "settings.navigationLookup@stress", op: "settings.navigationLookup",
            tier: .stress, iterations: 10, batch: 1
        ) {
            for index in 0..<250_000 {
                navigationChecksum += SettingsNavigationCatalog.category(
                    containing: featureIDs[index % featureIDs.count])?.featureIDs.count ?? 0
            }
        }

        XCTAssertEqual(provenanceCount, 25_000)
        XCTAssertGreaterThan(resultCount, 0)
        XCTAssertEqual(bulkPlan?.after.count, 20_000)
        XCTAssertEqual(duplicateCandidates, 0)
        XCTAssertEqual(protectedSourceMatches, 25_000)
        XCTAssertGreaterThan(navigationChecksum, 0)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertLessThan(provenance.p95, 500)
        XCTAssertLessThan(indexBuild.p95, 600)
        XCTAssertLessThan(search.p95, 100)
        XCTAssertLessThan(bulk.p95, 500)
        XCTAssertLessThan(health.p95, 1_200)
        XCTAssertLessThan(navigation.p95, 150)
    }
}
