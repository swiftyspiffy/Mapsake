import XCTest
import SwiftData
@testable import Mapsake

@MainActor final class AtlasMovement138Tests: XCTestCase {
    func testAirportParentsResolveAnchorageSiblingsAndBorderAirports() throws {
        let gaz = GazetteerService.shared
        for (iata, cityID, region, country) in [
            ("ANC", "5879400", "US.AK", "US"), ("FAI", "5861897", "US.AK", "US"),
            ("JNU", "5554072", "US.AK", "US"), ("SEA", "5809844", "US.WA", "US"),
            ("JFK", "5128581", "US.NY", "US"), ("GVA", "2660646", "CH.GE", "CH")
        ] {
            let airport = try XCTUnwrap(gaz.airport(iata: iata))
            let city = try XCTUnwrap(gaz.city(forAirport: airport), iata)
            XCTAssertEqual(city.rawID, cityID, iata)
            let parents = MarkController.resolvedAncestors(of: airport)
            XCTAssertTrue(parents.contains { $0.kind == .city && $0.rawID == cityID }, iata)
            XCTAssertTrue(parents.contains { $0.kind == .region && $0.rawID == region }, iata)
            XCTAssertTrue(parents.contains { $0.kind == .country && $0.rawID == country }, iata)
            XCTAssertTrue(parents.filter { $0.kind != .continent }.allSatisfy { $0.countryISO2 == country }, iata)
        }
        let border = try XCTUnwrap(gaz.airport(iata: "BSL"))
        let borderCity = try XCTUnwrap(gaz.city(forAirport: border))
        XCTAssertEqual(borderCity.countryISO2, "FR", "A cross-border served-city name cannot mark a foreign parent")
        XCTAssertNotEqual(borderCity.rawID, "2661604", "Basel is in Switzerland, while this airport is in France")
        XCTAssertEqual(gaz.city(forAirport: try XCTUnwrap(gaz.airport(icao: "PANC")))?.rawID, "5879400")
        XCTAssertNil(gaz.city(forAirport: try XCTUnwrap(gaz.country(iso2: "US"))))
    }

    func testInlineAirportMarkingIsAdditiveIdempotentAndPreservesExistingParentData() throws {
        let oldBlacklist = RecordSettings.blacklist
        defer { RecordSettings.blacklist = oldBlacklist }
        let gaz = GazetteerService.shared
        let airport = try XCTUnwrap(gaz.airport(iata: "ANC"))
        for status in TravelStatus.allCases {
            let container = BenchFixtures.makeInMemoryContainer()
            let context = container.mainContext
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            let country = PlaceMark(status: status, kind: .country, gazetteerID: "US", name: "United States",
                countryISO2: "US", startDate: date, endDate: date, note: "Keep parent", presenceDays: [date], source: .imported)
            context.insert(country); try context.save()
            let controller = MarkController(); controller.configure(context: context, profile: nil)
            BenchWorld.retain((container, controller))
            let before = BackupService.MarkDTO(country)
            try controller.ensureMarkedAtomically(all: [airport], status)
            for (kind, id) in [(PlaceKind.airport, "ANC"), (.city, "5879400"), (.region, "US.AK"), (.country, "US")] {
                XCTAssertTrue(controller.marks.contains { $0.kind == kind && $0.gazetteerID == id && $0.status == status })
            }
            XCTAssertEqual(BackupService.MarkDTO(country), before)
            let all = controller.marks.map(BackupService.MarkDTO.init)
            try controller.ensureMarkedAtomically(all: [airport], status)
            XCTAssertEqual(controller.marks.map(BackupService.MarkDTO.init), all)
            XCTAssertEqual(controller.mark(for: airport, status: status)?.gazetteerID, "ANC")
        }
    }

