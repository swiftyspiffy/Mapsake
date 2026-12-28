#if RELEASE_LAUNCH_TEST
import Foundation

/// Supply only the UI runner's in-memory fixture. No loopback listener or TLS exception.
nonisolated final class ImportFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "import.invalid" && request.url?.isHTTPS == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let fixture = ProcessInfo.processInfo.environment["MAPSAKE_IMPORT_FIXTURE"],
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
                  "Content-Type": url.pathExtension == "json" ? "application/json" : "text/csv",
                  "Content-Disposition": "attachment; filename=\"\(url.lastPathComponent)\""
              ]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(fixture.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
#endif
