//
//  ImmichClient.swift
//  Mapsake
//
//  Minimal client for a self-hosted Immich server. We use GET /api/map/markers,
//  which returns every located asset (lat/lon) already reverse-geocoded by Immich
//  (city/state/country) — so importing from Immich needs no on-device geocoding.
//
//  Auth: an API key the user generates in Immich (Account Settings → API Keys),
//  sent as the `x-api-key` header.
//

import Foundation
import CryptoKit
import OSLog

/// One located asset from Immich's map. Mirrors MapMarkerResponseDto.
nonisolated struct ImmichMarker: Decodable, Sendable {
    let id: String
    let lat: Double
    let lon: Double
    let city: String?
    let state: String?
    let country: String?
}

/// A located Immich asset with its capture date (from /api/search/metadata, which —
/// unlike /api/map/markers — includes `localDateTime`, so the timeline + time-spent work).
/// `id` lets us cache the asset + fetch its thumbnail later (the place inspector).
nonisolated struct ImmichLocatedAsset: Codable, Equatable, Sendable {
    let id: String
    let lat: Double, lon: Double
    let city: String?, state: String?, country: String?
    let date: Date?
    /// Capture device, from EXIF `model` (e.g. "iPhone 17 Pro Max") — matches the Photos import's
    /// device string so the device filter unifies the same camera across both sources. Immich does
    /// NOT expose GPS altitude or speed, so those stay nil (the altitude/speed filters can't apply).
    let device: String?
}

enum ImmichError: LocalizedError {
    case badConfig
    case http(Int)
    case decode

    var errorDescription: String? {
        switch self {
        case .badConfig: String(localized: "Enter a server URL and API key. HTTP is only allowed for local Immich servers.")
        case .http(401), .http(403): String(localized: "The API key was rejected.")
        case .http(let code): String(localized: "Server returned HTTP \(code).")
        case .decode: String(localized: "Couldn't read the response from Immich.")
        }
    }
}

