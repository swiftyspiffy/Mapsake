import Foundation
import XCTest
@testable import Mapsake

final class AirbnbImportTests: XCTestCase {
    private let exports = ["airbnb-json", "airbnb-html", "airbnb-excel"]

    private func fixture(_ name: String) throws -> URL {
        let bundle = Bundle(for: Self.self)
        return try XCTUnwrap(bundle.url(forResource: name, withExtension: "zip", subdirectory: "Fixtures")
                             ?? bundle.url(forResource: name, withExtension: "zip"))
    }

    func testExportsProduceEquivalentStaysBeforeLookup() throws {
        let expected = try XCTUnwrap(AirbnbParser.read(fixture("airbnb-json")))
        for name in ["airbnb-html", "airbnb-excel"] {
            let actual = try XCTUnwrap(AirbnbParser.read(fixture(name)))
            XCTAssertFalse(actual.searchHistoryTruncated)
            XCTAssertEqual(actual.stays.count, expected.stays.count)
            for (stay, reference) in zip(actual.stays, expected.stays) {
                XCTAssertEqual(stay.listingID, reference.listingID)
                XCTAssertEqual(stay.start, reference.start)
                XCTAssertEqual(stay.nights, reference.nights)
                XCTAssertEqual(stay.search?.city, reference.search?.city)
                XCTAssertEqual(stay.search?.country, reference.search?.country)
                XCTAssertEqual(stay.search?.latitude, reference.search?.latitude)
                XCTAssertEqual(stay.search?.longitude, reference.search?.longitude)
            }
        }
    }

    func testIncompleteWorksheetDoesNotReturnPartialRows() {
        let xml = #"<worksheet><sheetData><row><c r="A1" t="inlineStr"><is><t>reservations[0].nights</t></is></c></row><row>"#
        XCTAssertTrue(ImportTemplateXLSXParser.rows(Data(xml.utf8), shared: []).isEmpty)
    }

