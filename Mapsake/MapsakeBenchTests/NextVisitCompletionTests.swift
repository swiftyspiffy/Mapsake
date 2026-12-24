import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class NextVisitCompletionTests: XCTestCase {
    private let yesterday = Date.now.addingTimeInterval(-86_400 * 2)

    private func world(_ rows: [PlaceMark]) throws -> (ModelContext, MarkController) {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        context.autosaveEnabled = false
        rows.forEach { context.insert($0) }
        try context.save()
        let controller = MarkController()
        BenchWorld.retain(controller)
        controller.configure(context: context, profile: nil)
        return (context, controller)
    }

    private func plan(_ iso: String, kind: PlaceKind = .country, id: String? = nil) -> PlaceMark {
        PlaceMark(status: .next, kind: kind, gazetteerID: id ?? iso, name: iso,
                  countryISO2: iso, source: .manual, createdAt: yesterday, updatedAt: yesterday)
    }

    private func visit(_ iso: String, date: Date = .now) -> ResolvedLocale {
        ResolvedLocale(kind: .country, gazetteerID: iso, name: iso, countryISO2: iso,
                       regionCode: nil, continentCode: nil, lat: nil, lon: nil,
                       firstDate: date, lastDate: date, photoCount: 1)
    }

    func testPhotoVisitCompletesPortugalAndSiblingCountriesWithoutDeletingOtherPlans() throws {
        for iso in ["PT", "ES", "FR", "US"] {
            let next = plan(iso)
            let nextID = next.id
            let other = plan("JP")
            let pendingCity = plan(iso, kind: .city, id: "unvisited-city")
            let (context, controller) = try world([next, other, pendingCity])
            ImportEngine.merge([visit(iso)], into: context, existing: controller.marks, profile: nil)
            try context.save()
            controller.reload()
            XCTAssertFalse(controller.marks.contains { $0.id == nextID })
            XCTAssertTrue(controller.marks.contains { $0.id == other.id })
            XCTAssertTrue(controller.marks.contains { $0.id == pendingCity.id })
            XCTAssertTrue(controller.countryCodes(status: .visited).contains(iso))
        }
    }

    func testHistoricalPhotosAndFutureReturnPlansAreNotCompleted() throws {
        let next = plan("PT")
        let future = plan("ES")
        future.startDate = Date.now.addingTimeInterval(86_400 * 30)
        let (context, controller) = try world([next, future])
        ImportEngine.merge([visit("PT", date: yesterday.addingTimeInterval(-86_400)), visit("ES")],
                           into: context, existing: controller.marks, profile: nil)
        try context.save()
        controller.reload()
        XCTAssertTrue(controller.marks.contains { $0.id == next.id })
        XCTAssertTrue(controller.marks.contains { $0.id == future.id })
    }

    func testCompletionRollsBackWithFailedOrCancelledImportAndDoesNotExcludePhotos() throws {
        let originalBlacklist = RecordSettings.blacklist
        defer { RecordSettings.blacklist = originalBlacklist }
        let next = plan("PT")
        next.note = "Keep this plan if import fails"
        let (context, controller) = try world([next])
        ImportEngine.merge([visit("PT")], into: context, existing: controller.marks, profile: nil)
        context.rollback()
        controller.reload()
        XCTAssertEqual(controller.marks.count, 1)
        XCTAssertEqual(controller.marks.first?.id, next.id)
        XCTAssertEqual(controller.marks.first?.note, "Keep this plan if import fails")
        XCTAssertEqual(RecordSettings.blacklist, originalBlacklist)
    }

    func testManualVisitCompletesAllDuplicateNextRowsAndUndoRestoresPlans() throws {
        let first = plan("PT")
        first.note = "Original plan"
        let duplicate = plan("PT")
        let firstID = first.id, duplicateID = duplicate.id
        let (context, controller) = try world([first, duplicate])
        let country = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        controller.toggle(country, .visited)
        XCTAssertFalse(controller.marks.contains { $0.status == .next && $0.countryISO2 == "PT" })
        let entry = try XCTUnwrap(TravelChangeHistoryStore.shared.entries.first)
        XCTAssertTrue(entry.before.contains { $0.id == firstID && $0.note == "Original plan" })
        XCTAssertTrue(entry.before.contains { $0.id == duplicateID })
        try TravelChangeHistoryStore.shared.undo(entry, marks: controller.marks, context: context)
        controller.reload()
        XCTAssertTrue(controller.marks.contains { $0.id == firstID && $0.note == "Original plan" })
        XCTAssertTrue(controller.marks.contains { $0.id == duplicateID })
    }

    func testRemovingNextCountryClearsDescendantsAndAliasesWithoutExcludingVisitedImports() throws {
        let originalBlacklist = RecordSettings.blacklist
        defer { RecordSettings.blacklist = originalBlacklist }
        let country = plan("PT")
        let alias = plan("Portugal", kind: .city, id: "2267057")
        let other = plan("ES")
        let visited = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal",
                                countryISO2: "PT", note: "Keep visited writing", source: .imported)
        let (_, controller) = try world([country, alias, other, visited])
        controller.removeCountry(iso2: "pt", name: "Portugal", status: .next)
        XCTAssertEqual(Set(controller.marks.map(\.id)), Set([other.id, visited.id]))
        XCTAssertEqual(visited.note, "Keep visited writing")
        XCTAssertEqual(RecordSettings.blacklist, originalBlacklist)
    }

    func testNextToggleOffClearsEveryCountryRowIncludingChildren() throws {
        let country = plan("PT")
        let duplicate = plan("PT")
        let city = plan("PT", kind: .city, id: "2267057")
        let (_, controller) = try world([country, duplicate, city])
        controller.toggle(try XCTUnwrap(GazetteerService.shared.country(iso2: "PT")), .next)
        XCTAssertFalse(controller.countryCodes(status: .next).contains("PT"))
    }

    func testSameDayReturnPlanSurvivesAnEarlierVisit() throws {
        let next = plan("PT")
        next.createdAt = .now
        let (context, controller) = try world([next])
        ImportEngine.merge([visit("PT", date: next.createdAt.addingTimeInterval(-60))],
                           into: context, existing: controller.marks, profile: nil)
        try context.save()
        controller.reload()
        XCTAssertTrue(controller.marks.contains { $0.id == next.id })
        let derived = ImportEngine.PhotoMarkDerivation(coveredKeys: ["country:PT"],
            previouslyCoveredKeys: [], filtered: [visit("PT")], cachedAssetCount: 1)
        ImportEngine.applyPhotoMarks(derived, into: context, existing: controller.marks, profile: nil)
        try context.save()
        controller.reload()
        XCTAssertTrue(controller.marks.contains { $0.id == next.id }, "Filter rebuilds are not new visits")
    }

    func testUpgradeAndTestImportsCannotCompleteUserPlans() throws {
        let next = plan("PT")
        let (context, controller) = try world([next])
        ImportEngine.addMissingPhotoMarks([visit("PT")], into: context, existing: controller.marks, profile: nil)
        try context.save()
        controller.reload()
        XCTAssertTrue(controller.marks.contains { $0.id == next.id })
        ImportEngine.merge([visit("PT")], into: context, existing: controller.marks,
                           profile: nil, completePlans: false)
        try context.save()
        controller.reload()
        XCTAssertTrue(controller.marks.contains { $0.id == next.id })
    }

    func testManualCityVisitCompletesOnlyReachedHierarchyAndPersistsAcrossContexts() throws {
        let city = try XCTUnwrap(GazetteerService.shared.cityNamed("Lisbon", inCountry: "PT"))
        let nextCity = plan("PT", kind: .city, id: city.rawID)
        let nextCountry = plan("PT")
        let nextOtherCountry = plan("ES")
        let (context, controller) = try world([nextCity, nextCountry, nextOtherCountry])
        try controller.ensureMarkedAtomically(all: [city], .visited)
        let reopened = ModelContext(context.container)
        let rows = try reopened.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertFalse(rows.contains { $0.status == .next && $0.countryISO2 == "PT" })
        XCTAssertTrue(rows.contains { $0.id == nextOtherCountry.id })
        XCTAssertTrue(rows.contains { $0.status == .visited && $0.gazetteerID == city.rawID })
    }

    func testImportedNextDeletionNeverBlacklistsThePlace() {
        let mark = plan("PT")
        mark.source = .imported
        XCTAssertFalse(ImportExclusionDeletionPolicy.shouldCreateExclusion(deleting: mark, among: [mark]))
    }

    func testHistoricalAndUndatedStampsPreserveReturnPlans() throws {
        for date in [yesterday.addingTimeInterval(-86_400), nil] {
            let next = plan("PT")
            let (_, controller) = try world([next])
            let country = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
            controller.ensureMarked(all: [country], .visited, visitDate: date)
            XCTAssertTrue(controller.marks.contains { $0.id == next.id })
        }
    }

    func testReviewedNewPlaceCommandCompletesPlansAndLeavesExistingVisitWritingUntouched() throws {
        let next = plan("PT")
        let nextID = next.id
        let other = PlaceMark(status: .visited, kind: .country, gazetteerID: "ES", name: "Spain",
                              countryISO2: "ES", note: "Existing trip writing", source: .manual)
        let (context, controller) = try world([next, other])
        let country = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        let before = BackupService.MarkDTO(other)
        let created = try MarkController.insertNewPlacesAtomically([country], status: .visited,
            dateRange: nil, note: "New trip", existing: controller.marks, profile: nil, context: context)
        XCTAssertFalse(created.isEmpty)
        controller.reload()
        XCTAssertFalse(controller.marks.contains { $0.id == nextID })
        XCTAssertEqual(BackupService.MarkDTO(other), before)
    }

    func testPhotoVisitCompletesReachedAncestorsWithoutTouchingNeighboringRegion() throws {
        let city = try XCTUnwrap(GazetteerService.shared.cityNamed("Lisbon", inCountry: "PT"))
        let regionID = try XCTUnwrap(city.regionCode)
        let country = plan("PT")
        let region = plan("PT", kind: .region, id: regionID)
        let continent = plan("", kind: .continent, id: "EU")
        let neighboring = plan("PT", kind: .region, id: "PT.17")
        XCTAssertNotEqual(regionID, neighboring.gazetteerID)
        let (context, controller) = try world([country, region, continent, neighboring])
        let loc = ResolvedLocale(kind: .city, gazetteerID: city.rawID, name: city.name,
            countryISO2: "PT", regionCode: regionID, continentCode: "EU",
            lat: city.latitude, lon: city.longitude, firstDate: .now, lastDate: .now, photoCount: 1)
        ImportEngine.merge([loc], into: context, existing: controller.marks, profile: nil)
        try context.save()
        controller.reload()
        XCTAssertEqual(controller.marks.filter { $0.status == .next }.map(\.id), [neighboring.id])
    }
}