nonisolated struct ImmichClient {
    let baseURL: URL
    let apiKey: String

    /// Binds resumable pages to both the server and credential without writing the API key to the
    /// checkpoint manifest. A changed account/key at the same server starts a clean import.
    var checkpointIdentity: String {
        let digest = SHA256.hash(data: Data(apiKey.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return "\(baseURL.absoluteString)#\(digest)"
    }

    init?(urlString: String, apiKey: String) {
        var s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, let url = URL(string: s),
              url.isHTTPS || ImmichLocalHTTP(url) != nil,
              url.query == nil, url.fragment == nil else { return nil }
        baseURL = url
        self.apiKey = key
    }

    private func request(_ path: String) -> URLRequest {
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 60
        return req
    }

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url else { throw ImmichError.badConfig }
        var request = request
        let session: URLSession
        if url.isHTTPS {
            session = .sameOriginHTTPS
        } else {
            guard let local = ImmichLocalHTTP(url) else { throw ImmichError.badConfig }
            request.url = try await local.destination()
            session = ImmichLocalHTTP.session
        }
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        return try await session.data(for: request)
    }

    /// Fetches all located assets. One request; can be a few MB for large libraries.
    func mapMarkers() async throws -> [ImmichMarker] {
        Log.immich.info("GET map/markers from Immich")
        let (data, response) = try await send(request("api/map/markers"))
        guard let http = response as? HTTPURLResponse else {
            Log.immich.error("map/markers: no HTTP response"); throw ImmichError.http(-1)
        }
        guard http.statusCode == 200 else {
            Log.immich.error("map/markers HTTP \(http.statusCode, privacy: .public)"); throw ImmichError.http(http.statusCode)
        }
        do {
            let markers = try JSONDecoder().decode([ImmichMarker].self, from: data)
            Log.immich.info("map/markers: \(markers.count, privacy: .public) located assets")
            return markers
        } catch {
            Log.immich.error("map/markers decode failed: \(error.localizedDescription, privacy: .public)")
            throw ImmichError.decode
        }
    }

    private struct MetadataSearch: Decodable {
        struct Assets: Decodable { let total: Int?; let items: [Item]; let nextPage: String? }
        struct Item: Decodable { let id: String; let localDateTime: String?; let fileCreatedAt: String?; let exifInfo: Exif? }
        struct Exif: Decodable {
            let latitude: Double?; let longitude: Double?
            let city: String?; let state: String?; let country: String?
            let model: String?   // capture device, e.g. "iPhone 17 Pro Max"
        }
        let assets: Assets
    }

    /// Fetch one asset's thumbnail bytes (the place inspector shows Immich photos that aren't in the
    /// local Photos library). Returns nil on any error so the UI can fall back to a placeholder.
    func thumbnail(assetID: String, size: String = "thumbnail") async -> Data? {
        guard var comps = URLComponents(url: baseURL.appendingPathComponent("api/assets/\(assetID)/thumbnail"),
                                        resolvingAgainstBaseURL: false) else { return nil }
        comps.queryItems = [URLQueryItem(name: "size", value: size)]   // "thumbnail" (grid) or "preview" (viewer)
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("image/*", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 30
        guard let (data, resp) = try? await send(req),
              (resp as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else {
            Log.immich.debug("thumbnail fetch failed for an asset"); return nil
        }
        return data
    }

    /// Every GPS-located asset with its place + capture date, via paginated
    /// POST /api/search/metadata (`withExif`). Used by the import so marks carry dates.
    /// `progress(scanned, total)` is called after each page (total is 0 if the server
    /// doesn't report one), so the import screen can show a bar / percentage / ETA.
    func locatedAssets(startPage: Int = 1,
                       scannedAtStart: Int = 0,
                       accumulated: [ImmichLocatedAsset] = [],
                       progress: ((Int, Int) -> Void)? = nil,
                       onPage: (([ImmichLocatedAsset], Int, Int, Int, Bool) -> Void)? = nil) async throws -> [ImmichLocatedAsset] {
        try await Log.measure("immich.locatedAssets") {
            try await locatedAssetsImpl(startPage: startPage, scannedAtStart: scannedAtStart,
                                        accumulated: accumulated, progress: progress, onPage: onPage)
        }
    }

    private func locatedAssetsImpl(startPage: Int,
                                   scannedAtStart: Int,
                                   accumulated: [ImmichLocatedAsset],
                                   progress: ((Int, Int) -> Void)? = nil,
                                   onPage: (([ImmichLocatedAsset], Int, Int, Int, Bool) -> Void)? = nil) async throws -> [ImmichLocatedAsset] {
        Log.immich.info("POST search/metadata (paged) from Immich")
        var out = accumulated
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        var page = max(1, startPage)
        let size = 1000
        var scanned = max(0, scannedAtStart)
        var total = 0
        while page <= 500 {   // safety cap (~500k assets)
            var req = request("api/search/metadata")
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["page": page, "size": size, "withExif": true])
            let (data, response) = try await send(req)
            guard let http = response as? HTTPURLResponse else {
                Log.immich.error("search/metadata page \(page, privacy: .public): no HTTP response"); throw ImmichError.http(-1)
            }
            guard http.statusCode == 200 else {
                Log.immich.error("search/metadata page \(page, privacy: .public) HTTP \(http.statusCode, privacy: .public)")
                throw ImmichError.http(http.statusCode)
            }
            guard let decoded = try? JSONDecoder().decode(MetadataSearch.self, from: data) else {
                Log.immich.error("search/metadata page \(page, privacy: .public): decode failed"); throw ImmichError.decode
            }
            total = decoded.assets.total ?? total
            var pageAssets: [ImmichLocatedAsset] = []
            for item in decoded.assets.items {
                guard let lat = item.exifInfo?.latitude, let lon = item.exifInfo?.longitude,
                      !(lat == 0 && lon == 0) else { continue }
                let str = item.localDateTime ?? item.fileCreatedAt
                let date = str.flatMap { withFraction.date(from: $0) ?? plain.date(from: $0) }
                let model = item.exifInfo?.model
                pageAssets.append(ImmichLocatedAsset(
                    id: item.id, lat: lat, lon: lon, city: item.exifInfo?.city,
                    state: item.exifInfo?.state, country: item.exifInfo?.country, date: date,
                    device: (model?.isEmpty == false) ? model : nil
                ))
            }
            out.append(contentsOf: pageAssets)
            scanned += decoded.assets.items.count
            progress?(scanned, total)
            Log.immich.debug("search/metadata page \(page): scanned \(scanned)/\(total), \(out.count) located")
            let complete = decoded.assets.nextPage == nil || decoded.assets.items.isEmpty
            let nextPage = decoded.assets.nextPage.flatMap(Int.init) ?? (page + 1)
            onPage?(pageAssets, nextPage, scanned, total, complete)
            if complete { break }
            page = nextPage
        }
        Log.immich.info("search/metadata done: \(out.count, privacy: .public) located assets across \(page, privacy: .public) page(s)")
        return out
    }
}

/// Persisted Immich connection: URL in UserDefaults, API key in the Keychain.
enum ImmichConfig {
    private static let urlKey = "immich.url"
    private static let keyKey = "immich.apikey"

    static var urlString: String {
        get { UserDefaults.standard.string(forKey: urlKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: urlKey) }
    }

    static var apiKey: String {
        get { Keychain.get(keyKey) ?? "" }
        set { Keychain.set(newValue, for: keyKey) }
    }

    static var isConfigured: Bool { client() != nil }

    static func save(_ client: ImmichClient) -> Bool {
        guard Keychain.set(client.apiKey, for: keyKey) else { return false }
        urlString = client.baseURL.absoluteString
        return true
    }

    static func client() -> ImmichClient? { ImmichClient(urlString: urlString, apiKey: apiKey) }
}
