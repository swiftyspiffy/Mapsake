import Foundation
import FoundationModels
import XCTest
@testable import Mapsake

private final class DiagnosticsYandexProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data) = try Self.handler!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: ["Retry-After": "1"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
}

@MainActor final class Mapsake122DiagnosticsTests: XCTestCase {
    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DiagnosticsYandexProtocol.self]
        return URLSession(configuration: config)
    }

    func testFeatureTrailEvictsOldestEventsAndHasAHardCapacity() {
        let buffer = FeatureLogBuffer(limit: 500)
        for i in 0..<260 { buffer.append(.init(date: .now, level: "NOTICE", category: "fixture", message: "\(i)")) }
        XCTAssertEqual(buffer.entries.count, 200)
        XCTAssertEqual(buffer.entries.first?.message, "60")
        XCTAssertEqual(buffer.entries.last?.message, "259")
        let disabled = FeatureLogBuffer(limit: 0)
        disabled.append(.init(date: .now, level: "NOTICE", category: "fixture", message: "omitted"))
        XCTAssertTrue(disabled.entries.isEmpty)
    }

    func testFeatureTrailAcceptsConcurrentSubsystemEventsWithoutGrowing() {
        let buffer = FeatureLogBuffer()
        DispatchQueue.concurrentPerform(iterations: 1_000) { i in
            buffer.append(.init(date: .now, level: "NOTICE", category: "fixture", message: "event\(i)"))
        }
        XCTAssertEqual(buffer.entries.count, 200)
        XCTAssertEqual(Set(buffer.entries.map(\.message)).count, 200)
    }

    func testErrorMetadataNeverExportsArbitraryDomainDescriptionOrUserInfo() {
        let secret = "private122-token-and-user-request"
        let error = NSError(domain: secret, code: -1009,
                            userInfo: [NSLocalizedDescriptionKey: secret, NSURLErrorFailingURLStringErrorKey: "https://example.com/\(secret)"])
        Log.feature("diagnostics.privacyFixture", "failed", status: 403, detail: "offline", error: error)
        let text = Log.featureText()
        XCTAssertTrue(text.contains("diagnostics.privacyFixture failed"))
        XCTAssertTrue(text.contains("errorCode=-1009"))
        XCTAssertFalse(text.contains(secret))
        XCTAssertFalse(text.contains("example.com"))
    }

    func testFeedbackLogsIncludeFeatureTrailIndependentlyOfOSLogRetention() {
        Log.feature("diagnostics.feedbackFixture", "succeeded", count: 3)
        let logs = FeedbackService.assembleLogs(device: "device fixture", imageDBText: "")
        XCTAssertTrue(logs.contains("--- feature events (this app launch) ---"))
        XCTAssertTrue(logs.contains("diagnostics.feedbackFixture succeeded count=3"))
        XCTAssertTrue(logs.contains("--- recent logs ---"))
    }

    func testModelErrorsExposeCaseLabelsWithoutAssociatedPromptContext() throws {
        if #available(iOS 26.0, *) {
            let secret = "private122-model-context"
            let context = LanguageModelSession.GenerationError.Context(debugDescription: secret)
            let errors: [(Error, String)] = [
                (LanguageModelSession.GenerationError.guardrailViolation(context), "guardrail"),
                (LanguageModelSession.GenerationError.decodingFailure(context), "model_decoding"),
                (LanguageModelSession.GenerationError.unsupportedLanguageOrLocale(context), "unsupported_locale"),
                (LanguageModelSession.GenerationError.assetsUnavailable(context), "model_assets_unavailable")
            ]
            for (error, expected) in errors {
                XCTAssertEqual(String(describing: RecordAssistantInterpreter.failureCode(error)), expected)
                Log.feature("diagnostics.modelFixture", "failed", detail: RecordAssistantInterpreter.failureCode(error), error: error)
            }
            XCTAssertFalse(Log.featureText().contains(secret))
        }
        XCTAssertEqual(String(describing: RecordAssistantInterpreter.failureCode(RecordAssistantError.changed)), "preview_stale")
        XCTAssertEqual(String(describing: RecordAssistantInterpreter.failureCode(CancellationError())), "cancelled")
    }

    func testProviderErrorParsingOnlyRetainsKnownMachineCodes() {
        let body = Data(#"{"error":"ForbiddenError","message":"private122-filename-and-token","description":"disk:/private122-file.jpg"}"#.utf8)
        XCTAssertEqual(String(describing: YandexDiskDiagnostics.providerCode(body)), "ForbiddenError")
        XCTAssertEqual(String(describing: YandexDiskDiagnostics.providerCode(Data(#"{"error":"private122-filename-and-token"}"#.utf8))), "unrecognized")
        XCTAssertEqual(String(describing: YandexDiskDiagnostics.providerCode(Data("invalid JSON".utf8))), "unavailable")
        XCTAssertEqual(String(describing: YandexDiskDiagnostics.providerCode(Data(repeating: 65, count: 20_000))), "unavailable")
    }

    func testEmptyDiskConnectsAndListsZeroFoldersWithoutPhotoRequests() async throws {
        let session = session(); defer { session.invalidateAndCancel(); DiagnosticsYandexProtocol.handler = nil }
        let client = YandexDiskClient(token: "fixture122-token", accountID: "fixture122-account", session: session)
        var requests = 0
        DiagnosticsYandexProtocol.handler = { request in
            requests += 1
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "OAuth fixture122-token")
            let path = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.path
            if path == "/v1/disk/" {
                return (200, Data(#"{"user":{"uid":"fixture122-account"},"used_space":0}"#.utf8))
            }
            XCTAssertEqual(path, "/v1/disk/resources")
            return (200, Data(#"{"path":"disk:/","name":"","type":"dir","_embedded":{"items":[],"total":0}}"#.utf8))
        }
        let owner = try await client.account()
        XCTAssertEqual(owner.uid, "fixture122-account")
        let folders = try await client.folders(in: "disk:/")
        XCTAssertTrue(folders.isEmpty); XCTAssertEqual(requests, 2)
        XCTAssertFalse(Log.featureText().contains("fixture122-token"))
        XCTAssertFalse(Log.featureText().contains("fixture122-account"))
    }

    func testReported403AccountReadIsDistinctFromAnEmptyFolder() async throws {
        let session = session(); defer { session.invalidateAndCancel(); DiagnosticsYandexProtocol.handler = nil }
        let client = YandexDiskClient(token: "fixture122-secret", accountID: "", session: session)
        var requests = 0
        DiagnosticsYandexProtocol.handler = { _ in
            requests += 1
            return (403, Data(#"{"error":"ForbiddenError","description":"private122-provider-body"}"#.utf8))
        }
        do { _ = try await client.account(); XCTFail("Denied account access must not become an empty successful import") }
        catch { XCTAssertEqual(error as? YandexDiskError, .accessDenied) }
        XCTAssertEqual(requests, 1, "Do not retry an unchanged permission denial")
        let logs = Log.featureText()
        XCTAssertTrue(logs.contains("yandex.account response status=403 code=ForbiddenError"))
        XCTAssertTrue(logs.contains("yandex.account failed"))
        XCTAssertFalse(logs.contains("fixture122-secret"))
        XCTAssertFalse(logs.contains("private122-provider-body"))
    }

    func testTransientYandexReadRetriesButCancellationStopsBeforeTheNetwork() async throws {
        let session = session(); defer { session.invalidateAndCancel(); DiagnosticsYandexProtocol.handler = nil }
        let client = YandexDiskClient(token: "fixture122", accountID: "", session: session)
        var requests = 0
        DiagnosticsYandexProtocol.handler = { _ in
            requests += 1
            if requests == 1 { return (429, Data(#"{"error":"TooManyRequestsError"}"#.utf8)) }
            return (200, Data(#"{"user":{"uid":"fixture122-account"}}"#.utf8))
        }
        _ = try await client.account()
        XCTAssertEqual(requests, 2)
        XCTAssertTrue(Log.featureText().contains("yandex.account retry count=1 status=429"))
        let task = Task { try await client.account() }; task.cancel()
        do { _ = try await task.value; XCTFail("Cancellation must stop the request") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(requests, 2)
    }

    func testFeatureTrailSnapshotRemainsBoundedDuringLongSessions() throws {
        for _ in 0..<250 { Log.feature("diagnostics.boundedFixture", "succeeded", count: 1) }
        try Bench.measure("diagnostics.featureTrail@small", op: "diagnostics.featureTrail", tier: .small,
                          iterations: 10, warmup: 1) {
            let text = Log.featureText()
            XCTAssertEqual(text.split(separator: "\n").count, 200)
            XCTAssertLessThan(text.utf8.count, 40_000)
        }
    }
}
