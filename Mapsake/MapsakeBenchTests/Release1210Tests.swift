import AVFoundation
import Foundation
import XCTest
@testable import Mapsake

@MainActor
final class Release1210Tests: XCTestCase {
    func testYearReplayIncludesReturnsWithoutInventingIntermediateTrips() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        func jan(_ year: Int, _ day: Int = 1) -> Date { cal.date(from: DateComponents(year: year, month: 1, day: day))! }
        let records = [
            PlaceMark(status: .visited, kind: .country, name: "France", countryISO2: "FR",
                      startDate: jan(2024), endDate: jan(2026, 9),
                      presenceDays: [jan(2024), jan(2026), jan(2026, 2), jan(2026, 9)], source: .photo),
            PlaceMark(status: .lived, kind: .country, name: "Germany", countryISO2: "DE",
                      startDate: jan(2026, 3), endDate: jan(2026, 5)),
            PlaceMark(status: .next, kind: .country, name: "Italy", countryISO2: "IT", startDate: jan(2027))
        ]
        XCTAssertEqual(RewindTimeline.years(records, calendar: cal), [2026, 2024])
        let t = RewindTimeline.build(records: records, year: 2026, calendar: cal)
        XCTAssertEqual(t.events.map(\.iso), ["FR", "DE", "FR"])
        XCTAssertEqual(Set(t.events.map(\.id)).count, 3)
        XCTAssertEqual(t.days, 6)
        XCTAssertEqual(t.revealed(at: 3).countries, 2)
        XCTAssertTrue(RewindTimeline.build(records: records, year: 2025, calendar: cal).isEmpty)
        XCTAssertEqual(RewindTimeline.build(records: records, year: nil, calendar: cal).events.count, 2)
        let span = PlaceMark(status: .visited, kind: .country, name: "Germany", countryISO2: "DE",
                             startDate: jan(2024), endDate: jan(2026))
        XCTAssertEqual(RewindTimeline.build(records: [span], year: 2025, calendar: cal).days, 365)
    }

    func testCancelledRewindSkipsPhotoScan() async {
        let request = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await RewindTimeline.loadPhotoStats(year: 2026)
        }
        let stats = await request.value
        XCTAssertNil(stats)
    }

    func testYearReelCanBeDecoded() async throws {
        let cal = Calendar.current
        let itinerary = [("US", 2025), ("JP", 2026), ("AU", 2026), ("FR", 2026), ("DE", 2026), ("JP", 2026), ("US", 2026)]
        let records = itinerary.enumerated().map { index, stop in
            PlaceMark(status: .visited, kind: .country, name: stop.0, countryISO2: stop.0,
                      startDate: cal.date(from: DateComponents(year: stop.1, month: index + 1, day: 12)))
        }
        let timeline = RewindTimeline.build(records: records, year: 2026)
        XCTAssertEqual(timeline.events.map(\.iso), ["JP", "AU", "FR", "DE", "JP", "US"])
        XCTAssertEqual(timeline.revealed(at: 6).countries, 5)
        let url = try await RewindReel.make(timeline: timeline, accent: (0.26, 0.79, 0.65), fps: 15)
        defer { TemporaryFileStore.remove(url) }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 9, accuracy: 0.1)
        let image = try await AVAssetImageGenerator(asset: asset).image(at: CMTime(seconds: 6, preferredTimescale: 15))
        XCTAssertEqual(image.image.width, 1080)
        let sample = XCTAttachment(data: try Data(contentsOf: url), uniformTypeIdentifier: "public.mpeg-4")
        sample.name = "mapsake-rewind-sample.mp4"
        sample.lifetime = .keepAlways
        add(sample)
    }

    func testPhotoDistanceIsDatedAndOrdered() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let start = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        func spot(_ longitude: Double, _ seconds: Double?) -> PhotoMeta {
            PhotoMeta(lat: 0, lon: longitude, date: seconds.map { start.addingTimeInterval($0) },
                      screenshot: false, edited: false)
        }
        let stats = RewindTimeline.photoStats([spot(1, 1), spot(0, 0), spot(2, 2), spot(10, -1), spot(20, nil), spot(300, 3)],
                                              year: 2026, calendar: cal)
        XCTAssertEqual(stats.count, 3)
        XCTAssertEqual(stats.metres, 222_640, accuracy: 500)
    }

    func testReviewWaitsForShareOrReturn() {
        XCTAssertFalse(ReviewPrompt.ready(.mapExpanded, meaningfulDays: 0))
        XCTAssertFalse(ReviewPrompt.ready(.achievementUnlocked, meaningfulDays: 1))
        XCTAssertTrue(ReviewPrompt.ready(.keepsakeShared, meaningfulDays: 0))
        XCTAssertTrue(ReviewPrompt.ready(.mapExpanded, meaningfulDays: 2))
    }
}
