import AVFoundation
import SwiftData
import XCTest
@testable import Mapsake

@MainActor final class Mapsake121Tests: XCTestCase {
    func testYandexAuthorizationUsesProviderAcceptedSpaceDelimitedScopes() throws {
        let transaction = try YandexDiskTransaction.make()
        let url = try XCTUnwrap(URLComponents(url: transaction.authorizationURL, resolvingAgainstBaseURL: false))
        let scope = try XCTUnwrap(url.queryItems?.first { $0.name == "scope" }?.value)
        XCTAssertEqual(scope.split(separator: " ").map(String.init), ["cloud_api:disk.read", "cloud_api:disk.info"])
        XCTAssertFalse(scope.contains(","), "The live provider rejects the English docs' comma format with invalid_scope")
        XCTAssertEqual(url.queryItems?.filter { $0.name == "scope" }.count, 1)
        XCTAssertEqual(url.queryItems?.first { $0.name == "code_challenge_method" }?.value, "S256")
        XCTAssertEqual(url.queryItems?.first { $0.name == "redirect_uri" }?.value, "vln://oauth/yandex")
    }

    func testNamedCountriesResolveWithoutAskingForTheirKind() throws {
        let snapshot = RecordAssistantPlanner.Snapshot(rows: [], home: nil, trips: [], blacklist: [:])
        for (name, iso) in [("Thailand", "TH"), ("Namibia", "NA"), ("Botswana", "BW"), ("South Africa", "ZA"), ("Japan", "JP")] {
            let choices = try RecordAssistantPlanner.resolve([.init(operation: .add, name: name, status: .next)], snapshot: snapshot)
            XCTAssertEqual(choices.first?.place?.countryISO2, iso, name)
            XCTAssertEqual(choices.first?.place?.kind, .country, name)
            XCTAssertFalse(choices[0].needsChoice, name)
            let plan = try RecordAssistantPlanner.preview(choices, snapshot: snapshot)
            XCTAssertTrue(plan.changes.contains { !$0.automatic && $0.row.countryISO2 == iso && $0.row.status == "next" })
            XCTAssertTrue(plan.changes.allSatisfy { $0.row.startDate == nil })
        }
    }

    func testAmbiguousGeographyStillNeedsAnExplicitChoice() throws {
        let snapshot = RecordAssistantPlanner.Snapshot(rows: [], home: nil, trips: [], blacklist: [:])
        let choices = try RecordAssistantPlanner.resolve([.init(operation: .add, name: "Georgia", status: .next)], snapshot: snapshot)
        XCTAssertTrue(choices[0].needsChoice)
        XCTAssertTrue(choices[0].candidates.contains { $0.kind == .country })
        XCTAssertTrue(choices[0].candidates.contains { $0.kind == .region })
        let country = try RecordAssistantPlanner.resolve([.init(operation: .add, kind: .country, name: "Georgia", status: .next)], snapshot: snapshot)
        XCTAssertEqual(country[0].place?.countryISO2, "GE")
        let unknown = try RecordAssistantPlanner.resolve([.init(operation: .add, name: "UnnamedPlaceFixture121", status: .next)], snapshot: snapshot)
        XCTAssertTrue(unknown[0].needsChoice)
    }

    func testFollowUpKeepsUserContextWithoutReinforcingAssistantQuestions() {
        let context: [RecordAssistantTurn] = [
            .init(role: "user", text: "Go and add Thailand to my next as well"),
            .init(role: "assistant", text: "Is that a country or a city?"),
            .init(role: "user", text: "Country"),
            .init(role: "assistant", text: "Is that a country or a city?"),
            .init(role: "user", text: "Country and it's for my next trip")
        ]
        XCTAssertEqual(RecordAssistantInterpreter.userRequests(context), [context[0].text, "Country", context[4].text])
        XCTAssertThrowsError(try RecordAssistantInterpreter.requestPlaceNames(context: [])) {
            XCTAssertTrue($0 is RecordAssistantClarification)
        }
        XCTAssertThrowsError(try RecordAssistantInterpreter.requestPlaceNames(context: context)) {
            XCTAssertFalse($0 is RecordAssistantClarification, "Never repeat a question and reopen the microphone indefinitely")
        }
    }

    func testListeningCueIsShortAndBundledForOfflineUse() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "RecordListening", withExtension: "wav"))
        let file = try AVAudioFile(forReading: url)
        let duration = Double(file.length) / file.fileFormat.sampleRate
        XCTAssertEqual(duration, 0.18, accuracy: 0.001)
        XCTAssertEqual(file.fileFormat.channelCount, 1)
        XCTAssertLessThan(try Data(contentsOf: url).count, 10_000)
    }

    func testCoarseCaptureEdgesStayGapsWhilePreciseMovementDrawsRoutes() throws {
        // Privacy-safe reproduction of feedback: coarse startup, precise walking/vehicle
        // observations, then a coarse interrupted batch. These coordinates are synthetic.
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let accuracy: [Double] = [1414, 1414, 85, 36, 28, 26, 21, 20]
        let points = accuracy.enumerated().map { i, value in
            MovementSample(date: base.addingTimeInterval(Double(i * 25)), latitude: 40 + Double(i) * 0.0005,
                           longitude: 10 + Double(i) * 0.0005, accuracy: value,
                           mode: i < 4 ? .walking : .vehicle)
        }
        let packet = MovementPacket(deviceID: "phone:synthetic121", samples: points)
        let encoded = try MovementCodec.encode(packet)
        let decoded = try MovementCodec.decode(encoded.0, digest: encoded.1)
        let legs = MovementEngine.timeline([decoded])
        XCTAssertTrue(legs.contains { $0.gap })
        XCTAssertTrue(legs.contains { !$0.gap && $0.meters > 0 })
        let paths = MovementAtlasProjection.paths(legs)
        XCTAssertFalse(paths.isEmpty)
        XCTAssertTrue(paths.flatMap(\.coordinates).allSatisfy { $0.latitude >= points[2].latitude })
        let interrupted = MovementPacket(deviceID: packet.deviceID, samples: [
            MovementSample(date: base, latitude: 40, longitude: 10, accuracy: 40),
            MovementSample(date: base.addingTimeInterval(169), latitude: 40.01, longitude: 10.01, accuracy: 1414)
        ])
        XCTAssertTrue(MovementAtlasProjection.paths(MovementEngine.timeline([interrupted])).isEmpty)
    }
}
