import Foundation
import SwiftData
import XCTest
@testable import Mapsake

/// 1.19.4: the combined Atlas total counts only reached countries, and Remote AI Access trusts
/// places made before origin tracking when the library has no Google Drive history.
@MainActor
final class Release1194Tests: XCTestCase {
    private let preTracking = RemoteAIProvenance.trackingStarted.addingTimeInterval(-90 * 86_400)

    func testCombinedTotalCountsVisitedAndLivedButNeverNext() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let controller = MarkController(); controller.configure(context: container.mainContext, profile: nil)
        BenchWorld.retain(controller)
        func country(_ iso: String) throws -> GazetteerPlace { try XCTUnwrap(GazetteerService.shared.country(iso2: iso)) }
        controller.toggle(try country("FR"), .visited)
        controller.toggle(try country("DE"), .lived)
        controller.toggle(try country("FR"), .next)
        controller.toggle(try country("JP"), .next)
        controller.toggle(try country("BR"), .next)
        XCTAssertEqual(controller.reachedCountryCodes(), ["FR", "DE"])
        XCTAssertEqual(controller.countryCodes(status: .next), ["FR", "JP", "BR"])
        let app = AppState()
        XCTAssertEqual(app.countedCount(controller.reachedCountryCodes()), 2,
            "Wishlist countries must not inflate the countries reached or the share of the world")

