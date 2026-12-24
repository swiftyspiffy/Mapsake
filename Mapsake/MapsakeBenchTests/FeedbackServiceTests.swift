//
//  FeedbackServiceTests.swift
//  MapsakeBenchTests
//
//  The feedback uploader is intentionally component-based: accepted parts survive a connection
//  failure and the next attempt must query the manifest instead of uploading them again.
//

import Foundation
import CloudKit
import XCTest
@testable import Mapsake

private final class FeedbackURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.badServerResponse) }
            var captured = request
            // URLSession may expose even a small JSON body as a stream to URLProtocol.
            if captured.httpBody == nil, let stream = captured.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var body = Data()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while true {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
                    if count == 0 { break }
                    body.append(contentsOf: buffer.prefix(count))
                }
                captured.httpBodyStream = nil
                captured.httpBody = body
            }
            let (status, data) = try handler(captured)
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@MainActor
final class FeedbackServiceTests: XCTestCase {
    func testRetiredMapIsEmptyAndCannotBeRepublishedByAStaleProfile() {
        let record = CKRecord(recordType: "SharedMap")
        record["displayName"] = "Sample" as CKRecordValue
        record["payload"] = Data([1]) as CKRecordValue
        XCTAssertFalse(FriendShareService.isRetired(record))
        FriendShareService.retire(record)
        XCTAssertTrue(FriendShareService.isRetired(record))
        XCTAssertNil(record["payload"])
        XCTAssertNil(record["displayName"])
    }

