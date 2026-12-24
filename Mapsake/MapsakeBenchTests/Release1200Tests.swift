import Foundation
import XCTest
@testable import Mapsake

/// 1.20.0: every small airport with an IATA code joins the bundled gazetteer. Photos and other
/// nearby coordinates infer only large, medium and scheduled small airports.
/// Feedback (build 153): "The Lüdao airport (GNI) in Lüdao Township Taitung, also known as Green
/// Island is missing." OurAirports lists it as a small airport without scheduled service, and the
/// gazetteer only kept large and medium airports.
@MainActor
final class Release1200Tests: XCTestCase {
    private let gazetteer = GazetteerService.shared

    private func airport(_ iata: String, file: StaticString = #filePath, line: UInt = #line) throws -> GazetteerPlace {
        try XCTUnwrap(gazetteer.airport(iata: iata), "\(iata) is missing", file: file, line: line)
    }

    private func searchAirports(_ query: String) -> [String] {
        gazetteer.search(query, limit: 40).filter { $0.kind == .airport }.map(\.rawID)
    }

    func testReportedGreenIslandAirportIsBundledAndFoundByEveryName() throws {
        let gni = try airport("GNI")
        XCTAssertEqual(gni.name, "Lüdao Airport")
        XCTAssertEqual(gni.countryISO2, "TW")
        XCTAssertEqual(try XCTUnwrap(gni.latitude), 22.6739, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(gni.longitude), 121.4660, accuracy: 0.01)
        XCTAssertEqual(gazetteer.airport(icao: "RCGI")?.rawID, "GNI")
        for query in ["GNI", "RCGI", "Lüdao", "Ludao", "Lyudao", "Green Island"] {
            XCTAssertTrue(searchAirports(query).contains("GNI"), "\(query) should find Lüdao Airport")
        }
        XCTAssertEqual(searchAirports("GNI").first, "GNI", "An exact IATA code ranks its airport first")
        // Flight tools draw the real scheduled route from Taitung.
        let route = FlightDistanceProjection.route(
            airports: [try XCTUnwrap(FlightDistanceProjection.airport(iata: "TTT")),
                       try XCTUnwrap(FlightDistanceProjection.airport(iata: "GNI"))], roundTrip: false)
        XCTAssertEqual(route.legs.count, 1)
        XCTAssertTrue(FlightDistanceProjection.search("Green Island").contains { $0.iata == "GNI" })
    }

    func testSiblingTaiwanIslandAirportsWithTheSameSourceGapAreBundled() throws {
        // Daily Air's other island fields that OurAirports also marks unscheduled.
        for (iata, name) in [("CMJ", "Qimei Airport"), ("WOT", "Wang'an Airport")] {
            let place = try airport(iata)
            XCTAssertEqual(place.name, name)
            XCTAssertEqual(place.countryISO2, "TW")
        }
        XCTAssertTrue(searchAirports("Cimei").contains("CMJ"))
        XCTAssertTrue(searchAirports("Wangan").contains("WOT"))
        // Island airports that were already bundled stay put.
        for iata in ["KYD", "MZG", "KNH", "LZN", "MFK", "TTT"] { _ = try airport(iata) }
    }

    func testScheduledSmallAirportsElsewhereJoinAndMatchNearbyPhotos() throws {
        // The general rule, not a Taiwan exception: remote scheduled fields on several continents.
        let scheduled: [(iata: String, country: String)] = [
            ("HAA", "NO"), ("RET", "NO"), ("LPS", "US"), ("KVL", "US"), ("YHK", "CA"), ("ONG", "AU"),
        ]
        for expected in scheduled {
            let place = try airport(expected.iata)
            XCTAssertEqual(place.countryISO2, expected.country)
            let lat = try XCTUnwrap(place.latitude), lon = try XCTUnwrap(place.longitude)
            XCTAssertEqual(gazetteer.nearestAirport(lat: lat, lon: lon)?.rawID, expected.iata)
        }
    }