    @MainActor
    func testTruncatedExcelHistoryKeepsOnlyCompleteSearchesAndAllBookings() async throws {
        let model = ImportModel(source: .airbnb(try fixture("airbnb-excel-truncated")))
        await model.start()
        XCTAssertEqual(model.phase, .airbnbChoice)
        let archive = try XCTUnwrap(model.airbnbArchive)
        XCTAssertTrue(archive.searchHistoryTruncated)
        XCTAssertEqual(archive.stays.map(\.listingID), ["123", "123", "456"])
        XCTAssertEqual(archive.places().map(\.name), ["London"])
        await model.locateAirbnbStays(using: .online) { request in
            let url = try XCTUnwrap(request.url)
            return (Data(), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 410, httpVersion: nil, headerFields: nil)))
        }
        XCTAssertEqual(model.phase, .airbnbMissing)
        XCTAssertEqual(model.airbnbMatches?.offline, 1)
        XCTAssertEqual(model.airbnbMatches?.missing, [0, 2])
    }

    @MainActor
    func testAllFormatsWaitForAChoiceBeforeResolving() async throws {
        for name in exports + ["airbnb-reservations-only"] {
            let model = ImportModel(source: .airbnb(try fixture(name)))
            await model.start()
            XCTAssertEqual(model.phase, .airbnbChoice)
            XCTAssertTrue(model.countryVisits.isEmpty)
            let archive = try XCTUnwrap(model.airbnbArchive)
            XCTAssertEqual(archive.listingIDs, ["123", "456"])
            XCTAssertEqual(archive.stays.map(\.nights), [3, 2, 1])
            XCTAssertEqual(archive.searchMatchCount, name == "airbnb-reservations-only" ? 0 : 2)
        }
    }

    @MainActor
    func testInvalidArchiveDoesNotOfferALookup() async throws {
        let model = ImportModel(source: .airbnb(try fixture("tripsy-sample")))
        await model.start()
        XCTAssertEqual(model.phase, .error)
        XCTAssertNil(model.airbnbArchive)
        await model.locateAirbnbStays(using: .online) { _ in
            XCTFail("No consent screen was presented")
            throw URLError(.badURL)
        }
    }

    func testOfflineAndHeadlessImportsNeverRequestListings() async throws {
        for name in exports {
            let url = try fixture(name)
            let archive = try XCTUnwrap(AirbnbParser.read(url))
            let result = await AirbnbListingLookup.locations(for: archive, method: .offline, fetch: { _ in
                XCTFail("Offline imports must not send requests")
                throw URLError(.badURL)
            })
            XCTAssertTrue(result.isEmpty)
            let local = AirbnbParser.parse(url)
            XCTAssertEqual(local.map(\.name), ["London", "Vienna"])
            XCTAssertEqual(local.map { $0.days.count }, [2, 1])
        }
    }

    @MainActor
    func testOfflineChoiceCannotBeReplayedAsOnline() async throws {
        let model = ImportModel(source: .airbnb(try fixture("airbnb-reservations-only")))
        await model.start()
        XCTAssertEqual(model.phase, .airbnbChoice)
        let never: AirbnbListingLookup.Fetch = { _ in
            XCTFail("Consent applies only to the pending selection")
            throw URLError(.badURL)
        }
        await model.locateAirbnbStays(using: .offline, fetch: never)
        XCTAssertEqual(model.phase, .airbnbMissing)
        XCTAssertNil(model.airbnbArchive)
        await model.locateAirbnbStays(using: .online, fetch: never)
        XCTAssertEqual(model.phase, .airbnbMissing)
        XCTAssertEqual(model.airbnbMatches?.missing.count, 3)
        await model.reviewAirbnbStays(manual: [:])
        XCTAssertEqual(model.phase, .airbnbMissing, "An empty review cannot be committed")
        let country = try XCTUnwrap(GazetteerService.shared.country(iso2: "JP"))
        await model.reviewAirbnbStays(manual: [1: country])
        XCTAssertEqual(model.phase, .review)
        XCTAssertEqual(model.countryVisits.map(\.iso2), ["JP"])
        XCTAssertEqual(model.countryVisits.first?.placeCount, 0, "Choosing only a country must not add a city")
    }

    @MainActor
    func testOfflineGapsCanBeSkippedOrFilledWithoutChangingOtherStays() async throws {
        for name in exports {
            let model = ImportModel(source: .airbnb(try fixture(name)))
            await model.start()
            await model.locateAirbnbStays(using: .offline) { _ in
                XCTFail("Manual correction is offline")
                throw URLError(.badURL)
            }
            let matches = try XCTUnwrap(model.airbnbMatches)
            XCTAssertEqual(matches.missing, [0])
            XCTAssertEqual(matches.offline, 2)
            XCTAssertEqual(matches.online, 0)
            let manual = name == "airbnb-json"
            let paris = try XCTUnwrap(GazetteerService.shared.search("Paris").first { $0.kind == .city && $0.countryISO2 == "FR" })
            let places = matches.archive.places(manual: [0: paris, 1: paris])
            XCTAssertEqual(places[0].days.count, 3)
            XCTAssertEqual(places[0].firstDate, matches.archive.stays[0].start)
            XCTAssertEqual(places[0].lastDate, matches.archive.stays[0].checkout)
            XCTAssertEqual(places[1].name, "London")
            XCTAssertTrue(ImportEngine.resolve(places).contains { $0.kind == .city && $0.gazetteerID == paris.rawID })
            await model.reviewAirbnbStays(manual: manual ? [0: paris, 1: paris] : [:])
            XCTAssertEqual(model.phase, .review)
            XCTAssertNil(model.airbnbMatches)
            XCTAssertEqual(model.countryVisits.map(\.iso2).sorted(), manual ? ["AT", "FR", "GB"] : ["AT", "GB"])
            XCTAssertNotNil(model.airbnbSummary)
        }
    }

    @MainActor
    func testFailedListingAndSearchOfferManualReviewWithoutRetrying() async throws {
        let model = ImportModel(source: .airbnb(try fixture("airbnb-html")))
        let requests = Requests()
        await model.start()
        await model.locateAirbnbStays(using: .online) { request in
            let url = try XCTUnwrap(request.url)
            await requests.record(url.absoluteString)
            return (Data(), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: nil)))
        }
        XCTAssertEqual(model.phase, .airbnbMissing)
        let matches = try XCTUnwrap(model.airbnbMatches)
        XCTAssertEqual(matches.method, .online)
        XCTAssertEqual(matches.missing, [0])
        let country = try XCTUnwrap(GazetteerService.shared.country(iso2: "JP"))
        await model.reviewAirbnbStays(manual: [0: country])
        XCTAssertEqual(model.phase, .review)
        XCTAssertEqual(model.countryVisits.map(\.iso2).sorted(), ["AT", "GB", "JP"])
        let urls = await requests.paths
        XCTAssertEqual(urls.count, 1)
    }

    @MainActor
    func testNoPromptWhenListingAndSearchCoverAllStays() async throws {
        let model = ImportModel(source: .airbnb(try fixture("airbnb-json")))
        await model.start()
        await model.locateAirbnbStays(using: .online) { request in
            let url = try XCTUnwrap(request.url)
            let html = #"<script type="application/ld+json">{"@type":"VacationRental","identifier":"123","latitude":48.86,"longitude":2.35}</script>"#
            return (Data(html.utf8), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: url.lastPathComponent == "123" ? 200 : 404, httpVersion: nil, headerFields: nil)))
        }
        XCTAssertEqual(model.phase, .review)
        XCTAssertNil(model.airbnbMatches)
        XCTAssertEqual(model.countryVisits.map(\.iso2).sorted(), ["AT", "FR"])
    }

    private actor Requests {
        var paths: [String] = []
        func record(_ path: String) { paths.append(path) }
    }

    func testOnlyDistinctListingIDsLeaveDeviceAndFailedLookupsUseSearch() async throws {
        let archive = try XCTUnwrap(AirbnbParser.read(fixture("airbnb-html")))
        let requests = Requests()
        let listings = await AirbnbListingLookup.locations(for: archive, method: .online, fetch: { request in
            let url = try XCTUnwrap(request.url)
            await requests.record(url.absoluteString)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            let html = #"<script type="application/ld+json">{"@type":"VacationRental","identifier":"RGVtYW5kU3RheUxpc3Rpbmc6MTIz","latitude":48.86,"longitude":2.35}</script>"#
            return (Data(html.utf8), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: url.lastPathComponent == "123" ? 200 : 404, httpVersion: nil, headerFields: nil)))
        })
        let urls = await requests.paths
        XCTAssertEqual(urls, ["https://www.airbnb.com/rooms/123", "https://www.airbnb.com/rooms/456"])
        let places = archive.places(listings: listings)
        XCTAssertEqual(places.map(\.lat), [48.86, 48.86, 48.208])
        XCTAssertEqual(places.map { $0.days.count }, [3, 2, 1])
    }

    func testRateLimitStopsRequestsAndPreservesLocalMatches() async throws {
        let archive = try XCTUnwrap(AirbnbParser.read(fixture("airbnb-json")))
        let requests = Requests()
        let listings = await AirbnbListingLookup.locations(for: archive, method: .online, fetch: { request in
            let url = try XCTUnwrap(request.url)
            await requests.record(url.absoluteString)
            return (Data(), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: nil)))
        })
        let urls = await requests.paths
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(archive.places(listings: listings).count, 2)
    }

    func testCancellationStopsBeforeNextListing() async throws {
        let archive = try XCTUnwrap(AirbnbParser.read(fixture("airbnb-json")))
        let requests = Requests()
        let job = Task {
            await AirbnbListingLookup.locations(for: archive, method: .online, fetch: { request in
                let url = try XCTUnwrap(request.url)
                await requests.record(url.absoluteString)
                withUnsafeCurrentTask { $0?.cancel() }
                return (Data(), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)))
            })
        }
        _ = await job.value
        let urls = await requests.paths
        XCTAssertEqual(urls.count, 1)
    }

    func testUntrustedURLsAndUnrelatedMetadataAreIgnored() {
        for url in ["https://airbnb.com.example.org/rooms/123", "file:///rooms/123",
                    "https://www.airbnb.com/rooms/12abc", "https://www.airbnb.com/users/123",
                    "https://www.airbnb.com/rooms/123/other"] {
            XCTAssertNil(AirbnbParser.listingID(from: url))
        }
        XCTAssertNil(AirbnbParser.Location(92, 1))
        XCTAssertNil(AirbnbParser.Location(.nan, 1))
        let html = #"<script type="application/ld+json">{"@type":"VacationRental","identifier":"999","latitude":48.86,"longitude":2.35}</script>"#
        XCTAssertNil(AirbnbListingLookup.location(in: Data(html.utf8), for: "123"))
    }
}