        // The Passport's Combined lens agrees with the Atlas: Next is drawn but never counted.
        let passport = PassportPresentationBuilder(marks: controller, appState: app, lens: .combined,
            region: .world, year: nil, granularity: .city).build().data
        XCTAssertEqual(passport.countries, 2)
        XCTAssertEqual(passport.percent, app.worldPercent(["FR", "DE"]))
        XCTAssertEqual(passport.continents, 1)
        XCTAssertEqual(Set(passport.iso), ["FR", "DE", "JP", "BR"], "Next still appears on the combined map")
        XCTAssertEqual(passport.nextCount, 3)
        let europe = PassportPresentationBuilder(marks: controller, appState: app, lens: .combined,
            region: .europe,
            year: nil, granularity: .city).build().data
        XCTAssertEqual(europe.countries, 2)
        let southAmerica = PassportPresentationBuilder(marks: controller, appState: app, lens: .combined,
            region: .southAmerica,
            year: nil, granularity: .city).build().data
        XCTAssertEqual(southAmerica.countries, 0, "A continent with only wishlist countries has none reached")
    }

    private func mark(_ name: String, source: EntrySource = .manual, createdAt: Date) -> PlaceMark {
        PlaceMark(status: .visited, kind: .custom, gazetteerID: name.lowercased(), name: name,
            countryISO2: "DE", startDate: BenchFixtures.baseDate, source: source,
            createdAt: createdAt, updatedAt: createdAt)
    }

    func testPlacesMadeBeforeTrackingAreVerifiedOnlyWithoutGoogleHistory() throws {
        let container = BenchFixtures.makeInMemoryContainer(), context = container.mainContext
        let manual = mark("Old manual", createdAt: preTracking)
        let photo = mark("Old photo", source: .photo, createdAt: preTracking)
        let calendar = mark("Old calendar", source: .calendar, createdAt: preTracking)
        let unproven = mark("New unproven", createdAt: .now)
        let google = mark("Old Google place", createdAt: preTracking)
        for row in [manual, photo, calendar, unproven, google] { context.insert(row) }
        RemoteAIProvenance.record(before: [], after: [google], contribution: .google, context: context)
        try context.save()
        let records = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>())

        let trusted = try RemoteAIProvenance.Index(records: records, trustsPreTrackingRows: true)
        XCTAssertTrue(trusted.allows(manual)); XCTAssertTrue(trusted.allows(photo))
        XCTAssertFalse(trusted.allows(calendar), "Google Calendar rows keep the calendar source")
        XCTAssertFalse(trusted.allows(unproven), "Rows made after tracking began still need a receipt")
        XCTAssertFalse(trusted.allows(google), "A Google restriction always wins")

        let strict = try RemoteAIProvenance.Index(records: records, trustsPreTrackingRows: false)
        for row in [manual, photo, calendar, unproven, google] { XCTAssertFalse(strict.allows(row), row.name) }
        XCTAssertNotEqual(trusted.signature, strict.signature, "Snapshots republish when the rule changes")
    }

    func testARecordedGoogleDriveImportKeepsOlderPlacesPrivate() throws {
        let container = BenchFixtures.makeInMemoryContainer(), context = container.mainContext
        let photosOnly = RemoteAIProvenance.hasGoogleDriveHistory(context: context)
        XCTAssertEqual(photosOnly, PhotoMetadataStore.containsDriveMetadata())
        context.insert(PhotoImportBatch(photoCount: 4, note: ImportSource.photos.batchNote))
        try context.save()
        XCTAssertEqual(RemoteAIProvenance.hasGoogleDriveHistory(context: context), photosOnly,
            "An Apple Photos import is not Google history")
        context.insert(PhotoImportBatch(photoCount: 2, note: ImportSource.googleDrive([]).batchNote))
        try context.save()
        XCTAssertTrue(RemoteAIProvenance.hasGoogleDriveHistory(context: context))
        let old = mark("Old manual", createdAt: preTracking); context.insert(old); try context.save()
        let index = try RemoteAIProvenance.load(context: context)
        XCTAssertFalse(index.trustsPreTrackingRows)
        XCTAssertFalse(index.allows(old))
    }

    func testUnknownDataWithdrawsTrustButManualEditsKeepIt() throws {
        try XCTSkipIf(PhotoMetadataStore.containsDriveMetadata(), "The test host's photo cache holds Drive metadata")
        let container = BenchFixtures.makeInMemoryContainer(), context = container.mainContext
        let edited = mark("Edited by hand", createdAt: preTracking)
        let merged = mark("Merged from unknown data", createdAt: preTracking)
        context.insert(edited); context.insert(merged); try context.save()
        XCTAssertTrue(try RemoteAIProvenance.load(context: context).allows(edited))

        let editedBefore = BackupService.MarkDTO(edited)
        edited.note = "Added on this device"
        RemoteAIProvenance.record(before: [editedBefore], after: [edited], contribution: nil, context: context)
        let mergedBefore = BackupService.MarkDTO(merged)
        merged.note = "From a source that cannot be verified"
        RemoteAIProvenance.record(before: [mergedBefore], after: [merged], contribution: .unknown, context: context)
        try context.save()

        let index = try RemoteAIProvenance.load(context: context)
        XCTAssertTrue(index.allows(edited))
        XCTAssertFalse(index.allows(merged), "Unknown data must not inherit pre-tracking trust")
    }

    func testTripsMadeBeforeTrackingNeedEveryLinkedPlace() throws {
        let container = BenchFixtures.makeInMemoryContainer(), context = container.mainContext
        let old = mark("Old stop", createdAt: preTracking), new = mark("Unproven stop", createdAt: .now)
        context.insert(old); context.insert(new); try context.save()
        let index = try RemoteAIProvenance.Index(
            records: try context.fetch(FetchDescriptor<SyncedConfigurationRecord>()), trustsPreTrackingRows: true)
        let eligible = Set([old, new].filter { index.allows($0) }.map(\.id))
        XCTAssertEqual(eligible, [old.id])
        let complete = SavedTrip(stopIDs: [old.id], title: "Old journey", createdAt: preTracking, updatedAt: preTracking)
        let mixed = SavedTrip(stopIDs: [old.id, new.id], title: "Mixed journey", createdAt: preTracking, updatedAt: preTracking)
        let recent = SavedTrip(stopIDs: [old.id], title: "Recent journey")
        XCTAssertTrue(index.allows(complete, markIDs: eligible))
        XCTAssertFalse(index.allows(mixed, markIDs: eligible))
        XCTAssertFalse(index.allows(recent, markIDs: eligible))
        XCTAssertEqual(RemoteAIProvenance.ruleRevision, 3)
    }

    func testWhatsNewLeadsWithTheBriefTripPlanAndTotalsSection() throws {
        // 1.20.0 starts its own card; the 1.19.4 section stays first in the retained 1.19 history.
        let release119 = WhatsNew.releases.filter { $0.id == "1.19" }
        let newest = try XCTUnwrap(release119.first?.patches.first)
        XCTAssertEqual(newest.version, "1.19.4")
        XCTAssertEqual(newest.items.map(\.title),
                       [String(localized: "Easier trip planning"), String(localized: "Clearer totals")])
        for item in newest.items {
            XCTAssertLessThanOrEqual(item.detail.count, 110, "Keep What's New items short: \(item.title)")
            XCTAssertFalse(item.detail.contains("\u{2014}"))
        }
        XCTAssertEqual(release119.dropFirst().compactMap(\.patchVersion), ["1.19.1", "1.19.0"])
    }
}
