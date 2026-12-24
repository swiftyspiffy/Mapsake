import XCTest
import SwiftData
import ImageIO
import UniformTypeIdentifiers
import MapKit
@testable import Mapsake

private final class YandexTestProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data) = try Self.handler!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
}

@MainActor final class Mapsake119Tests: XCTestCase {
    func testVersionNotesIncludeMovementDescribeAndYandexInOneRelease() throws {
        let items = try XCTUnwrap(WhatsNew.releases.first { $0.patchVersion == "1.15.1" }).items
        XCTAssertTrue(items.contains { $0.icon == "apple.intelligence" })
        XCTAssertTrue(items.contains { $0.icon == "figure.walk" })
        XCTAssertTrue(items.contains { $0.icon == "externaldrive" })
        XCTAssertTrue(items.contains { $0.icon == "wrench.and.screwdriver" })
    }
    func testPKCEStateAndExactCallbackValidation() throws {
        let now = Date.now
        let t = try YandexDiskTransaction.make(now: now)
        XCTAssertEqual(t.verifier.count, 43)
        XCTAssertNotEqual(t.state, try YandexDiskTransaction.make().state)
        let known = YandexDiskTransaction(state: "s", verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", created: now)
        XCTAssertEqual(known.challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let good = URL(string: "vln://oauth/yandex?state=\(t.state)&code=test")!
        XCTAssertEqual(try t.code(from: good, now: now), "test")
        for bad in ["vln://oauth/yandex?state=wrong&code=test", "vln://oauth/yandex/extra?state=\(t.state)&code=test", "vln://other/yandex?state=\(t.state)&code=test", "vln://oauth/yandex?state=\(t.state)&code=a&code=b", "vln://oauth/yandex?state=\(t.state)&state=\(t.state)&code=a", "vln://oauth/yandex?state=\(t.state)&error=access_denied", "https://oauth/yandex?state=\(t.state)&code=a", "vln://user@oauth/yandex?state=\(t.state)&code=a", "vln://oauth/yandex?state=\(t.state)&code=a#fragment"] {
            XCTAssertThrowsError(try t.code(from: URL(string: bad)!, now: now))
        }
        XCTAssertThrowsError(try t.code(from: good, now: now.addingTimeInterval(601)))
        let request = t.exchangeRequest(code: "a&b+c")
        let body = String(data: request.httpBody!, encoding: .utf8)!
        XCTAssertTrue(body.contains("code=a%26b%2Bc")); XCTAssertTrue(body.contains("code_verifier="))
        XCTAssertFalse(body.contains("client_secret"))
        let auth = URLComponents(url: t.authorizationURL, resolvingAgainstBaseURL: false)!
        XCTAssertEqual(auth.queryItems!.first { $0.name == "scope" }?.value, "cloud_api:disk.read cloud_api:disk.info")
    }
    func testMetadataDatesAndCoordinatesAreConservativeAndAccountScoped() throws {
        let data = Data(#"{"path":"disk:/Photos/a.heic","name":"a.heic","type":"file","resource_id":"r1","sha256":"a","created":"2025-12-01T00:00:00Z","modified":"2026-01-01T00:00:00Z","exif":{"gps_latitude":"40.4093","gps_longitude":49.8671}}"#.utf8)
        let r = try JSONDecoder().decode(YandexDiskResource.self, from: data)
        let a = try XCTUnwrap(r.metadata(account: "one"))
        XCTAssertEqual(a.latitude!, 40.4093, accuracy: 0.00001); XCTAssertNil(a.date)
        XCTAssertNotEqual(a.id, r.metadata(account: "two")?.id)
        XCTAssertFalse(YandexDiskMetadata.valid(latitude: .nan, longitude: 0))
        XCTAssertFalse(YandexDiskMetadata.valid(latitude: 91, longitude: 0))
        XCTAssertFalse(YandexDiskMetadata.valid(latitude: 0, longitude: 181))
        XCTAssertTrue(YandexDiskMetadata.valid(latitude: -90, longitude: 180))
        XCTAssertNotNil(YandexDiskMetadata.date("2025-10-12T15:04:00+04:00"))
        XCTAssertNotNil(YandexDiskMetadata.date("2025-10-12T15:04:00.123Z"))
        XCTAssertNil(YandexDiskMetadata.date("upload time"))
        XCTAssertTrue(r.isPhoto)
    }
    private func image(_ type: UTType, gps: Bool = true, date: Bool = true) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + (type.preferredFilenameExtension ?? "jpg"))
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let image = context.makeImage()!
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if gps { properties[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: 33.9249, kCGImagePropertyGPSLatitudeRef: "S", kCGImagePropertyGPSLongitude: 18.4241, kCGImagePropertyGPSLongitudeRef: "E"] }
        if date { properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: "2025:10:12 15:04:00"] }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }
    func testJPEGAndHEICOriginalMetadataMissingGPSAndDates() throws {
        for type in [UTType.jpeg, .heic] {
            let file = try image(type); defer { try? FileManager.default.removeItem(at: file) }
            let p = YandexDiskMetadata.original(file, id: "fixture", fingerprint: "sha")
            XCTAssertEqual(p.latitude!, -33.9249, accuracy: 0.00001); XCTAssertNotNil(p.date)
            let unknown = try image(type, date: false); defer { try? FileManager.default.removeItem(at: unknown) }
            XCTAssertNil(YandexDiskMetadata.original(unknown, id: "fixture", fingerprint: "sha").date)
            let noGPS = try image(type, gps: false); defer { try? FileManager.default.removeItem(at: noGPS) }
            XCTAssertFalse(YandexDiskMetadata.original(noGPS, id: "fixture", fingerprint: "sha").isLocated)
        }
    }
    func testSelectedFolderBoundaries() {
        for outside in ["disk:/TripsElsewhere/a.jpg", "disk:/Trips/../Elsewhere/a.jpg", "trash:/Trips/a.jpg", "disk:/Other/a.jpg"] {
            XCTAssertFalse(YandexDiskSelection.contains(outside, in: "disk:/Trips"))
        }
        XCTAssertTrue(YandexDiskSelection.contains("disk:/Trips/Russia/a.jpg", in: "disk:/Trips"))
        XCTAssertTrue(YandexDiskSelection.contains("disk:/Trips/Russia/a.jpg", in: "disk:/"))
    }
    func testYandexCheckpointRecoveryAndAccountScopeIsolation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let checkpoint = ImportCheckpointRepository(directory: dir)
        let one = YandexDiskSelection(accountID: "one", path: "disk:/Trips")
        let row = YandexDiskPhoto(id: "yandex:test", fingerprint: "sha", latitude: 40, longitude: 49, date: nil)
        checkpoint.begin(kind: .yandex, sourceIdentity: one.checkpointIdentity)
        checkpoint.appendYandexPhotos([row], processed: 1, total: 2, sourceIdentity: one.checkpointIdentity)
        let recovered = ImportCheckpointRepository(directory: dir)
        recovered.begin(kind: .yandex, sourceIdentity: one.checkpointIdentity)
        XCTAssertEqual(recovered.yandexPhotos()[row.id], row)
        XCTAssertEqual(recovered.pending?.processed, 1)
        recovered.begin(kind: .yandex, sourceIdentity: YandexDiskSelection(accountID: "two", path: one.path).checkpointIdentity)
        recovered.appendYandexPhotos([row], processed: 1, total: 2, sourceIdentity: one.checkpointIdentity)
        recovered.update(processed: 99, total: 99, sourceIdentity: one.checkpointIdentity)
        XCTAssertTrue(recovered.yandexPhotos().isEmpty, "Late batches cannot contaminate another account's checkpoint")
        XCTAssertEqual(recovered.pending?.processed, 0)
        XCTAssertEqual(ImportSource.yandexDisk(one).entrySource, .imported)
        XCTAssertNil(ImportSource.yandexDisk(one).snapshotSourceID, "Refreshing one folder cannot prune another scope")
    }
    func testRevocationInvalidatesOnlyMatchingDeviceCredentials() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Disposable simulator Keychain only")
        let key = "yandex.disk.credentials.v1"
        try XCTSkipIf(Keychain.get(key) != nil, "Requires an empty disposable Yandex connection")
        defer { Keychain.setDeviceOnly(nil, for: key) }
        let auth = YandexDiskAuth()
        let credentials = YandexDiskCredentials(accessToken: "fixture-revoked-token", expires: Date.now.addingTimeInterval(3600), account: .init(uid: "fixture", display_name: nil, login: nil))
        let encoded = String(data: try JSONEncoder().encode(credentials), encoding: .utf8)!
        XCTAssertTrue(Keychain.setDeviceOnly(encoded, for: key)); XCTAssertTrue(auth.isSignedIn)
        try auth.invalidate(expectedToken: "old-unrelated-token")
        XCTAssertTrue(auth.isSignedIn, "Old clients cannot invalidate a new connection")
        try auth.invalidate(expectedToken: credentials.accessToken)
        XCTAssertFalse(auth.isSignedIn); XCTAssertNil(Keychain.get(key)); XCTAssertThrowsError(try auth.client())
        let expired = YandexDiskCredentials(accessToken: "fixture-expired-token", expires: Date.distantPast, account: credentials.account)
        XCTAssertFalse(expired.isValid)
        XCTAssertFalse(YandexDiskPhoto(id: "fixture", fingerprint: "sha", latitude: 91, longitude: 0, date: nil).isLocated)
    }

    func testReadOnlyPaginationAndRevokedAuthorization() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [YandexTestProtocol.self]
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel(); YandexTestProtocol.handler = nil }
        let client = YandexDiskClient(token: "test-only", accountID: "one", session: session)
        var requests = 0
        YandexTestProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET"); XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "OAuth test-only")
            requests += 1
            let offset = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "offset" }!.value!
            return (200, Data("{\"path\":\"disk:/Trips\",\"name\":\"Trips\",\"type\":\"dir\",\"_embedded\":{\"total\":2,\"items\":[{\"path\":\"disk:/Trips/f\(offset)\",\"name\":\"f\(offset)\",\"type\":\"dir\"}]}}".utf8))
        }
        let folders = try await client.folders(in: "disk:/Trips")
        XCTAssertEqual(folders.count, 2); XCTAssertEqual(requests, 2)
        YandexTestProtocol.handler = { _ in (401, Data()) }
        do { _ = try await client.folders(in: "disk:/Trips"); XCTFail("Revoked tokens must fail") }
        catch { XCTAssertEqual(error as? YandexDiskError, .signedOut) }
        let task = Task { try await client.folders(in: "disk:/Trips") }; task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled read must stop") } catch { XCTAssertTrue(error is CancellationError) }
    }
    func testScanUsesSelectedScopeAndResumesWithoutDuplicatingResources() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [YandexTestProtocol.self]
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel(); YandexTestProtocol.handler = nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let checkpoint = ImportCheckpointRepository(directory: dir)
        let selection = YandexDiskSelection(accountID: "one", path: "disk:/Trips")
        let client = YandexDiskClient(token: "test-only", accountID: "one", session: session)
        YandexTestProtocol.handler = { request in
            XCTAssertEqual(request.url!.path, "/v1/disk/resources")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            XCTAssertEqual(query.first { $0.name == "path" }?.value, "disk:/Trips")
            return (200, Data(#"{"path":"disk:/Trips","name":"Trips","type":"dir","_embedded":{"total":2,"items":[{"path":"disk:/Trips/a.jpg","name":"a.jpg","type":"file","resource_id":"r1","sha256":"hash","exif":{"gps_latitude":40.4093,"gps_longitude":49.8671,"date_time":"2025-10-12T00:00:00Z"}},{"path":"disk:/Other/b.jpg","name":"b.jpg","type":"file","resource_id":"r2","sha256":"hash","exif":{"gps_latitude":41.7151,"gps_longitude":44.8271}}]}}"#.utf8))
        }
        let first = try await client.scan(selection, checkpoint: checkpoint) { _, _ in }
        let second = try await client.scan(selection, checkpoint: checkpoint) { _, _ in }
        XCTAssertEqual(first.count, 1); XCTAssertEqual(second, first)
        XCTAssertEqual(checkpoint.yandexPhotos().count, 1)
        XCTAssertEqual(checkpoint.pending?.sourceIdentity, selection.checkpointIdentity)
        let mismatched = YandexDiskSelection(accountID: "two", path: selection.path)
        do { _ = try await client.scan(mismatched, checkpoint: checkpoint) { _, _ in }; XCTFail("Wrong account") }
        catch { XCTAssertEqual(error as? YandexDiskError, .accountChanged) }
    }
    func testMissingServerGPSDownloadsOriginalWithoutBearerAndResumesMetadata() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [YandexTestProtocol.self]
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel(); YandexTestProtocol.handler = nil }
        let imageFile = try image(.jpeg, date: false); defer { try? FileManager.default.removeItem(at: imageFile) }
        let imageData = try Data(contentsOf: imageFile)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let checkpoint = ImportCheckpointRepository(directory: dir)
        let client = YandexDiskClient(token: "fixture-token", accountID: "one", session: session)
        let selection = YandexDiskSelection(accountID: "one", path: "disk:/Trips")
        var downloads = 0
        YandexTestProtocol.handler = { request in
            if request.url!.host == "downloader.disk.yandex.ru" {
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization")); downloads += 1
                return (200, imageData)
            }
            if request.url!.path.hasSuffix("/download") {
                return (200, Data(#"{"href":"https://downloader.disk.yandex.ru/fixture","method":"GET","templated":false}"#.utf8))
            }
            return (200, Data(#"{"path":"disk:/Trips","name":"Trips","type":"dir","_embedded":{"total":1,"items":[{"path":"disk:/Trips/a.jpg","name":"a.jpg","type":"file","resource_id":"original","sha256":"hash","size":\#(imageData.count)}]}}"#.utf8))
        }
        let first = try await client.scan(selection, checkpoint: checkpoint) { _, _ in }
        XCTAssertEqual(first.count, 1); XCTAssertTrue(first[0].isLocated); XCTAssertNil(first[0].date)
        let second = try await client.scan(selection, checkpoint: checkpoint) { _, _ in }
        XCTAssertEqual(first, second); XCTAssertEqual(downloads, 1)
    }

    func testLocationsOnlyRepeatImportPreservesEditsAndPhotoCounts() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let profile = Profile(displayName: "Yandex fixture"); context.insert(profile)
        let row = PlaceMark(status: .visited, kind: .country, gazetteerID: "AZ", name: "Azerbaijan", countryISO2: "AZ", source: .manual)
        row.profile = profile; row.note = "Keep my correction"; row.photoCount = 7
        context.insert(row); try context.save()
        let before = row.updatedAt
        let location = ResolvedLocale(kind: .country, gazetteerID: "AZ", name: "Azerbaijan", countryISO2: "AZ", regionCode: nil, continentCode: "AS", lat: nil, lon: nil, firstDate: nil, lastDate: nil, photoCount: 0)
        for _ in 0..<2 { XCTAssertTrue(ImportEngine.merge([location], into: context, existing: [row], profile: profile, source: .imported).isEmpty) }
        XCTAssertEqual(row.photoCount, 7); XCTAssertEqual(row.note, "Keep my correction")
        XCTAssertEqual(row.updatedAt, before); XCTAssertEqual(row.source, .manual)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlaceMark>()), 1)
    }
    func testCredentialRedirectsCannotLeaveTheirOrigin() {
        let session = URLSession(configuration: .ephemeral); defer { session.invalidateAndCancel() }
        var request = URLRequest(url: URL(string: "https://cloud-api.yandex.net/v1/disk")!)
        request.setValue("OAuth fixture", forHTTPHeaderField: "Authorization")
        let task = session.dataTask(with: request)
        let response = HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: nil, headerFields: nil)!
        let policy = YandexDiskRedirectPolicy()
        var accepted: URLRequest?
        policy.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: URL(string: "https://example.com/steal")!)) { accepted = $0 }
        XCTAssertNil(accepted)
        policy.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: URL(string: "http://cloud-api.yandex.net/v1/disk")!)) { accepted = $0 }
        XCTAssertNil(accepted)
        policy.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request) { accepted = $0 }
        XCTAssertNotNil(accepted)
    }

    private func leg(_ points: [MovementSample], gap: Bool = false, excluded: Bool = false) -> MovementLeg {
        .init(deviceID: "fixture", start: points.first!.date, end: points.last!.date, mode: .walking, points: points, gap: gap, excluded: excluded)
    }
    func testMovementAtlasPreservesGapsExclusionsAndDateline() {
        let t = Date.now
        func p(_ n: Double, _ lon: Double) -> MovementSample { .init(date: t.addingTimeInterval(n), latitude: 30, longitude: lon, accuracy: 5) }
        let paths = MovementAtlasProjection.paths([leg([p(0, 179), p(60, -179)]), leg([p(120, 0), p(180, 1)], gap: true), leg([p(200, 2), p(260, 3)], excluded: true)])
        XCTAssertEqual(paths.count, 2)
        XCTAssertEqual(paths[0].coordinates.last!.longitude, 180)
        XCTAssertEqual(paths[1].coordinates.first!.longitude, -180)
        for path in paths { XCTAssertLessThanOrEqual(abs(path.coordinates.first!.longitude - path.coordinates.last!.longitude), 180) }
        var invalid = p(60, 1); invalid.accuracy = 5_000
        XCTAssertTrue(MovementAtlasProjection.paths([leg([p(0,0), invalid, p(120,2)])]).isEmpty)
    }
    func testMovementProjectionIsBoundedAndDoesNotEnableCapture() throws {
        let samples = (0..<2_000).map { MovementSample(date: Date(timeIntervalSince1970: Double($0 * 60)), latitude: 30, longitude: Double($0) * 0.0001, accuracy: 5) }
        let legs = (0..<600).map { index in var l = leg(samples); l.deviceID = "\(index)"; return l }
        let result = MovementAtlasProjection.paths(legs)
        XCTAssertEqual(result.count, MovementAtlasProjection.maximumPaths)
        XCTAssertTrue(result.allSatisfy { $0.coordinates.count <= MovementAtlasProjection.maximumPoints })
        XCTAssertEqual(Set(result.map(\.id)).count, result.count)
        let container = BenchFixtures.makeInMemoryContainer()
        XCTAssertTrue(try MovementAtlasProjection.load(container).isEmpty)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<MovementChunk>()), 0)
    }
    func testMovementRendersOnGlobeAndFlatMapAndToggleRemovesOnlyItsRoutes() {
        let path = MovementAtlasPath(id: "fixture", coordinates: [
            .init(latitude: 52.52, longitude: 13.405), .init(latitude: 53.55, longitude: 9.99)
        ])
        XCTAssertEqual(path.boundingCoordinates.count, 2)
        for style in [AtlasBaseMapStyle.globe, .standard] {
            var parent = MapKitAtlasView(movementPaths: [path]); parent.baseMapStyle = style
            let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 440, height: 600))
            map.setVisibleMapRect(.world, animated: false)
            let coordinator = parent.makeCoordinator(); coordinator.map = map
            coordinator.updateMovementRoutes()
            XCTAssertEqual(map.overlays.filter { $0 is MovementAtlasOverlay }.count, 1)
            let overlay = map.overlays.first!
            XCTAssertTrue(coordinator.mapView(map, rendererFor: overlay) is MKPolylineRenderer)
            let foreign = MKCircle(center: .init(latitude: 0, longitude: 0), radius: 100)
            map.addOverlay(foreign)
            parent.movementPaths = []; coordinator.parent = parent; coordinator.updateMovementRoutes()
            XCTAssertFalse(map.overlays.contains { $0 is MovementAtlasOverlay })
            XCTAssertTrue(map.overlays.contains { $0 === foreign })
        }
    }

    func testVoiceFinalSubmitsExactlyOnceAndCancellationRejectsLateResults() {
        let voice = RecordVoiceInput(); let first = voice.testBegin(); let before = voice.completionID
        voice.testReceive("Add Namibia to Next", final: true, id: first)
        XCTAssertFalse(voice.isListening); XCTAssertEqual(voice.completedTranscript, "Add Namibia to Next")
        XCTAssertNotEqual(before, voice.completionID)
        let done = voice.completionID
        voice.testReceive("late", final: true, id: first); XCTAssertEqual(done, voice.completionID)
        let second = voice.testBegin(); voice.stop()
        voice.testReceive("remove countries", final: true, id: second)
        XCTAssertEqual(done, voice.completionID)
    }
    func testVoiceSilenceAutomaticallyCompletesButCancellationDoesNot() async throws {
        let voice = RecordVoiceInput(); let id = voice.testBegin()
        voice.testReceive("Add Botswana to Next", id: id)
        try await Task.sleep(for: .seconds(3))
        XCTAssertEqual(voice.completedTranscript, "Add Botswana to Next"); XCTAssertFalse(voice.isListening)
        let done = voice.completionID; let next = voice.testBegin()
        voice.testReceive("cancel this", id: next); voice.stop()
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(done, voice.completionID)
    }
    func testNewEngineBenchmarks() throws {
        let samples = (0..<512).map { MovementSample(date: Date(timeIntervalSince1970: Double($0 * 60)), latitude: 30, longitude: Double($0) * 0.0001, accuracy: 5) }
        let legs = (0..<20).map { index in var l = leg(samples); l.deviceID = "\(index)"; return l }
        try Bench.measure("movement.atlas@small", op: "movement.atlas", tier: .small, iterations: 10) { XCTAssertFalse(MovementAtlasProjection.paths(legs).isEmpty) }
        let file = try image(.jpeg); defer { try? FileManager.default.removeItem(at: file) }
        try Bench.measure("yandex.metadata@small", op: "yandex.metadata", tier: .small, iterations: 10) { XCTAssertTrue(YandexDiskMetadata.original(file, id: "bench", fingerprint: "sha").isLocated) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); defer { try? FileManager.default.removeItem(at: dir) }
        let checkpoint = ImportCheckpointRepository(directory: dir)
        checkpoint.begin(kind: .yandex, sourceIdentity: "bench")
        checkpoint.appendYandexPhotos((0..<100).map { .init(id: "\($0)", fingerprint: "sha", latitude: 40, longitude: 49, date: nil) }, processed: 100, total: 100, sourceIdentity: "bench")
        try Bench.measure("importCheckpoint.yandexPhotos@small", op: "importCheckpoint.yandexPhotos", tier: .small, iterations: 10) { XCTAssertEqual(checkpoint.yandexPhotos().count, 100) }
    }
}
