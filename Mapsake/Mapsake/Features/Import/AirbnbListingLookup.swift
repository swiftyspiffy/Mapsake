import Foundation
import OSLog

/// Public listing metadata only. Never load an archive-supplied URL, follow a redirect,
/// execute scripts, load page resources, or attach a signed-in browser session.
nonisolated enum AirbnbListingLookup {
    enum Method: Sendable { case online, offline }
    typealias Location = AirbnbParser.Location
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static func validID(_ id: String) -> Bool {
        (1...20).contains(id.utf8.count) && id.utf8.allSatisfy { (48...57).contains($0) } && id.first != "0"
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func locations(for archive: AirbnbParser.Archive, method: Method,
                          fetch: Fetch? = nil,
                          progress: @MainActor @Sendable (Double) -> Void = { _ in }) async -> [String: Location] {
        guard method == .online, !Task.isCancelled else { return [:] }
        let ids = archive.listingIDs
        guard !ids.isEmpty else { return [:] }

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let load: Fetch = fetch ?? { try await session.data(for: $0) }
        var result: [String: Location] = [:]
        for (index, id) in ids.enumerated() {
            guard !Task.isCancelled else { return [:] }
            guard validID(id), let url = URL(string: "https://www.airbnb.com/rooms/\(id)") else { continue }
            do {
                let (data, response) = try await load(URLRequest(url: url, timeoutInterval: 8))
                guard let http = response as? HTTPURLResponse else { break }
                // Stop the batch on access, rate-limit or service errors. A removed
                // listing can still be followed by usable ones.
                if [401, 403, 429].contains(http.statusCode) || http.statusCode >= 500 { break }
                if http.statusCode == 200, http.url == url, !Task.isCancelled {
                    result[id] = location(in: data, for: id)
                }
            } catch {
                if Task.isCancelled { return [:] }
                Log.imports.error("Airbnb listing lookup unavailable. Using local matches.")
                break
            }
            await progress(Double(index + 1) / Double(ids.count))
        }
        Log.imports.info("Airbnb: located \(result.count) of \(ids.count) listings online")
        return result
    }

    /// Read the listing's schema.org VacationRental record, never map centers,
    /// nearby recommendations, or coordinates belonging to another listing.
    static func location(in data: Data, for id: String) -> Location? {
        let pattern = #"(?is)<script\b[^>]*\btype\s*=\s*["']application/ld\+json["'][^>]*>(.*?)</script\s*>"#
        guard data.count <= 5_000_000, let html = String(data: data, encoding: .utf8),
              let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(match.range(at: 1), in: html),
                  let record = try? JSONSerialization.jsonObject(with: Data(html[range].utf8)) as? [String: Any],
                  record["@type"] as? String == "VacationRental",
                  let identifier = record["identifier"] as? String else { continue }
            let decoded = Data(base64Encoded: identifier).flatMap { String(data: $0, encoding: .utf8) }
            guard identifier == id || decoded == "DemandStayListing:\(id)" else { continue }
            let coordinates = record["geo"] as? [String: Any] ?? record
            return Location(coordinates["latitude"] as? Double, coordinates["longitude"] as? Double)
        }
        return nil
    }
}