    func testUnscheduledSmallFieldsAreSearchableButNeverInferredFromNearbyPlaces() throws {
        // A military-only island strip, private aerodromes and a regional field without airline
        // service: findable and markable by hand, never recorded from a photo, calendar event or stamp.
        let unscheduled: [(iata: String, name: String, country: String)] = [
            ("DSX", "Dongsha Island (Pratas Island) Airport", "TW"), ("BBP", "Bembridge Airport", "GB"),
            ("ORM", "Sywell Aerodrome", "GB"), ("GBA", "Cotswold Airport", "GB"),
            ("AAF", "Apalachicola Regional Airport", "US"),
        ]
        for expected in unscheduled {
            let place = try airport(expected.iata)
            XCTAssertEqual(place.name, expected.name)
            XCTAssertEqual(place.countryISO2, expected.country)
            XCTAssertTrue(searchAirports(expected.iata).contains(expected.iata), "\(expected.iata) is searchable")
            let lat = try XCTUnwrap(place.latitude), lon = try XCTUnwrap(place.longitude)
            XCTAssertNil(gazetteer.nearestAirport(lat: lat, lon: lon),
                         "A photo at \(expected.iata) must not record an airport visit")
            XCTAssertNil(gazetteer.nearestAirport(lat: lat, lon: lon, withinKm: 2))
        }
        XCTAssertEqual(gazetteer.airport(icao: "EGHJ")?.rawID, "BBP", "ForeFlight-style ICAO logs resolve")
        XCTAssertTrue(gazetteer.airports(inCountry: "GB").contains { $0.rawID == "BBP" },
                      "Country browsing lists small fields")

        let day = Date(timeIntervalSince1970: 1_780_000_000)
        let points = (0..<4).map { index in
            LocatedPoint(lat: 50.6781 + Double(index) * 0.0002, lon: -1.1094, date: day,
                         city: nil, state: nil, country: nil)
        }
        let resolved = ImportEngine.resolve(
            ImportEngine.clustersToPlaces(ImportEngine.photoCityClusters(points)), respectExclusions: false)
        XCTAssertFalse(resolved.contains { $0.kind == .airport }, "Photos at Bembridge mark no airport")
        XCTAssertTrue(resolved.contains { $0.kind == .country && $0.countryISO2 == "GB" })

        // Boundary: heliports, seaplane bases and a duplicate code for an existing large airport
        // (Palm Beach) stay out.
        for iata in ["JRA", "JRB", "LKE", "SPB", "DJT"] {
            XCTAssertNil(gazetteer.airport(iata: iata), "\(iata) must not be bundled")
        }
        XCTAssertEqual(try airport("PBI").name, "Palm Beach International Airport")
    }

    func testPhotosAtGreenIslandMarkItsAirportOnlyWithinTheAirportRadius() throws {
        XCTAssertEqual(gazetteer.nearestAirport(lat: 22.6745, lon: 121.4668)?.rawID, "GNI")
        // Zhaori Hot Spring on the island's far side is about 5 km away: no airport visit.
        XCTAssertNil(gazetteer.nearestAirport(lat: 22.6339, lon: 121.4982))

        let day = Date(timeIntervalSince1970: 1_780_000_000)
        let points = (0..<4).map { index in
            LocatedPoint(lat: 22.6745 + Double(index) * 0.0002, lon: 121.4668, date: day,
                         city: nil, state: nil, country: nil)
        }
        let inferred = ImportEngine.clustersToPlaces(ImportEngine.photoCityClusters(points))
        let resolved = ImportEngine.resolve(inferred, respectExclusions: false)
        let airports = resolved.filter { $0.kind == .airport }
        XCTAssertEqual(airports.map(\.gazetteerID), ["GNI"])
        XCTAssertEqual(airports.first?.photoCount, 4)
        XCTAssertTrue(resolved.contains { $0.kind == .country && $0.countryISO2 == "TW" })
    }

    func testWhatsNewStartsThe120CardWithOneShortAirportItem() throws {
        let latest = try XCTUnwrap(WhatsNew.releases.first { $0.patchVersion == "1.20.0" })
        XCTAssertEqual(latest.id, "1.20")
        XCTAssertEqual(latest.presentationID, "1.20:1.20.0")
        XCTAssertEqual(latest.patches.compactMap(\.version), ["1.20.0"])
        XCTAssertEqual(latest.items.count, 1)
        for item in latest.items {
            XCTAssertLessThanOrEqual(item.detail.count, 110)
            XCTAssertFalse(item.title.contains("\u{2014}") || item.detail.contains("\u{2014}"))
        }
        XCTAssertNotNil(WhatsNew.releases.first { $0.patchVersion == "1.19.4" },
            "The 1.19 card stays in the history")
    }
}
