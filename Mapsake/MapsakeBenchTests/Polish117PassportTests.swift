import XCTest
import SwiftData
@testable import Mapsake

@MainActor final class Polish117PassportTests: XCTestCase {
    private func defaults() -> (UserDefaults, String) {
        let suite = "mapsake-polish-" + UUID().uuidString
        return (UserDefaults(suiteName: suite)!, suite)
    }
    private func place(_ index: Int) -> GazetteerPlace {
        GazetteerPlace(rawID: String(index), kind: .city, name: "City \(index)", subtitle: "", countryISO2: "FR",
            regionCode: nil, continentCode: "EU", latitude: 48, longitude: 2)
    }

    func testLayoutDeduplicatesPinsHidesAndPreservesFutureSectionsThroughReset() throws {
        var layout = try JSONDecoder().decode(PassportLayout.self,
            from: Data(#"{"order":["ratings","future","ratings","map"],"hidden":["map","future"],"pinned":["goals","future"]}"#.utf8))
        XCTAssertEqual(layout.arranged.first, .goals)
        XCTAssertEqual(layout.arranged.count, PassportSectionID.allCases.count)
        XCTAssertFalse(layout.visible.contains(.map))
        XCTAssertEqual(layout.visible.filter { $0 == .ratings }.count, 1)
        layout.reorder(Array(layout.arranged.reversed()))
        XCTAssertTrue(layout.order.contains("future"))
        layout.restoreDefaults()
        XCTAssertEqual(layout.visible, PassportSectionID.allCases)
        XCTAssertEqual(layout.hidden, ["future"])
        XCTAssertEqual(layout.pinned, ["future"])
        XCTAssertEqual(try JSONDecoder().decode(PassportLayout.self, from: JSONEncoder().encode(layout)), layout)
    }

    func testCompletedExpiredAndArchivedGoalsRemainInHistoryAndRepeatStartsFresh() throws {
        let container = MapsakeApp.makeInMemoryContainer()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let mark = PlaceMark(status: .visited, kind: .country, gazetteerID: "FR", name: "France")
        mark.startDate = now.addingTimeInterval(-100)
        let active = TravelGoal(title: "Active", kind: "country", target: 2, startDate: now.addingTimeInterval(-1000),
            endDate: now.addingTimeInterval(1000), baseline: [])
        var done = active; done.id = UUID(); done.target = 1
        var expired = active; expired.id = UUID(); expired.endDate = now.addingTimeInterval(-10)
        var archived = active; archived.id = UUID(); archived.archivedAt = now
        for goal in [active, done, expired, archived] {
            try TravelPersonalization.write(JSONEncoder().encode(goal), key: TravelPersonalization.goalKey(goal.id),
                container: container, recordHistory: false)
        }
        let snapshot = PersonalPassportSnapshot.build(records: try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>()), marks: [mark], now: now)
        XCTAssertEqual(snapshot.goals.map(\.id), [active.id])
        XCTAssertEqual(Set(snapshot.historicalGoals.map(\.state)), [.completed, .expired, .archived])
        let repeated = try archived.repeated(marks: [mark], now: now)
        XCTAssertNotEqual(repeated.id, archived.id)
        XCTAssertEqual(repeated.title, archived.title)
        XCTAssertNil(repeated.archivedAt)
        XCTAssertEqual(repeated.baseline, ["FR"])
        XCTAssertEqual(repeated.progress([mark]), 0)
        XCTAssertEqual(archived.archivedAt, now)
    }

    func testRecentDestinationsAreSharedBoundedDeduplicatedAndRecoverAcrossRestart() {
        let (prefs, suite) = defaults(); defer { prefs.removePersistentDomain(forName: suite) }
        let history = RecentDestinationStore(defaults: prefs)
        for n in 0..<30 { history.remember(place(n)) }
        history.remember(place(15))
        XCTAssertEqual(history.places.count, 20)
        XCTAssertEqual(history.places.first?.rawID, "15")
        XCTAssertEqual(Set(history.places.map(\.id)).count, 20)
        let reopened = RecentDestinationStore(defaults: prefs)
        XCTAssertEqual(reopened.places, history.places)
        reopened.clear()
        XCTAssertTrue(RecentDestinationStore(defaults: prefs).places.isEmpty)
        prefs.set(Data("future".utf8), forKey: RecentDestinationStore.key)
        let unreadable = RecentDestinationStore(defaults: prefs)
        unreadable.remember(place(1))
        XCTAssertEqual(prefs.data(forKey: RecentDestinationStore.key), Data("future".utf8))
        unreadable.clear(); unreadable.remember(place(1))
        XCTAssertEqual(unreadable.places.count, 1)
    }

    func testFailedFriendChecksKeepLastSuccessfulEvidenceAndDoNotInventTravelDates() throws {
        let (prefs, suite) = defaults(); defer { prefs.removePersistentDomain(forName: suite) }
        let id = UUID(), published = Date(timeIntervalSince1970: 100), checked = Date(timeIntervalSince1970: 200)
        FriendCheckReceipt.record(id, publishedAt: published, success: true, now: checked, defaults: prefs)
        FriendCheckReceipt.record(id, publishedAt: nil, success: false, now: checked.addingTimeInterval(60), defaults: prefs)
        let receipt = FriendCheckReceipt.read(id, defaults: prefs)
        XCTAssertEqual(receipt.publishedAt, published); XCTAssertEqual(receipt.checkedAt, checked)
        XCTAssertEqual(receipt.failedAt, checked.addingTimeInterval(60))
        let old = FriendActivity(friendShareCode: "fixture", friendName: "Friend", colorHue: 0.5, detectedAt: checked)
        let decoded = try JSONDecoder().decode(FriendActivity.self, from: JSONEncoder().encode(old))
        XCTAssertNil(decoded.visitStart); XCTAssertNil(decoded.visitEnd)
        FriendCheckReceipt.reset(defaults: prefs)
        XCTAssertNil(FriendCheckReceipt.read(id, defaults: prefs).checkedAt)
    }

    func testShareOptionsRememberEachCardFamilyAndExactPixelFormats() throws {
        let (prefs, suite) = defaults(); defer { prefs.removePersistentDomain(forName: suite) }
        var goal = ShareExportOptions.load(family: "goals", initialLight: false, defaults: prefs)
        goal.format = .story; goal.light = true; goal.content = ShareContentOptions(name: false, places: false, dates: false)
        goal.save(family: "goals", defaults: prefs)
        XCTAssertEqual(ShareExportOptions.load(family: "goals", initialLight: false, defaults: prefs), goal)
        XCTAssertTrue(ShareExportOptions.load(family: "ratings", initialLight: false, defaults: prefs).content.name)
        XCTAssertEqual(ShareImageFormat.allCases.map(\.pixelWidth), [1080,1080,1080])
        XCTAssertEqual(ShareImageFormat.allCases.map(\.pixelHeight), [1080,1350,1920])
        XCTAssertEqual(try JSONDecoder().decode(ShareExportOptions.self, from: JSONEncoder().encode(goal)), goal)
    }

    func testAtlasRecentsRetainPlaceIdentityAndFeaturedCameraSelection() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Shared history assertions require a disposable test account")
        let sharedBefore = RecentDestinationStore.shared.places
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "atlas-recents-" + UUID().uuidString))
        defer { defaults.removeObject(forKey: RecentDestinationStore.key) }
        let store = RecentDestinationStore(defaults: defaults)
        for (query, featured) in [("Kyoto", false), ("Berlin", false), ("Tokyo", false),
                                  ("Yellowstone", true), ("Banff", true), ("Fiordland", true)] {
            let result = try XCTUnwrap(AtlasNavigationSearchEngine.results(for: query).first {
                ($0.selection.featuredDestinationID != nil) == featured
            })
            store.remember(result.recentPlace)
            let reopened = RecentDestinationStore(defaults: defaults)
            let place = try XCTUnwrap(reopened.places.first)
            XCTAssertEqual(place.id, result.recentPlace.id)
            XCTAssertEqual(AtlasNavigationSearchEngine.selection(for: place), result.selection)
        }
        let invalid = GazetteerPlace(rawID: "invalid", kind: .custom, name: "Invalid", subtitle: "",
            countryISO2: nil, regionCode: nil, continentCode: nil, latitude: 200, longitude: 0)
        XCTAssertNil(AtlasNavigationSearchEngine.selection(for: invalid))
        _ = AtlasNavigationSearchEngine.results(for: "Paris")
        XCTAssertEqual(RecentDestinationStore.shared.places, sharedBefore,
            "Searching alone must never add a destination to the actual shared history")
    }

    func testRecentSelectionPerformance() throws {
        let (prefs, suite) = defaults(); defer { prefs.removePersistentDomain(forName: suite) }
        let history = RecentDestinationStore(defaults: prefs)
        for n in 0..<20 { history.remember(place(n)) }
        try Bench.measure("destinations.remember@small", op: "destinations.remember", tier: .small, iterations: 5) {
            history.remember(place(7))
            XCTAssertEqual(history.places.first?.rawID, "7")
        }
    }
}
