import Foundation
import XCTest
@testable import Mapsake

private final class DriveMetadataProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.badServerResponse) }
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status,
                httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

@MainActor
final class GoogleDriveTests: XCTestCase {
    private func callback(_ query: [URLQueryItem]) -> URL {
        var parts = URLComponents(string: "test-drive:/oauth2redirect")!
        parts.queryItems = query
        return parts.url!
    }
    private func selection(_ url: URL) throws -> GoogleDriveSelection {
        try GoogleDriveSelection(callback: url, state: "expected", redirectScheme: "test-drive")
    }
    private var validQuery: [URLQueryItem] {
        [.init(name: "state", value: "expected"), .init(name: "code", value: "code&with+symbols"),
         .init(name: "picked_file_ids", value: "photo-one,photo_two,photo-one")]
    }
    private func client(_ handler: @escaping (URLRequest) throws -> (Int, Data)) -> (GoogleDriveClient, URLSession) {
        DriveMetadataProtocol.handler = handler
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DriveMetadataProtocol.self]
        let session = URLSession(configuration: config)
        return (GoogleDriveClient(token: "fixture-token", session: session), session)
    }
    private func metadata(_ id: String, latitude: Double = 43.65, longitude: Double = -79.38) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["id": id, "mimeType": "image/jpeg", "imageMediaMetadata": [
            "time": "2026:10:20 12:30:00", "cameraMake": "Fixture", "cameraModel": "Camera",
            "location": ["latitude": latitude, "longitude": longitude, "altitude": 123.0]]])
    }

    func testPickerCallbackValidatesStateRedirectAndUniqueFields() throws {
        let value = try selection(callback(validQuery))
        XCTAssertEqual(value.code, "code&with+symbols")
        XCTAssertEqual(value.fileIDs, ["photo-one", "photo_two"])
        for field in ["state", "code", "picked_file_ids"] {
            XCTAssertThrowsError(try selection(callback(validQuery.filter { $0.name != field })), field)
            XCTAssertThrowsError(try selection(callback(validQuery + [.init(name: field, value: "duplicate")])), field)
        }
        let wrongState = validQuery.map { $0.name == "state" ? URLQueryItem(name: "state", value: "wrong") : $0 }
        XCTAssertThrowsError(try selection(callback(wrongState)))
        for base in ["other:/oauth2redirect", "test-drive://untrusted/oauth2redirect", "test-drive:/other"] {
            var parts = URLComponents(string: base)!; parts.queryItems = validQuery
            XCTAssertThrowsError(try selection(parts.url!))
        }
    }

    func testConsentCancellationIsRecognizedOnlyAfterStateValidation() {
        let cancelled = [URLQueryItem(name: "state", value: "expected"), .init(name: "error", value: "access_denied")]
        XCTAssertThrowsError(try selection(callback(cancelled))) {
            guard case GoogleDriveSelection.Invalid.cancelled = $0 else { return XCTFail("Expected cancellation") }
        }
        for query in [cancelled + [.init(name: "error", value: "access_denied")],
                      [.init(name: "state", value: "wrong"), .init(name: "error", value: "access_denied")],
                      [.init(name: "state", value: "expected"), .init(name: "error", value: "server_error")]] {
            XCTAssertThrowsError(try selection(callback(query))) {
                guard case GoogleDriveSelection.Invalid.callback = $0 else { return XCTFail("Untrusted error must not become cancellation") }
            }
        }
    }

    func testSelectedIDsAreBoundedAndCannotChangeRequestPaths() throws {
        XCTAssertEqual(try GoogleDriveSelection.validatedIDs(["a_1", "b-2", "a_1"]), ["a_1", "b-2"])
        XCTAssertEqual(try GoogleDriveSelection.validatedIDs([]), [])
        for invalid in [[""], ["../other"], ["a/b"], ["a?alt=media"], ["a#fragment"], ["a,b"],
                        [String(repeating: "a", count: 257)], Array(repeating: "a", count: 5001)] {
            XCTAssertThrowsError(try GoogleDriveSelection.validatedIDs(invalid))
        }
        var empty = validQuery; empty[2].value = ""
        XCTAssertEqual(try selection(callback(empty)).fileIDs, [])
    }

    func testOnlySelectedPhotoMetadataIsRequestedAndDuplicateIDsAreReadOnce() async throws {
        let (client, session) = client { request in
            let url = try XCTUnwrap(request.url)
            let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            let id = url.lastPathComponent
            XCTAssertTrue(["photo-one", "photo_two"].contains(id))
            XCTAssertEqual(parts.host, "www.googleapis.com")
            XCTAssertEqual(parts.path, "/drive/v3/files/\(id)")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-token")
            XCTAssertEqual(Set(parts.queryItems!.map(\.name)), ["fields", "supportsAllDrives"])
            let fields = try XCTUnwrap(parts.queryItems?.first { $0.name == "fields" }?.value)
            XCTAssertTrue(fields.contains("imageMediaMetadata"))
            XCTAssertFalse(fields.contains("thumbnailLink")); XCTAssertFalse(fields.contains("webContentLink"))
            return (200, try JSONSerialization.data(withJSONObject: ["id": id, "mimeType": "image/jpeg", "imageMediaMetadata": [
                "time": "2026:10:20 12:30:00", "cameraMake": "Fixture", "cameraModel": "Camera",
                "location": ["latitude": 43.65, "longitude": -79.38, "altitude": 123.0]]]))
        }
        defer { session.invalidateAndCancel(); DriveMetadataProtocol.handler = nil }
        var progress: [Int] = []
        let photos = try await client.locatedPhotos(fileIDs: ["photo-one", "photo_two", "photo-one"]) { progress.append($0) }
        XCTAssertEqual(photos.map(\.id), ["photo-one", "photo_two"])
        XCTAssertEqual(progress, [1, 2])
        XCTAssertEqual(photos[0].lat, 43.65); XCTAssertEqual(photos[0].lon, -79.38)
        XCTAssertEqual(photos[0].device, "Fixture Camera"); XCTAssertEqual(photos[0].altitude, 123)
        XCTAssertNotNil(photos[0].date)
    }

    func testMissingAndInvalidPhotoLocationsAreSkipped() async throws {
        let invalid = try metadata("invalid", latitude: 91)
        let (client, session) = client { request in
            switch request.url!.lastPathComponent {
            case "no-gps": return (200, Data(#"{"id":"no-gps","mimeType":"image/jpeg"}"#.utf8))
            case "folder": return (200, Data(#"{"id":"folder","mimeType":"application/vnd.google-apps.folder"}"#.utf8))
            default: return (200, invalid)
            }
        }
        defer { session.invalidateAndCancel(); DriveMetadataProtocol.handler = nil }
        let photos = try await client.locatedPhotos(fileIDs: ["no-gps", "folder", "invalid"])
        XCTAssertTrue(photos.isEmpty)
    }

    func testFailedOrMismatchedMetadataDoesNotReturnPartialImport() async throws {
        let good = try metadata("good"), wrong = try metadata("different-file")
        for (status, data) in [(403, Data()), (200, wrong), (200, Data("invalid json".utf8))] {
            let (client, session) = client { request in
                request.url!.lastPathComponent == "good" ? (200, good) : (status, data)
            }
            defer { session.invalidateAndCancel(); DriveMetadataProtocol.handler = nil }
            do {
                _ = try await client.locatedPhotos(fileIDs: ["good", "bad"])
                XCTFail("A failed selected file must not return a partial import")
            } catch { }
        }
    }

    func testCancellationStopsBeforeAnotherSelectedPhotoIsRead() async throws {
        let first = try metadata("first")
        let (client, session) = client { request in
            XCTAssertEqual(request.url!.lastPathComponent, "first", "Cancellation must stop the next request")
            return (200, first)
        }
        defer { session.invalidateAndCancel(); DriveMetadataProtocol.handler = nil }
        let task = Task {
            try await client.locatedPhotos(fileIDs: ["first", "second"]) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError { }
        catch { XCTFail("Expected cancellation, got \(type(of: error))") }
    }
}
