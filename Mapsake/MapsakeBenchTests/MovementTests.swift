import Foundation
import SwiftData
import XCTest
@testable import Mapsake

@MainActor final class MovementTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_760_000_000)
    private func point(_ seconds: Double, lon: Double = 0, accuracy: Double = 5, mode: MovementMode = .walking, stationary: Bool = false) -> MovementSample {
        MovementSample(date: epoch.addingTimeInterval(seconds), latitude: 0, longitude: lon,
                       accuracy: accuracy, speed: stationary ? 0 : 1.5, mode: mode, confidence: 2,
                       offset: 3600, stationary: stationary)
    }
    func testAtlasDailyWindowsReuseEditsWithoutChangingRoutes() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let repository = MovementRepository()
        repository.configure(container)
        for day in [0, 1, 32, 64] {
            let t = Double(day) * 86400
            let packet = MovementPacket(deviceID: "phone:test", samples: [
                point(t), point(t + 60, lon: 0.001), point(t + 120, lon: 0.002)
            ])
            try repository.ingest(MovementCodec.encode(packet).0)
        }
        let deleted = epoch.addingTimeInterval(86400)
        try repository.save(MovementEdit(start: deleted, end: deleted.addingTimeInterval(125),
                                         deleted: true), key: "delete:day")
        for i in 0..<80 {
            let place = MovementPrivatePlace(name: "Place", latitude: 0, longitude: Double(i))
            try repository.save(place, key: "place:\(i)")
        }
        func run(_ reuse: Bool) throws -> [[MovementSample]] {
            var points: [[MovementSample]] = []
            let start = ContinuousClock.now
            try MovementRepository.streamTimeline(container, from: epoch,
                to: epoch.addingTimeInterval(65 * 86400), reuseSettings: reuse) { legs in
                points.append(legs.flatMap(\.points))
            }
            print("Movement 65 days reuse=\(reuse) elapsed=\(start.duration(to: .now))")
            return points
        }
        let original = try run(false)
        XCTAssertEqual(original.count, 65)
        XCTAssertFalse(original[64].isEmpty)
        XCTAssertTrue(original[1].isEmpty)
        XCTAssertEqual(try run(true), original)
    }

    func testCodecRejectsCorruptionCoordinatesOrderAndOversize() throws {
        let packet = MovementPacket(deviceID: "phone:test", samples: [point(0), point(60, lon: 0.001)])
        let (data, digest) = try MovementCodec.encode(packet)
        XCTAssertEqual(try MovementCodec.decode(data, digest: digest).samples, packet.samples)
        var bad = data; bad[0] ^= 1
        XCTAssertThrowsError(try MovementCodec.decode(bad, digest: digest))
        XCTAssertThrowsError(try MovementCodec.encode(MovementPacket(deviceID: "test", samples: [point(60), point(0)])))
        var invalid = point(0); invalid.latitude = .nan
        XCTAssertThrowsError(try MovementCodec.encode(MovementPacket(deviceID: "test", samples: [invalid])))
        XCTAssertThrowsError(try MovementCodec.encode(MovementPacket(deviceID: "test", samples: (0...512).map { point(Double($0) * 60) })))
    }
    func testFilteringDriftStaleFutureAndImpossibleJump() {
        let p = point(0)
        XCTAssertFalse(MovementEngine.accept(p, after: p, now: epoch))
        XCTAssertFalse(MovementEngine.accept(point(-100000), after: nil, now: epoch))
        XCTAssertFalse(MovementEngine.accept(point(100), after: nil, now: epoch))
        XCTAssertFalse(MovementEngine.accept(point(5, lon: 1), after: p, now: epoch.addingTimeInterval(5)))
        let stopped = MovementEngine.measure(point(0, stationary: true), point(60, lon: 0.00005, stationary: true))
        XCTAssertEqual(stopped.mode, .stationary); XCTAssertEqual(stopped.meters, 0)
    }
    func testTunnelDoesNotInventRouteOrFlight() {
        let packet = MovementPacket(deviceID: "phone:test", samples: [point(0), point(60, lon: 0.001), point(900, lon: 1), point(960, lon: 1.001)])
        let legs = MovementEngine.timeline([packet])
        XCTAssertEqual(legs.filter(\.gap).count, 1)
        XCTAssertFalse(legs.contains { $0.mode == .plane })
        XCTAssertLessThan(legs.reduce(0) { $0 + $1.meters }, 300)
    }
    func testReducedAccuracyNeverProducesPreciseDistanceOrStop() {
        var a = point(0, stationary: true); a.reducedAccuracy = true
        var b = point(3600, stationary: true); b.reducedAccuracy = true
        let legs = MovementEngine.timeline([MovementPacket(deviceID: "phone:test", samples: [a,b])])
        XCTAssertTrue(legs.allSatisfy(\.gap)); XCTAssertFalse(legs.contains( where: \.isStop))
    }
    func testPhoneWatchOverlapChoosesOneTraceAndPreservesEvidence() {
        let phone = MovementPacket(deviceID: "phone:test", samples: [point(0), point(60, lon: 0.001)])
        let watch = MovementPacket(deviceID: "watch:test", samples: [point(0, accuracy: 30), point(60, lon: 0.001, accuracy: 30)])
        let one = MovementEngine.timeline([phone]).reduce(0) { $0 + $1.meters }
        let legs = MovementEngine.timeline([phone, watch])
        XCTAssertEqual(legs.reduce(0) { $0 + $1.meters }, one, accuracy: 0.01)
        XCTAssertEqual(legs.first?.deviceID, "phone:test")
        XCTAssertEqual(watch.samples.count, 2)
    }
    func testMeaningfulStopAndCompactionPreserveMetrics() throws {
        let samples = (0...120).map { point(Double($0) * 10, stationary: true) }
        let packet = MovementPacket(deviceID: "phone:test", samples: samples)
        let raw = MovementEngine.timeline([packet])
        XCTAssertTrue(try XCTUnwrap(raw.first).isStop)
        let compact = MovementEngine.compact(packet)
        XCTAssertLessThan(try MovementCodec.encode(compact).0.count, try MovementCodec.encode(packet).0.count)
        XCTAssertLessThan(compact.samples.count, samples.count)
        let restored = MovementEngine.timeline([compact])
        XCTAssertEqual(restored.reduce(0) { $0 + $1.seconds }, raw.reduce(0) { $0 + $1.seconds }, accuracy: 0.001)
        XCTAssertEqual(restored.reduce(0) { $0 + $1.meters }, 0)
    }
    func testCompactedMovingHistoryShrinksAndKeepsHourlyStatistics() throws {
        let points = (0..<500).map { n in point(Double(n) * 2, lon: Double(n) / 1_000_000) }
        let packet = MovementPacket(deviceID: "phone:test", samples: points)
        let compact = MovementEngine.compact(packet)
        XCTAssertLessThan(try MovementCodec.encode(compact).0.count, try MovementCodec.encode(packet).0.count)
        let raw = MovementEngine.timeline([packet]), saved = MovementEngine.timeline([compact])
        XCTAssertEqual(raw.reduce(0) { $0 + $1.meters }, saved.reduce(0) { $0 + $1.meters }, accuracy: 0.001)
        XCTAssertEqual(MovementAnalytics.buckets(raw, component: .hour, zone: 0), MovementAnalytics.buckets(saved, component: .hour, zone: 0))
    }
    func testCorrectionAndDeleteSurviveReplay() {
        let packet = MovementPacket(deviceID: "watch:test", samples: [point(0),point(60, lon: 0.001)])
        let edit = MovementEdit(start: epoch, end: epoch.addingTimeInterval(60), mode: .ferry, excluded: true)
        let corrected = MovementEngine.timeline([packet], edits: [edit])
        XCTAssertEqual(corrected.first?.mode, .ferry); XCTAssertEqual(corrected.first?.excluded, true)
        let tombstone = MovementEdit(start: epoch, end: epoch.addingTimeInterval(60), deleted: true)
        XCTAssertTrue(MovementEngine.timeline([packet], edits: [edit,tombstone]).isEmpty)
    }
    func testJournalCrashRecoveryAndDurableAcknowledgement() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let journal = try MovementJournal(deviceID: "watch:test", directory: url)
        try journal.append(point(0)); try journal.append(point(60, lon: 0.001))
        let recovered = try MovementJournal(deviceID: "watch:test", directory: url)
        let files = try recovered.seal(); XCTAssertEqual(files.count, 1)
        let data = try Data(contentsOf: XCTUnwrap(files.first))
        let packet = try MovementCodec.decode(data, digest: MovementCodec.checksum(data))
        XCTAssertEqual(packet.samples.count, 2)
        XCTAssertEqual(try recovered.seal().count, 1)
        try recovered.acknowledge(packet.id)
        XCTAssertTrue(try recovered.seal().isEmpty)
        _ = try recovered.enqueue(packet)
        try recovered.append(point(120))
        let unrelated = url.appendingPathComponent("keep.txt")
        try Data("Keep unrelated files".utf8).write(to: unrelated)
        try recovered.discardHistory()
        XCTAssertTrue(try recovered.seal().isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.path), ["keep.txt"])
        try recovered.append(point(180))
        XCTAssertEqual(try recovered.seal().count, 1)
    }
    func testPrivateReadsDoNotMutateAnyUserTableAndDuplicateIngestIsIdempotent() throws {
        let container = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(container)
        let context = container.mainContext
        let repository = MovementRepository(); repository.configure(container); BenchWorld.retain(repository)
        let packet = MovementPacket(deviceID: "phone:test", samples: [point(0),point(60, lon: 0.001)])
        let (data, _) = try MovementCodec.encode(packet)
        try repository.ingest(data); try repository.ingest(data)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MovementChunk>()), 1)
        let before = try UserDataSnapshot.capture(context)
        let snapshot = try MovementRepository.read(container, from: epoch, to: epoch.addingTimeInterval(3600))
        _ = MovementEngine.timeline(snapshot.packets, edits: snapshot.edits)
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
    }
    func testBackupRoundTripIncludesCorrectionsAndBothSources() async throws {
        let source = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(source)
        let repository = MovementRepository(); repository.configure(source); BenchWorld.retain(repository)
        for device in ["phone:test", "watch:test"] {
            let packet = MovementPacket(deviceID: device, samples: [point(0),point(60, lon: 0.001)])
            try repository.ingest(MovementCodec.encode(packet).0)
        }
        let edit = MovementEdit(start: epoch, end: epoch.addingTimeInterval(60), mode: .train)
        try repository.save(edit, key: "edit:test")
        let url = try await MovementExport.write(source, format: .backup)
        defer { try? FileManager.default.removeItem(at: url) }
        let destination = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(destination)
        let restored = MovementRepository(); restored.configure(destination); BenchWorld.retain(restored)
        try await MovementExport.restore(url, repository: restored)
        try await MovementExport.restore(url, repository: restored)
        let snapshot = try MovementRepository.read(destination, from: epoch, to: epoch.addingTimeInterval(100))
        XCTAssertEqual(snapshot.packets.count, 2); XCTAssertEqual(snapshot.edits.count, 1)
        XCTAssertEqual(MovementEngine.timeline(snapshot.packets, edits: snapshot.edits).first?.mode, .train)
    }
    func testSplitSurvivesProjectionAndHourlyStatisticsSpanMidnight() throws {
        var a = point(0, stationary: true), b = point(7200, stationary: true)
        a.visit = true; b.visit = true
        let packet = MovementPacket(deviceID: "phone:test", samples: [a,b])
        let edit = MovementEdit(start: a.date, end: b.date, splitAt: a.date.addingTimeInterval(3600))
        let legs = MovementEngine.timeline([packet], edits: [edit])
        XCTAssertEqual(legs.count, 2)
        XCTAssertEqual(legs.reduce(0) { $0 + $1.seconds }, 7200, accuracy: 0.001)
        let all = MovementAnalytics.filter(legs, by: MovementTimeFilter(start: a.date, end: b.date))
        XCTAssertEqual(all.reduce(0) { $0 + $1.seconds }, 7200, accuracy: 0.001)
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: a.offset)!
        let selectedHour = calendar.component(.hour, from: a.date.addingTimeInterval(3600))
        let filtered = MovementAnalytics.filter(legs, by: MovementTimeFilter(start: a.date, end: b.date, hour: selectedHour))
        XCTAssertGreaterThan(filtered.reduce(0) { $0 + $1.seconds }, 0)
        XCTAssertLessThanOrEqual(filtered.reduce(0) { $0 + $1.seconds }, 3600)
    }
    func testStationaryAutomotiveEvidenceIsNotAMeaningfulStop() {
        let packet = MovementPacket(deviceID: "phone:test", samples: [point(0, mode: .vehicle, stationary: true),point(1200, mode: .vehicle, stationary: true)])
        XCTAssertFalse(MovementEngine.timeline([packet]).contains(where: \.isStop))
    }
    func testWorkerFileLeaseCanBeginAndFinishWithoutMainActorCrash() async {
        await Task.detached {
            let lease = BackgroundFileAccessLease(name: "movement.worker.regression")
            lease.finish(); lease.finish()
            XCTAssertFalse(lease.isActive)
        }.value
    }
    func testRedactedShortIntervalCannotCreateAReplacementRoute() throws {
        let packet = MovementPacket(deviceID: "phone:test", samples: (0...4).map { point(Double($0) * 30, lon: Double($0) * 0.001) })
        let deletion = MovementEdit(start: epoch.addingTimeInterval(30), end: epoch.addingTimeInterval(90), deleted: true)
        let safe = MovementRepository.redacted(packet, deletions: [deletion])
        XCTAssertEqual(safe.samples.count, 2)
        XCTAssertTrue(MovementEngine.timeline([safe], edits: [deletion]).isEmpty)
        let sparse = MovementPacket(deviceID: "phone:test", samples: [point(0), point(60, lon: 0.001)])
        let between = MovementEdit(start: epoch.addingTimeInterval(15), end: epoch.addingTimeInterval(45), deleted: true)
        for evidence in [sparse, MovementEngine.compact(sparse)] {
            let redacted = MovementRepository.redacted(evidence, deletions: [between])
            let (data, digest) = try MovementCodec.encode(redacted)
            let restored = try MovementCodec.decode(data, digest: digest)
            XCTAssertEqual(restored.samples.count, 2, "Observations outside deletion remain available")
            XCTAssertTrue(MovementEngine.timeline([restored]).isEmpty, "Exported evidence cannot reconstruct an edge through a deleted interval")
        }
    }
    func testCSVArbitratesSourcesAcrossChunkBoundariesAndBackupRespectsDeletion() async throws {
        let container = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(container)
        let repository = MovementRepository(); repository.configure(container); BenchWorld.retain(repository)
        for source in ["phone:test", "watch:test"] {
            for base in [0,2] {
                let packet = MovementPacket(deviceID: source, samples: (base..<(base+2)).map { point(Double($0)*60, lon: Double($0)*0.001, accuracy: source.hasPrefix("watch") ? 20 : 5) })
                _ = try repository.ingest(MovementCodec.encode(packet).0)
            }
        }
        let backup = try await MovementExport.write(container, format: .backup)
        let csv = try await MovementExport.write(container, format: .csv)
        defer { TemporaryFileStore.remove(backup); TemporaryFileStore.remove(csv) }
        let rows = try String(contentsOf: csv, encoding: .utf8).split(separator: "\n").dropFirst()
        let seconds = rows.reduce(0.0) { $0 + (Double($1.split(separator: ",")[4]) ?? 0) }
        XCTAssertEqual(seconds, 180, accuracy: 0.001)
        let preview = try await MovementExport.inspect(backup)
        XCTAssertEqual(preview.batches, 4)
        try repository.save(MovementEdit(start: epoch, end: epoch.addingTimeInterval(180), deleted: true), key: "delete:restore")
        try await repository.purgeDeleted()
        try await MovementExport.restore(backup, repository: repository)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<MovementChunk>()), 0)
    }
    func testDeletionPhysicallyRemovesEvidenceAndLateUploadsStayDeleted() async throws {
        let container = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(container)
        let repository = MovementRepository(); repository.configure(container); BenchWorld.retain(repository)
        let packet = MovementPacket(deviceID: "watch:test", samples: [point(0),point(60, lon: 0.001)])
        let data = try MovementCodec.encode(packet).0
        try repository.ingest(data)
        let damaged = MovementChunk(packet: MovementPacket(deviceID: "phone:damaged", samples: packet.samples),
                                    payload: Data("damaged fixture".utf8), digest: "invalid")
        container.mainContext.insert(damaged); try container.mainContext.save()
        try repository.save(MovementEdit(start: epoch, end: epoch.addingTimeInterval(60), deleted: true), key: "delete:test")
        try await repository.purgeDeleted()
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<MovementChunk>()), 0)
        try repository.ingest(data)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<MovementChunk>()), 0)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<MovementChange>()), 1)
    }
    func testAutomaticVisitsPreserveManualMetadataAndRespectEditedTrackedRows() throws {
        let container = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(container)
        let ctx = container.mainContext
        let profile = Profile(displayName: "Movement fixture"); ctx.insert(profile)
        let city = try XCTUnwrap(GazetteerService.shared.cityNamed("Vienna", inCountry: "AT"))
        let manual = PlaceMark(status: .visited, kind: .city, gazetteerID: city.rawID, name: city.name,
                               countryISO2: "AT", startDate: epoch.addingTimeInterval(-86_400), note: "Original note", source: .manual)
        manual.profile = profile; ctx.insert(manual); try ctx.save()
        let original = BackupService.MarkDTO(manual)
        let p = MovementSample(date: epoch, latitude: try XCTUnwrap(city.latitude), longitude: try XCTUnwrap(city.longitude), accuracy: 5, mode: .stationary, confidence: 2, stationary: true, visit: true)
        var end = p; end.date = epoch.addingTimeInterval(3600)
        let packet = MovementPacket(deviceID: "phone:test", samples: [p,end])
        let repository = MovementRepository(); repository.configure(container); BenchWorld.retain(repository)
        try repository.addQualifiedVisits(MovementEngine.timeline([packet]), enabledSince: epoch, selectedStops: [])
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<PlaceMark>()), 1, "An empty review selection cannot add an Atlas record")
        var preferences = MovementPreferences(); preferences.automaticVisits = false
        try repository.save(preferences, key: "preferences")
        try repository.addQualifiedVisits(MovementEngine.timeline([packet]), enabledSince: epoch)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<PlaceMark>()), 1, "Disabling automatic visits must cancel already projected work before it writes Atlas records")
        try repository.addQualifiedVisits(MovementEngine.timeline([packet]), enabledSince: epoch, selectedStops: MovementEngine.timeline([packet]))
        preferences.automaticVisits = true; preferences.automaticVisitsSince = epoch
        try repository.save(preferences, key: "preferences")
        let stored = try ctx.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertEqual(BackupService.MarkDTO(try XCTUnwrap(stored.first { $0.id == manual.id })), original)
        XCTAssertTrue(stored.contains { $0.source == .tracked })
        let trackedID = try XCTUnwrap(stored.first { $0.source == .tracked }).id
        let changes = try ctx.fetch(FetchDescriptor<MovementChange>())
        let duplicate = try XCTUnwrap(changes.first { change in
            (try? JSONDecoder().decode(MovementVisitLink.self, from: change.payload))?.markID == trackedID
        })
        try repository.saveChanges([("visit:duplicate", duplicate.payload), ("visit:invalid", Data())])
        end.date = epoch.addingTimeInterval(5400)
        try repository.addQualifiedVisits(MovementEngine.timeline([MovementPacket(deviceID: "phone:test", samples: [p,end])]), enabledSince: epoch)
        // The main context may still cache its pre-save values from the repository's context.
        let readContext = ModelContext(container); BenchWorld.retain(readContext)
        let tracked = try XCTUnwrap(readContext.fetch(FetchDescriptor<PlaceMark>()).first { $0.id == trackedID })
        XCTAssertEqual(tracked.endDate, end.date, "An unedited automatic visit should extend as the same stop continues")
        tracked.note = "User correction"; try readContext.save()
        let edited = BackupService.MarkDTO(tracked)
        end.date = epoch.addingTimeInterval(7200)
        try repository.addQualifiedVisits(MovementEngine.timeline([MovementPacket(deviceID: "phone:test", samples: [p,end])]), enabledSince: epoch)
        XCTAssertEqual(BackupService.MarkDTO(tracked), edited)
        XCTAssertEqual(BackupService.MarkDTO(manual), original)
    }
    func testFullDeletionRemovesPrivateNamesAndOldBackupCannotRestoreThem() async throws {
        let container = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(container)
        let repository = MovementRepository(); repository.configure(container); BenchWorld.retain(repository)
        let authored = PlaceMark(status: .visited, kind: .country, gazetteerID: "AT", name: "Austria", countryISO2: "AT", source: .manual)
        authored.note = "Preserve authored Atlas data"
        container.mainContext.insert(authored); try container.mainContext.save()
        let original = BackupService.MarkDTO(authored)
        let link = MovementVisitLink(markID: authored.id, placeKey: "country:AT", start: epoch, end: epoch.addingTimeInterval(60), baseline: try JSONEncoder().encode(original))
        try repository.save(link, key: "visit:old")
        let place = MovementPrivatePlace(name: "Private fixture", latitude: 1, longitude: 2)
        try repository.save(place, key: "place:\(place.id)")
        let packet = MovementPacket(deviceID: "phone:test", samples: [point(0),point(60, lon: 0.001)])
        _ = try repository.ingest(MovementCodec.encode(packet).0)
        var consent = MovementPreferences(); consent.automaticVisitsSince = epoch
        consent.quality = .detailed; consent.retentionDays = 0
        try repository.save(consent, key: "preferences")
        let backup = try await MovementExport.write(container, format: .backup)
        defer { TemporaryFileStore.remove(backup) }
        let corruptID = UUID()
        let context = ModelContext(container)
        context.insert(MovementChange(key: "place:\(corruptID)", payload: Data([0xFF])))
        try context.save()
        try repository.prepareFullDeletion()
        let immediately = try MovementRepository.read(container, from: .distantPast, to: .now)
        XCTAssertTrue(immediately.places.isEmpty)
        XCTAssertFalse(immediately.preferences.automaticVisits)
        XCTAssertNil(immediately.preferences.automaticVisitsSince)
        XCTAssertEqual(immediately.preferences.quality, .balanced)
        XCTAssertEqual(immediately.preferences.retentionDays, 365)
        try await repository.purgeDeleted()
        try await MovementExport.restore(backup, repository: repository)
        let value = try MovementRepository.read(container, from: .distantPast, to: .now)
        XCTAssertTrue(value.packets.isEmpty); XCTAssertTrue(value.places.isEmpty)
        XCTAssertFalse(value.preferences.automaticVisits)
        XCTAssertNil(value.preferences.automaticVisitsSince)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<MovementChange>(predicate: #Predicate { $0.kind == "visit" })), 0)
        XCTAssertEqual(BackupService.MarkDTO(authored), original)
        let rows = try ModelContext(container).fetch(FetchDescriptor<MovementChange>(predicate: #Predicate { $0.kind == "place" }))
        XCTAssertEqual(rows.count, 2)
        for row in rows {
            let tombstone = try JSONDecoder().decode(MovementPrivatePlace.self, from: row.payload)
            XCTAssertEqual(tombstone.name, ""); XCTAssertTrue(tombstone.deleted)
        }
    }
    func testUnknownSpeedDoesNotClaimStationarityAndStopRadiusIsBounded() {
        var a = point(0, accuracy: 50, mode: .unknown); a.speed = nil
        var b = point(60, lon: 0.0007, accuracy: 50, mode: .unknown); b.speed = nil
        XCTAssertNotEqual(MovementEngine.measure(a,b).mode, .stationary)
        let packet = MovementPacket(deviceID: "phone:test", samples: (0..<80).map { point(Double($0)*30, lon: Double($0)*0.00004, stationary: true) })
        for leg in MovementEngine.timeline([packet]) where leg.isStop {
            let anchor = leg.points[0]
            XCTAssertTrue(leg.points.allSatisfy { MovementEngine.distance(anchor,$0) <= 100 })
        }
    }
    func testDailyProjectionDoesNotInventExtraStopsAndKeepsExplicitSplits() throws {
        let container = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(container)
        let repository = MovementRepository(); repository.configure(container); BenchWorld.retain(repository)
        let packet = MovementPacket(deviceID: "phone:test", samples: [0.0, 3600, 86400, 108000].map { seconds in
            var value = point(seconds, mode: .stationary, stationary: true); value.visit = true; return value
        })
        try repository.ingest(MovementCodec.encode(packet).0)
        let projected = try MovementRepository.projected(container, from: epoch, to: epoch.addingTimeInterval(108000)).1
        XCTAssertEqual(projected.filter(\.isStop).count, 1)
        XCTAssertEqual(projected.reduce(0) { $0 + $1.seconds }, 108000, accuracy: 0.001)
        let boundary = epoch.addingTimeInterval(86400)
        try repository.save(MovementEdit(start: epoch, end: epoch.addingTimeInterval(108000), splitAt: boundary), key: "edit:split-day")
        let split = try MovementRepository.projected(container, from: epoch, to: epoch.addingTimeInterval(108000)).1
        XCTAssertEqual(split.filter(\.isStop).count, 2)
        XCTAssertEqual(split.first?.end, boundary)
    }

    func testStationaryEndpointsCannotFillAnUnobservedDayAndVisitContradictionsWin() {
        let a = point(0, mode: .stationary, stationary: true), b = point(86400, mode: .stationary, stationary: true)
        XCTAssertTrue(MovementEngine.measure(a,b).gap)
        var arrival = a, departure = b; arrival.visit = true; departure.visit = true
        var visit = MovementPacket(deviceID: "phone:test", samples: [arrival, departure])
        visit.measures = [MovementEngine.measure(arrival, departure)]
        let pausedGPS = MovementPacket(deviceID: "phone:test", samples: [point(60, mode: .stationary, stationary: true)])
        XCTAssertEqual(MovementEngine.timeline([visit, pausedGPS]).reduce(0) { $0 + $1.seconds }, 86400)
        let contrary = MovementPacket(deviceID: "phone:test", samples: [point(3600, lon: 0.01, mode: .vehicle)])
        XCTAssertFalse(MovementEngine.timeline([visit, pausedGPS, contrary]).contains(where: \.isStop))
    }

    func testReviewedOldStopsCannotBypassDeletionBarriers() throws {
        let container = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(container)
        let ctx = container.mainContext; ctx.insert(Profile(displayName: "Deleted movement fixture")); try ctx.save()
        let city = try XCTUnwrap(GazetteerService.shared.cityNamed("Vienna", inCountry: "AT"))
        let arrival = MovementSample(date: epoch, latitude: try XCTUnwrap(city.latitude), longitude: try XCTUnwrap(city.longitude), accuracy: 5, mode: .stationary, stationary: true, visit: true)
        var departure = arrival; departure.date = epoch.addingTimeInterval(1800)
        let stops = MovementEngine.timeline([MovementPacket(deviceID: "phone:test", samples: [arrival, departure])])
        let repository = MovementRepository(); repository.configure(container); BenchWorld.retain(repository)
        XCTAssertFalse(repository.atlasPlaces(for: try XCTUnwrap(stops.first)).isEmpty)
        try repository.save(MovementEdit(start: epoch.addingTimeInterval(30), end: epoch.addingTimeInterval(60), deleted: true), key: "delete:pending-review")
        try repository.addQualifiedVisits(stops, enabledSince: epoch, selectedStops: stops)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<PlaceMark>()), 0)
    }

    func testMillionObservationTimelineBenchmark() {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == .small ? 1_000 : tier == .medium ? 100_000 : 1_000_000
            var packets: [MovementPacket] = []
            for base in stride(from: 0, to: count, by: 512) {
                let points = (base..<min(base+512,count)).map { n in point(Double(n) * 30, lon: Double(n % 10_000) / 100_000) }
                packets.append(MovementPacket(deviceID: "phone:test", samples: points))
            }
            var result: [MovementLeg] = []
            Bench.measure("movement.timeline@\(tier.rawValue)", op: "movement.timeline", tier: tier, iterations: tier == .stress ? 3 : 5) {
                result = MovementEngine.timeline(packets)
            }
            XCTAssertFalse(result.isEmpty)
        }
    }
    func testDashboardAllocatesExactStepsAcrossMidnightAndKeepsMissingStepsUnknown() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt
        let midnight = calendar.startOfDay(for: epoch)
        let start = midnight.addingTimeInterval(-60), end = midnight.addingTimeInterval(60)
        let measure = MovementMeasure(start: start, end: end, offset: 0, mode: .walking, meters: 120, seconds: 120, ascent: 0, steps: 7, gap: false)
        let leg = MovementLeg(deviceID: "phone:test", start: start, end: end, mode: .walking, points: [], meters: 120, seconds: 120, measures: [measure])
        let data = MovementDashboardData.make([leg], now: end, calendar: calendar)
        XCTAssertEqual(data.days.compactMap(\.steps).reduce(0,+), 7)
        XCTAssertEqual(data.today.steps, 4)
        XCTAssertEqual(data.today.meters, 60, accuracy: 0.001)
        XCTAssertEqual(data.today.activeSeconds, 60, accuracy: 0.001)
        XCTAssertNil(data.days.first?.steps)
        XCTAssertNil(MovementDashboardData.make([], now: end, calendar: calendar).today.steps)
    }
    func testDashboardCivilDayUsesDSTAndExcludesGapsDriftAndCorrections() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let end = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
        XCTAssertEqual(end.timeIntervalSince(start), 23*3600)
        let m = MovementMeasure(start: start, end: end, offset: -18000, mode: .cycling, meters: 2300, seconds: 23*3600, ascent: 0, steps: nil, gap: false)
        let active = MovementLeg(deviceID: "phone:test", start: start, end: end, mode: .cycling, points: [], meters: 2300, seconds: 23*3600, measures: [m])
        var gap = active; gap.gap = true
        var excluded = active; excluded.excluded = true
        var stopped = active; stopped.mode = .stationary
        let data = MovementDashboardData.make([active,gap,excluded,stopped], now: end.addingTimeInterval(-1), calendar: calendar)
        XCTAssertEqual(data.today.meters, 2300*(23*3600-1)/(23*3600), accuracy: 0.001)
        XCTAssertEqual(data.today.activeSeconds, 23*3600-1, accuracy: 0.001)
        XCTAssertNil(data.today.steps)
        XCTAssertEqual(data.today.stops, 1)
    }
    func testDashboardUsesOnePhoneWatchTraceAndAppearanceCannotEnableCapture() throws {
        var a = point(0), b = point(60, lon: 0.001); b.steps = 60
        a.offset = 0; b.offset = 0
        var wa = a, wb = b; wa.accuracy = 30; wb.accuracy = 30; wb.steps = 120
        let legs = MovementEngine.timeline([MovementPacket(deviceID: "phone:test", samples: [a,b]), MovementPacket(deviceID: "watch:test", samples: [wa,wb])])
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt
        let data = MovementDashboardData.make(legs, now: b.date, calendar: calendar)
        XCTAssertEqual(data.today.steps, 60)
        XCTAssertEqual(data.today.meters, legs.reduce(0) { $0 + $1.meters }, accuracy: 0.001)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(false, forKey: "movement.capture.enabled")
        var appearance = MovementDashboardPreferences(); appearance.colorHex = "EF476FFF"; appearance.sections.reverse()
        defaults.set(try JSONEncoder().encode(appearance), forKey: MovementDashboardPreferences.defaultsKey)
        XCTAssertEqual(MovementDashboardPreferences.decode(defaults.data(forKey: MovementDashboardPreferences.defaultsKey)!), appearance)
        XCTAssertFalse(defaults.bool(forKey: "movement.capture.enabled"))
        appearance.sections = [.route]
        XCTAssertEqual(MovementDashboardPreferences.decode(try JSONEncoder().encode(appearance)), MovementDashboardPreferences())
        XCTAssertEqual(SettingsNavigationCatalog.category(containing: "movementData")?.id, "data")
        XCTAssertTrue(FeatureTour.steps(hasPlaces: false, movementEnabled: true).contains { $0.anchor == .movement && $0.tab == .atlas })
        XCTAssertFalse(FeatureTour.steps(hasPlaces: false, movementEnabled: false).contains { $0.anchor == .movement })
    }
    func testFeedbackBackupWindowRedactsDeletedEvidenceAndPreservesOriginalStore() async throws {
        let source = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(source)
        let repository = MovementRepository(); repository.configure(source); BenchWorld.retain(repository)
        let packet = MovementPacket(deviceID: "phone:test", samples: [point(0),point(60,lon: 0.001),point(120,lon: 0.002),point(180,lon: 0.003)])
        try repository.ingest(MovementCodec.encode(packet).0)
        try repository.save(MovementEdit(start: epoch.addingTimeInterval(70),end: epoch.addingTimeInterval(130),deleted: true),key: "delete:feedback")
        let before = try UserDataSnapshot.capture(source.mainContext)
        let url = try await MovementExport.write(source,format: .backup,from: epoch.addingTimeInterval(30),to: epoch.addingTimeInterval(150),diagnostics: Data("{}".utf8))
        defer { TemporaryFileStore.remove(url) }
        let destination = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(destination)
        let restored = MovementRepository(); restored.configure(destination); BenchWorld.retain(restored)
        try await MovementExport.restore(url,repository: restored)
        let data = try MovementRepository.read(destination,from: epoch,to: epoch.addingTimeInterval(200))
        XCTAssertEqual(data.packets.flatMap(\.samples).map(\.date), [epoch.addingTimeInterval(60)])
        XCTAssertTrue(data.packets.flatMap { $0.measures ?? [] }.isEmpty, "Filtering or deletion cannot invent connecting edges")
        assertUserDataMutation(from: before,to: try UserDataSnapshot.capture(source.mainContext))
    }
    func testDashboardWeekBoundaryKeepsClippedStepsAndRecentStopsWithoutOldHistory() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt
        let today = calendar.startOfDay(for: epoch)
        let firstDay = try XCTUnwrap(calendar.date(byAdding: .day, value: -6, to: today))
        let crossing = MovementMeasure(start: firstDay.addingTimeInterval(-60),
            end: firstDay.addingTimeInterval(60), offset: 0, mode: .walking,
            meters: 120, seconds: 120, ascent: 0, steps: 7, gap: false)
        let old = MovementLeg(deviceID: "phone:test", start: firstDay.addingTimeInterval(-3600),
            end: firstDay, mode: .walking, points: [], meters: 999, seconds: 3600,
            steps: 999, measures: [MovementMeasure(start: firstDay.addingTimeInterval(-3600),
                end: firstDay, offset: 0, mode: .walking, meters: 999, seconds: 3600,
                ascent: 0, steps: 999, gap: false)])
        let edge = MovementLeg(deviceID: "phone:test", start: crossing.start, end: crossing.end,
            mode: .walking, points: [], meters: 120, seconds: 120, steps: 7, measures: [crossing])
        let stopStart = today.addingTimeInterval(60), stopEnd = today.addingTimeInterval(660)
        let stop = MovementLeg(deviceID: "phone:test", start: stopStart, end: stopEnd,
            mode: .stationary, points: [], seconds: 600, measures: [MovementMeasure(
                start: stopStart, end: stopEnd, offset: 0, mode: .stationary,
                meters: 0, seconds: 600, ascent: 0, steps: nil, gap: false)])
        let input = [old, edge, stop]
        let data = MovementDashboardData.make(input, now: today.addingTimeInterval(900), calendar: calendar)
        XCTAssertEqual(data.days.count, 7)
        XCTAssertEqual(data.days.first?.date, firstDay)
        XCTAssertEqual(data.days.first?.steps, 4)
        XCTAssertEqual(try XCTUnwrap(data.days.first).meters, 60, accuracy: 0.001)
        XCTAssertEqual(data.days.reduce(0) { $0 + $1.meters }, 60, accuracy: 0.001)
        XCTAssertEqual(data.today.stoppedSeconds, 600, accuracy: 0.001)
        XCTAssertEqual(data.today.stops, 1)
        XCTAssertEqual(data.recentStops.map(\.id), [stop.id])
        XCTAssertNil(data.recentRoute)
        XCTAssertEqual(input[0].steps, 999)
        XCTAssertEqual(input[0].measures.first?.end, firstDay)
    }

    func testDashboardProjectionBenchmark() {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == .small ? 1_000 : tier == .medium ? 100_000 : 1_000_000
            var packets: [MovementPacket] = []
            for base in stride(from: 0,to: count,by: 512) {
                packets.append(MovementPacket(deviceID: "phone:test", samples: (base..<min(base+512,count)).map { point(Double($0)*30,lon: Double($0%10_000)/100_000) }))
            }
            let legs = MovementEngine.timeline(packets)
            let now = epoch.addingTimeInterval(Double(count-1)*30)
            var data = MovementDashboardData()
            Bench.measure("movement.dashboard@\(tier.rawValue)",op: "movement.dashboard",tier: tier,iterations: tier == .stress ? 3 : 5) {
                data = MovementDashboardData.make(legs,now: now)
            }
            XCTAssertEqual(data.days.count,7)
            XCTAssertGreaterThan(data.days.reduce(0) { $0 + $1.meters },0)
        }
    }

}