    func testSupportExportsOmitSharingSecrets() throws {
        let secret = UUID().uuidString
        let value: [String: Any] = ["shareCode": secret, "nested": [["viaToken": secret, "code": secret]],
                                    "inviteLink": secret, "recordName": secret, "CD_publicManageKey": secret,
                                    "userRecordID": secret, "count": 4]
        let data = try JSONSerialization.data(withJSONObject: SupportPrivacy.diagnostic(value, friends: true))
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains(secret))
        XCTAssertTrue(text.contains("count"))
        let logs = SupportPrivacy.logs("Invite \(secret) https://mapsake.app/f/private SharedMap \(secret)")
        XCTAssertFalse(logs.contains(secret))
        XCTAssertFalse(logs.contains("private"))
    }

    func testPublicMapAssetsAreSealed() throws {
        let key = PublicShareService.newManagementKey()
        XCTAssertNotEqual(key, PublicShareService.newManagementKey())
        let message = Data("a private snapshot".utf8)
        let sealed = try PublicShareService.seal(message, id: "demo", part: "payload", key: key)
        XCTAssertNil(sealed.range(of: message))
        XCTAssertEqual(sealed.count, message.count + 28)
    }

    private var session: URLSession!

    override func setUp() {
        super.setUp()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FeedbackURLProtocol.self]
        session = URLSession(configuration: configuration)
        FeedbackService.transportSession = session
        FeedbackService.retryDelay = { _ in }
        FeedbackService.discardPendingUploadsForTesting()
    }

    override func tearDown() {
        FeedbackService.discardPendingUploadsForTesting()
        FeedbackService.transportSession = .shared
        FeedbackService.retryDelay = { attempt in
            try await Task.sleep(for: .seconds(1 << attempt))
        }
        FeedbackURLProtocol.handler = nil
        session.invalidateAndCancel()
        session = nil
        super.tearDown()
    }

    func test_componentRetriesThreeTimesThenCompletes() async {
        let lock = NSLock()
        var partAttempts = 0
        FeedbackURLProtocol.handler = { request in
            lock.lock(); defer { lock.unlock() }
            let path = request.url?.path ?? ""
            if request.httpMethod == "POST", path.hasSuffix("/api/feedback/sessions") {
                return (201, Self.sessionJSON(uploaded: []))
            }
            if request.httpMethod == "PUT", path.hasSuffix("/parts/logs") {
                partAttempts += 1
                return partAttempts < 4 ? (500, Data()) : (200, Data("{\"ok\":true}".utf8))
            }
            if request.httpMethod == "POST", path.hasSuffix("/complete") {
                return (200, Data("{\"ok\":true,\"status\":\"complete\"}".utf8))
            }
            return (404, Data())
        }

        let outcome = await FeedbackService.submit(
            category: "Bug / Error", message: "Retry this component", contact: "",
            attachments: [], logs: "diagnostic"
        )

        XCTAssertTrue(outcome.ok)
        XCTAssertEqual(partAttempts, 4, "one initial attempt plus three automatic retries")
        XCTAssertTrue(FeedbackService.pendingUploads.isEmpty)
    }

    func test_resumeUsesServerManifestAndSkipsAcceptedPart() async throws {
        let lock = NSLock()
        var putAttempts = 0
        FeedbackURLProtocol.handler = { request in
            lock.lock(); defer { lock.unlock() }
            let path = request.url?.path ?? ""
            if request.httpMethod == "POST", path.hasSuffix("/api/feedback/sessions") {
                return (201, Self.sessionJSON(uploaded: []))
            }
            if request.httpMethod == "PUT", path.hasSuffix("/parts/logs") {
                putAttempts += 1
                return (500, Data())
            }
            return (404, Data())
        }
        let failed = await FeedbackService.submit(
            category: "Bug / Error", message: "Resume me", contact: "test@example.com",
            attachments: [], logs: "durable diagnostic"
        )
        XCTAssertFalse(failed.ok)
        XCTAssertEqual(putAttempts, 4)
        let pending = try XCTUnwrap(FeedbackService.pendingUploads.first)

        FeedbackURLProtocol.handler = { request in
            lock.lock(); defer { lock.unlock() }
            let path = request.url?.path ?? ""
            if request.httpMethod == "GET", path.hasSuffix("/feedback-test-id") {
                return (200, Self.statusJSON(uploaded: ["logs"]))
            }
            if request.httpMethod == "POST", path.hasSuffix("/complete") {
                return (200, Data("{\"ok\":true,\"status\":\"complete\"}".utf8))
            }
            if request.httpMethod == "PUT" {
                XCTFail("an accepted component must not be uploaded again")
            }
            return (404, Data())
        }

        let resumed = await FeedbackService.resumePending(id: pending.id)
        XCTAssertTrue(resumed.ok)
        XCTAssertEqual(putAttempts, 4)
        XCTAssertTrue(FeedbackService.pendingUploads.isEmpty)
    }

    func testStorageOptInHasIndependentResumablePartAndAllFiveMediaSlots() async throws {
        for enabled in [false, true] {
            let lock = NSLock()
            var uploaded = Set<String>()
            FeedbackURLProtocol.handler = { request in
                lock.lock(); defer { lock.unlock() }
                let path = request.url!.path
                if request.httpMethod == "POST", path.hasSuffix("/sessions") {
                    var body = request.httpBody ?? Data()
                    if let stream = request.httpBodyStream {
                        stream.open(); defer { stream.close() }
                        var buffer = [UInt8](repeating: 0, count: 4096)
                        while stream.hasBytesAvailable {
                            let count = stream.read(&buffer, maxLength: buffer.count)
                            if count <= 0 { break }
                            body.append(contentsOf: buffer.prefix(count))
                        }
                    }
                    let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                    let parts = try XCTUnwrap(manifest["expectedParts"] as? [String])
                    XCTAssertEqual(parts.contains("storageDiagnostics"), enabled)
                    XCTAssertEqual(parts.filter { $0.hasPrefix("attachment.") }.count, 5)
                    return (201, Self.sessionJSON(uploaded: []))
                }
                if request.httpMethod == "PUT" {
                    let part = request.url!.lastPathComponent
                    uploaded.insert(part)
                    if part == "storageDiagnostics" {
                        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
                        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Mapsake-Filename"), "storage-diagnostics.json")
                    }
                    return (200, Data("{}".utf8))
                }
                if path.hasSuffix("/complete") { return (200, Data("{}".utf8)) }
                return (404, Data())
            }
            let outcome = await FeedbackService.submit(category: "Bug / Error", message: "Storage \(enabled)",
                contact: "", attachments: (0..<5).map { .init(data: Data([1]), filename: "photo\($0).jpg", mime: "image/jpeg") },
                storageDiagnostics: enabled ? Data("{\"reportKind\":\"mapsake.storage\"}".utf8) : nil)
            XCTAssertTrue(outcome.ok)
            XCTAssertEqual(uploaded.count, enabled ? 6 : 5)
            XCTAssertTrue(FeedbackService.pendingUploads.isEmpty)
        }
    }

    func testStorageReportSurvivesInterruptedCompletionAndResumesWithoutUploadingAgain() async throws {
        FeedbackURLProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/sessions") { return (201, Self.sessionJSON(uploaded: [])) }
            if path.hasSuffix("/storageDiagnostics") { return (200, Data("{}".utf8)) }
            return (503, Data())
        }
        let outcome = await FeedbackService.submit(category: "Bug / Error", message: "Storage resume", contact: "",
            attachments: [], storageDiagnostics: Data("{\"reportKind\":\"mapsake.storage\"}".utf8))
        XCTAssertFalse(outcome.ok)
        let pending = try XCTUnwrap(FeedbackService.pendingUploads.first)
        FeedbackURLProtocol.handler = { request in
            if request.httpMethod == "GET" { return (200, Self.statusJSON(uploaded: ["storageDiagnostics"])) }
            XCTAssertNotEqual(request.httpMethod, "PUT", "Accepted storage report must not be sent twice")
            return (200, Data("{}".utf8))
        }
        let resumed = await FeedbackService.resumePending(id: pending.id)
        XCTAssertTrue(resumed.ok)
        XCTAssertTrue(FeedbackService.pendingUploads.isEmpty)
    }

    func testStorageSendRetryReusesIdenticalDraftButFreshReportsAndOptOutStaySeparate() async {
        let lock = NSLock()
        var creations = 0
        FeedbackURLProtocol.handler = { request in
            lock.lock(); defer { lock.unlock() }
            let path = request.url!.path
            if request.httpMethod == "POST", path.hasSuffix("/sessions") {
                creations += 1
                return (201, Self.sessionJSON(uploaded: []))
            }
            if request.httpMethod == "GET" {
                return (200, Self.statusJSON(uploaded: ["storageDiagnostics"]))
            }
            if request.httpMethod == "PUT" { return (200, Data("{}".utf8)) }
            return (503, Data()) // Keep the draft after interrupted completion.
        }
        let first = Data("{\"reportKind\":\"mapsake.storage\",\"capture\":1}".utf8)
        let fresh = Data("{\"reportKind\":\"mapsake.storage\",\"capture\":2}".utf8)
        let attempts: [(Data?, Int)] = [(first, 1), (first, 1), (fresh, 2), (nil, 3), (nil, 3)]
        for (report, expectedDrafts) in attempts {
            let outcome = await FeedbackService.submit(category: "Bug / Error", message: "Same storage issue",
                contact: "", attachments: [], storageDiagnostics: report)
            XCTAssertFalse(outcome.ok)
            XCTAssertEqual(creations, expectedDrafts, "Retrying Send must reuse the exact report, not duplicate it")
            XCTAssertEqual(FeedbackService.pendingUploads.count, expectedDrafts,
                "Fresh captures and opting out must not silently reuse an older storage attachment")
        }
    }

    func testDetailedStorageCannotBeSubmittedOrResumedFromOrdinaryFeedback() async throws {
        let data = Data("{\"reportKind\":\"mapsake.storage\",\"detailLevel\":\"detailed\",\"files\":[{\"relativePath\":\"/private-name.json\"}]}".utf8)
        FeedbackURLProtocol.handler = { _ in
            XCTFail("Standard feedback must not contact the network for a detailed report")
            return (500, Data())
        }
        let denied = await FeedbackService.submit(category: "Bug / Error", message: "Detailed storage",
            contact: "", attachments: [], storageDiagnostics: data)
        XCTAssertFalse(denied.ok)
        XCTAssertTrue(FeedbackService.pendingUploads(origin: .advanced).isEmpty)

        FeedbackURLProtocol.handler = { request in
            if request.httpMethod == "POST", request.url!.path.hasSuffix("/sessions") {
                return (201, Self.sessionJSON(uploaded: []))
            }
            return (503, Data()) // Keep the original payload for explicit resume.
        }
        let interrupted = await FeedbackService.submit(category: "Bug / Error", message: "Detailed storage",
            contact: "", attachments: [], storageDiagnostics: data, origin: .advanced)
        XCTAssertFalse(interrupted.ok)
        let pending = try XCTUnwrap(FeedbackService.pendingUploads(origin: .storageInspector).first)
        XCTAssertTrue(pending.requiresDetailedStorageConsent)
        XCTAssertTrue(FeedbackService.pendingUploads.isEmpty)
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: false)
        let root = support.appendingPathComponent("PendingFeedback")
        let directChildren = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        XCTAssertFalse(directChildren.contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) },
                       "Older builds must not discover detailed reports through their normal retry list")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Detailed/\(pending.id.uuidString)/manifest.json").path))
        FeedbackURLProtocol.handler = { _ in
            XCTFail("Standard resume must not send private filenames")
            return (500, Data())
        }
        let blockedResume = await FeedbackService.resumePending(id: pending.id)
        XCTAssertFalse(blockedResume.ok)
        XCTAssertEqual(FeedbackService.pendingUploads(origin: .advanced).count, 1)
        FeedbackURLProtocol.handler = { request in
            if request.httpMethod == "GET" { return (200, Self.statusJSON(uploaded: [])) }
            if request.httpMethod == "PUT" {
                XCTAssertTrue(request.url!.path.hasSuffix("/storageDiagnostics"))
                return (200, Data("{}".utf8))
            }
            return (200, Data("{}".utf8))
        }
        let resumed = await FeedbackService.resumePending(id: pending.id, origin: .storageInspector)
        XCTAssertTrue(resumed.ok)
        XCTAssertTrue(FeedbackService.pendingUploads(origin: .advanced).isEmpty)
    }


    func testMovementAttachmentRequiresConsentAndRetryCannotResurrectOptedOutData() async throws {
        let url = TemporaryFileStore.makeURL(prefix: "feedback-movement-test",pathExtension: "zip")
        try Data("synthetic precise route evidence".utf8).write(to: url)
        defer { TemporaryFileStore.remove(url) }
        FeedbackURLProtocol.handler = { _ in XCTFail("Unconsented Movement must not reach the network"); return (500,Data()) }
        let blocked = await FeedbackService.submit(category: "Bug / Error",message: "Movement consent fixture",contact: "",attachments: [],movementDiagnostics: url)
        XCTAssertFalse(blocked.ok)
        XCTAssertTrue(FeedbackService.pendingUploads.isEmpty)
        FeedbackURLProtocol.handler = { request in
            if request.httpMethod == "POST" { return (201,Self.sessionJSON(uploaded: [])) }
            return (500,Data())
        }
        let failed = await FeedbackService.submit(category: "Bug / Error",message: "Movement consent fixture",contact: "",attachments: [],movementDiagnostics: url,allowMovementData: true)
        XCTAssertFalse(failed.ok)
        let pending = try XCTUnwrap(FeedbackService.pendingUploads.first)
        XCTAssertTrue(pending.requiresMovementDataConsent)
        let support = try FileManager.default.url(for: .applicationSupportDirectory,in: .userDomainMask,appropriateFor: nil,create: false)
        let root = support.appendingPathComponent("PendingFeedback")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Movement/\(pending.id.uuidString)/manifest.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Detailed/\(pending.id.uuidString)/manifest.json").path),"Older builds must never discover raw routes through detailed-storage retry")
        FeedbackURLProtocol.handler = { _ in XCTFail("Resuming needs fresh Movement consent"); return (500,Data()) }
        let refusedResume = await FeedbackService.resumePending(id: pending.id)
        XCTAssertFalse(refusedResume.ok)
        FeedbackURLProtocol.handler = { request in
            if request.httpMethod == "POST",request.url!.path.hasSuffix("/sessions") {
                let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as! [String:Any]
                XCTAssertEqual(body["expectedParts"] as? [String],["logs"])
                return (201,Self.sessionJSON(uploaded: []))
            }
            XCTAssertFalse(request.url!.path.contains("movementDiagnostics"))
            return (200,Data("{}".utf8))
        }
        let optedOut = await FeedbackService.submit(category: "Bug / Error",message: "Movement consent fixture",contact: "",attachments: [],logs: "ordinary diagnostic")
        XCTAssertTrue(optedOut.ok)
        XCTAssertTrue(try XCTUnwrap(FeedbackService.pendingUploads.first).requiresMovementDataConsent)
        FeedbackURLProtocol.handler = { request in
            if request.httpMethod == "GET" { return (200,Self.statusJSON(uploaded: ["movementDiagnostics"])) }
            XCTAssertFalse(request.httpMethod == "PUT", "Accepted raw-route bytes must not be uploaded twice")
            return (200,Data("{}".utf8))
        }
        let resumed = await FeedbackService.resumePending(id: pending.id,allowMovementData: true)
        XCTAssertTrue(resumed.ok)
        XCTAssertTrue(FeedbackService.pendingUploads.isEmpty)
    }

    private static func sessionJSON(uploaded: [String]) -> Data {
        Data("""
        {"id":"feedback-test-id","token":"capability-token","status":"uploading",\
        "uploadedParts":\(json(uploaded)),"expectedParts":["logs"],"expiresAt":"2030-01-01T00:00:00Z"}
        """.utf8)
    }

    private static func statusJSON(uploaded: [String]) -> Data {
        Data("""
        {"id":"feedback-test-id","status":"uploading","uploadedParts":\(json(uploaded)),\
        "expectedParts":["logs"],"expiresAt":"2030-01-01T00:00:00Z"}
        """.utf8)
    }

    private static func json(_ values: [String]) -> String {
        let data = try! JSONEncoder().encode(values)
        return String(decoding: data, as: UTF8.self)
    }
}
