import XCTest
import MapKit
@testable import Mapsake

@MainActor
final class TimeZoneAtlas1122Tests: XCTestCase {
    func testMapOverlayRefreshSignatureIncludesOpacityForEveryPalette() {
        let palettes: [WritableKeyPath<MapKitAtlasView, [String: UIColor]>] = [
            \.timeZoneColors, \.colorByCountry, \.colorByState, \.parkBoundaryColors,
        ]
        for palette in palettes {
            var map = MapKitAtlasView()
            map[keyPath: palette] = ["fixture": UIColor.systemBlue.withAlphaComponent(0.9)]
            let before = map.overlaySignature
            map[keyPath: palette] = ["fixture": UIColor.systemBlue.withAlphaComponent(0.12)]
            XCTAssertNotEqual(map.overlaySignature, before,
                              "Opacity-only changes must invalidate the real map, not just labels")
            let after = map.overlaySignature
            map[keyPath: palette] = ["fixture": UIColor.systemBlue.withAlphaComponent(0.12)]
            XCTAssertEqual(map.overlaySignature, after, "Unchanged colors must not rebuild overlays")
        }
    }

    func testActualMapRendererKeepsOffsetSelectionContrast() throws {
        let renderer = MKMultiPolygonRenderer(multiPolygon: MKMultiPolygon([]))
        let base = UIColor.systemBlue
        for alpha: CGFloat in [1, 0.9, 0.12] {
            MapKitAtlasView.Coordinator.applyTimeZoneStyle(renderer, color: base.withAlphaComponent(alpha))
            XCTAssertEqual(try XCTUnwrap(renderer.fillColor).cgColor.alpha, 0.84 * alpha, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(renderer.strokeColor).cgColor.alpha, 0.30 * alpha, accuracy: 0.001)
        }
    }

    func testOffsetHighlightAndFavoriteOrderingBenchmarks() {
        let zones = TimeZone.knownTimeZoneIdentifiers.map { TimeZoneGeometry(id: $0, rings: [], bounds: []) }
        let date = Date(timeIntervalSince1970: 1_751_328_000)
        Bench.measure("atlas.timeZoneHighlight@small", tier: .small, iterations: 10) {
            let colors = AtlasTimeZoneEngine.colors(zones: zones, at: date, selectedOffsetMinutes: 120)
            XCTAssertEqual(colors.count, zones.count)
            XCTAssertEqual(colors["Europe/Berlin"]?.cgColor.alpha ?? 0, 0.9, accuracy: 0.001)
            XCTAssertEqual(colors["Asia/Tokyo"]?.cgColor.alpha ?? 0, 0.12, accuracy: 0.001)
        }
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == .small ? 100 : tier == .medium ? 1_000 : 10_000
            let clocks = (0..<count).map {
                WorldClockEntry(markID: nil, gazetteerID: "\($0)", name: "City \($0)", countryISO2: "DE",
                    timeZone: TimeZone(secondsFromGMT: 0)!, latitude: 0, longitude: 0)
            }
            let favorites = clocks.suffix(10).map(\.id)
            Bench.measure("atlas.favoriteClocks@\(tier.rawValue)", tier: tier, iterations: 10) {
                let ordered = AtlasTimeZoneEngine.orderedClocks(clocks, favorites: favorites,
                    favoritesFirst: true, selectedCityID: nil, locale: Locale(identifier: "de_DE"))
                XCTAssertEqual(Set(ordered.prefix(10).map(\.id)), Set(favorites))
                XCTAssertEqual(ordered.count, count)
            }
        }
    }

    func testSelectedOffsetHighlightsAllMatchingZonesIncludingFractionalOffsetsAndDST() throws {
        let winter = Date(timeIntervalSince1970: 1_735_776_000)
        let summer = Date(timeIntervalSince1970: 1_751_328_000)
        for date in [winter, summer] {
            for identifier in ["Europe/Berlin", "Europe/Rome", "Asia/Kathmandu", "Australia/Adelaide", "Pacific/Chatham", "America/St_Johns"] {
                let zone = try XCTUnwrap(TimeZone(identifier: identifier))
                let offset = zone.secondsFromGMT(for: date) / 60
                XCTAssertTrue(AtlasTimeZoneEngine.matchesOffset(identifier, offsetMinutes: offset, at: date))
                XCTAssertFalse(AtlasTimeZoneEngine.matchesOffset(identifier, offsetMinutes: offset + 60, at: date))
            }
        }
        XCTAssertFalse(AtlasTimeZoneEngine.matchesOffset("not/a/zone", offsetMinutes: 0, at: winter))
    }

    func testAtlasClockOrderingSupportsFavoritesAlphabeticalAndExplicitMapSelection() {
        let zone = TimeZone(secondsFromGMT: 0)!
        let entries = ["Alpha", "Beta", "Gamma"].map {
            WorldClockEntry(markID: nil, gazetteerID: $0, name: $0, countryISO2: "DE", timeZone: zone, latitude: 0, longitude: 0)
        }
        XCTAssertEqual(AtlasTimeZoneEngine.orderedClocks(entries, favorites: ["Gamma"], favoritesFirst: true,
            selectedCityID: nil, locale: Locale(identifier: "de_DE")).map(\.id), ["Gamma", "Alpha", "Beta"])
        XCTAssertEqual(AtlasTimeZoneEngine.orderedClocks(entries, favorites: ["Gamma"], favoritesFirst: false,
            selectedCityID: nil, locale: Locale(identifier: "de_DE")).map(\.id), ["Alpha", "Beta", "Gamma"])
        XCTAssertEqual(AtlasTimeZoneEngine.orderedClocks(entries, favorites: ["Gamma"], favoritesFirst: true,
            selectedCityID: "Beta", locale: Locale(identifier: "de_DE")).map(\.id), ["Beta", "Gamma", "Alpha"])
        XCTAssertEqual(entries.map(\.id), ["Alpha", "Beta", "Gamma"])
    }
}