    func testPlaceLookupTracksSameCountChangesAndKeepsExactRepeatedVisitIdentity() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let city = try XCTUnwrap(GazetteerService.shared.cityNamed("Anchorage", inCountry: "US"))
        let first = PlaceMark(status: .visited, kind: .city, gazetteerID: city.rawID, name: city.name, countryISO2: "US", note: "First visit")
        let second = PlaceMark(status: .visited, kind: .city, gazetteerID: city.rawID, name: city.name, countryISO2: "US", note: "Second visit")
        context.insert(first); context.insert(second); try context.save()
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        BenchWorld.retain((container, controller))
        XCTAssertEqual(controller.mark(for: city, status: .visited, preferredID: first.id)?.note, "First visit")
        first.status = .lived; try context.save(); controller.reload()
        XCTAssertNil(controller.mark(for: city, status: .visited, preferredID: first.id))
        XCTAssertEqual(controller.mark(for: city, status: .visited)?.id, second.id)
        XCTAssertEqual(controller.mark(for: city, status: .lived)?.id, first.id)
        let firstID = first.id
        context.delete(first); try context.save(); controller.reload()
        XCTAssertNil(controller.mark(for: city, status: .lived))
        XCTAssertNil(controller.mark(for: city, status: .visited, preferredID: firstID))
        XCTAssertEqual(controller.mark(for: city, status: .visited)?.id, second.id)
        XCTAssertEqual(second.note, "Second visit")
    }

    func testSearchSelectionKeepsCanonicalPlaceAndCameraForAllFourKindsWithoutWriting() throws {
        let gaz = GazetteerService.shared
        let places = [try XCTUnwrap(gaz.airport(iata: "ANC")), try XCTUnwrap(gaz.cityNamed("Anchorage", inCountry: "US")),
                      try XCTUnwrap(gaz.region(code: "US.AK")), try XCTUnwrap(gaz.country(iso2: "US"))]
        let container = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(container)
        for place in places {
            let selection = try XCTUnwrap(AtlasNavigationSearchEngine.selection(for: place))
            XCTAssertEqual(selection.place, place)
            XCTAssertEqual(selection.latitude, place.latitude)
            XCTAssertEqual(selection.longitude, place.longitude)
            XCTAssertGreaterThan(selection.cameraDistance, 0)
            XCTAssertNil(selection.featuredDestinationID)
        }
        for (code, airportID) in [("ANC", "ANC"), ("panc", "ANC"), ("FAI", "FAI"), ("JFK", "JFK"), ("EGLL", "LHR"), ("BSL", "BSL")] {
            let first = try XCTUnwrap(AtlasNavigationSearchEngine.results(for: code).first)
            XCTAssertEqual(first.recentPlace.kind, .airport, code)
            XCTAssertEqual(first.selection.place?.rawID, airportID, code)
            let canonical = try XCTUnwrap(gaz.airport(iata: airportID))
            XCTAssertEqual(first.recentPlace.name, canonical.name, code)
            XCTAssertEqual(first.recentPlace.countryISO2, canonical.countryISO2, code)
            XCTAssertEqual(first.recentPlace.latitude, canonical.latitude, code)
            XCTAssertTrue(first.recentPlace.subtitle.contains(airportID), code)
            XCTAssertEqual(first.selection.place, first.recentPlace, code)
            XCTAssertEqual(gaz.search(code, limit: 1).first?.rawID, airportID, code)
        }
        for name in ["Lima", "Nice", "Pau"] {
            XCTAssertEqual(gaz.search(name, limit: 1).first?.kind, .city,
                "An exact city name must stay ahead of an ambiguous airport code: \(name)")
        }
        XCTAssertFalse(container.mainContext.hasChanges)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<PlaceMark>()), 0)
    }

    private func leg(_ hour: Int, mode: MovementMode, steps: Int? = nil, name: String? = nil) -> MovementLeg {
        let start = Date(timeIntervalSince1970: 1_767_225_600 + Double(hour) * 3600) // 2026-01-01 UTC
        let end = start.addingTimeInterval(3600)
        let points = (0...6).map { MovementSample(date: start.addingTimeInterval(Double($0) * 600), latitude: 61, longitude: -149 + Double($0) * 0.001, accuracy: 5, mode: mode) }
        let measure = MovementMeasure(start: start, end: end, offset: 0, mode: mode,
            meters: mode == .stationary ? 0 : 1000, seconds: 3600, ascent: 0, steps: steps, gap: false)
        return MovementLeg(deviceID: "phone:fixture", start: start, end: end, mode: mode,
            points: points, meters: measure.meters, seconds: measure.seconds, steps: steps, name: name, measures: [measure])
    }

    func testSharedMovementScopeClipsRoutesAndTotalsWithoutChangingHistory() throws {
        let walk = leg(9, mode: .walking, steps: 1000, name: "Harbor walk")
        let train = leg(10, mode: .train, name: "Airport train")
        var excluded = leg(11, mode: .cycling, steps: 700); excluded.excluded = true
        var gap = leg(12, mode: .walking, steps: 900); gap.gap = true
        let source = [walk, train, excluded, gap]
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let before = try source.map { try encoder.encode($0.measures) }
        let filter = MovementTimeFilter(start: walk.start.addingTimeInterval(1800), end: gap.end, hour: 9, zone: 2)
        let selection = MovementExploreProjection.make(source, filter: filter, mode: .walking, query: "Harbor", names: [:])
        XCTAssertEqual(selection.legs.count, 1)
        XCTAssertEqual(selection.summary.meters, 500, accuracy: 0.001)
        XCTAssertEqual(selection.summary.activeSeconds, 1800, accuracy: 0.001)
        XCTAssertEqual(selection.summary.steps, 500)
        XCTAssertEqual(selection.names[try XCTUnwrap(selection.legs.first).id], "Harbor walk")
        XCTAssertTrue(selection.legs.flatMap(\.points).allSatisfy { $0.date >= filter.start && $0.date <= filter.end })
        XCTAssertEqual(selection.dashboard.recentRoute?.mode, .walking)
        let all = MovementExploreProjection.make(source, filter: .init(start: walk.start, end: gap.end), mode: nil, query: "", names: [:])
        XCTAssertEqual(all.summary.meters, 2000, accuracy: 0.001)
        XCTAssertEqual(all.summary.steps, 1000)
        XCTAssertEqual(all.summary.transportMeters[.train], 1000)
        XCTAssertEqual(try source.map { try encoder.encode($0.measures) }, before)
    }

    func testMovementNameFilterUsesResolvedPrivateNamesAndEmptyScopeKeepsStepsMissing() {
        let stop = leg(9, mode: .stationary), train = leg(10, mode: .train)
        let filter = MovementTimeFilter(start: stop.start, end: train.end)
        let selected = MovementExploreProjection.make([stop,train], filter: filter, mode: nil,
            query: "home", names: [stop.id: "Home"])
        XCTAssertEqual(selected.legs.count, 1); XCTAssertEqual(selected.summary.stops, 1)
        XCTAssertEqual(selected.summary.stoppedSeconds, 3600); XCTAssertNil(selected.summary.steps)
        XCTAssertEqual(selected.names[stop.id], "Home")
        let empty = MovementExploreProjection.make([stop,train], filter: filter, mode: .walking, query: "", names: [:])
        XCTAssertTrue(empty.legs.isEmpty); XCTAssertNil(empty.summary.steps)
        XCTAssertNil(empty.dashboard.recentRoute); XCTAssertTrue(empty.dashboard.recentStops.isEmpty)
    }

    func testMidnightSelectionKeepsEveryStepAndDoesNotAppendAnEmptyDay() {
        let walk = leg(23, mode: .walking, steps: 1001)
        let selection = MovementExploreProjection.make([walk],
            filter: .init(start: walk.start, end: walk.end), mode: nil, query: "", names: [:])
        XCTAssertEqual(selection.summary.steps, 1001)
        XCTAssertEqual(selection.dashboard.days.compactMap(\.steps).reduce(0, +), 1001)
        XCTAssertEqual(selection.dashboard.days.last?.steps, 1001)
    }

    func testMovementSharedProjectionPerformance() throws {
        for (tier, count) in [(BenchFixtures.Tier.small, 100), (.medium, 1000), (.stress, 5000)] where BenchTiers.includes(tier) {
            let source = (0..<count).map { leg($0, mode: $0.isMultiple(of: 2) ? .walking : .train, steps: 1200) }
            let filter = MovementTimeFilter(start: source[0].start, end: source[count - 1].end, hour: 9, zone: 2)
            try Bench.measure("movement.exploreProjection@\(tier.rawValue)", op: "movement.exploreProjection", tier: tier, iterations: 5) {
                let selected = MovementExploreProjection.make(source, filter: filter, mode: nil, query: "", names: [:])
                XCTAssertFalse(selected.legs.isEmpty)
                XCTAssertGreaterThan(selected.summary.meters, 0)
            }
        }
    }
}
