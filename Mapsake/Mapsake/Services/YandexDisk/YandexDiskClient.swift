#if !os(tvOS) && !APPCLIP
import Foundation
import ImageIO
import CryptoKit
import OSLog

nonisolated struct YandexDiskAccount: Codable, Equatable, Sendable {
    let uid: String
    let display_name: String?
    let login: String?
    var title: String { display_name ?? login ?? uid }
}
nonisolated struct YandexDiskSelection: Codable, Equatable, Sendable {
    let accountID: String
    let path: String
    var checkpointIdentity: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return String(data: (try? encoder.encode(self)) ?? Data(), encoding: .utf8) ?? ""
    }
    static func contains(_ child: String, in folder: String) -> Bool {
        guard folder.hasPrefix("disk:/"), child.hasPrefix("disk:/"),
              !child.split(separator: "/").contains(".."), !child.contains("\0") else { return false }
        let base = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        return child == base || child.hasPrefix(base + "/")
    }
}
nonisolated struct YandexDiskPhoto: Codable, Equatable, Sendable {
    let id: String
    let fingerprint: String
    let latitude: Double?
    let longitude: Double?
    let date: Date?
    var isLocated: Bool {
        guard let latitude, let longitude else { return false }
        return YandexDiskMetadata.valid(latitude: latitude, longitude: longitude)
    }
}

nonisolated struct YandexDiskResource: Decodable, Identifiable, Sendable {
    let path: String
    let name: String
    let type: String
    let resource_id: String?
    let sha256: String?
    let md5: String?
    let size: Int64?
    let mime_type: String?
    let exif: Exif?
    let _embedded: Listing?
    var id: String { resource_id ?? path }
    var isPhoto: Bool {
        type == "file" && (["image/jpeg", "image/heic", "image/heif", "image/tiff", "image/png"].contains(mime_type?.lowercased() ?? "") ||
            ["jpg", "jpeg", "heic", "heif", "tif", "tiff", "png"].contains((name as NSString).pathExtension.lowercased()))
    }
    var fingerprint: String { sha256 ?? md5 ?? "\(size ?? -1)" }
    struct Listing: Decodable, Sendable {
        let items: [YandexDiskResource]
        let total: Int?
        let offset: Int?
    }
    struct Exif: Decodable, Sendable {
        let date_time: String?
        let gps_latitude: Number?
        let gps_longitude: Number?
        private enum CodingKeys: String, CodingKey { case date_time, gps_latitude, gps_longitude }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            date_time = try? values.decode(String.self, forKey: .date_time)
            gps_latitude = try? values.decode(Number.self, forKey: .gps_latitude)
            gps_longitude = try? values.decode(Number.self, forKey: .gps_longitude)
        }
    }
    struct Number: Decodable, Sendable {
        let value: Double?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let n = try? c.decode(Double.self) { value = n }
            else if let text = try? c.decode(String.self) { value = Double(text) }
            else { value = nil }
        }
    }
    func metadata(account: String) -> YandexDiskPhoto? {
        guard let resource_id, !resource_id.isEmpty,
              let lat = exif?.gps_latitude?.value, let lon = exif?.gps_longitude?.value,
              YandexDiskMetadata.valid(latitude: lat, longitude: lon) else { return nil }
        return .init(id: YandexDiskMetadata.sourceID(account: account, resource: resource_id), fingerprint: fingerprint,
                     latitude: lat, longitude: lon, date: YandexDiskMetadata.date(exif?.date_time))
    }
}

nonisolated enum YandexDiskMetadata {
    static func valid(latitude: Double, longitude: Double) -> Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
    static func sourceID(account: String, resource: String) -> String {
        "yandex:" + SHA256.hash(data: Data("\(account.count):\(account)\(resource)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func date(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let value = iso.date(from: text) { return value }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: text)
    }
    static func original(_ url: URL, id: String, fingerprint: String) -> YandexDiskPhoto {
        Log.measure("yandex.metadata") {
            let empty = YandexDiskPhoto(id: id, fingerprint: fingerprint, latitude: nil, longitude: nil, date: nil)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any],
                  let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
                  let latitude = gps[kCGImagePropertyGPSLatitude] as? Double,
                  let longitude = gps[kCGImagePropertyGPSLongitude] as? Double,
                  let latRef = gps[kCGImagePropertyGPSLatitudeRef] as? String,
                  let lonRef = gps[kCGImagePropertyGPSLongitudeRef] as? String,
                  ["N", "S"].contains(latRef.uppercased()), ["E", "W"].contains(lonRef.uppercased()) else { return empty }
            let lat = abs(latitude) * (latRef.uppercased() == "S" ? -1 : 1)
            let lon = abs(longitude) * (lonRef.uppercased() == "W" ? -1 : 1)
            guard valid(latitude: lat, longitude: lon) else { return empty }
            var captured: Date?
            if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
               let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.calendar = Calendar(identifier: .gregorian); formatter.isLenient = false
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                if let offset = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String {
                    formatter.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
                    captured = formatter.date(from: text + offset)
                } else {
                    formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
                    captured = formatter.date(from: text)
                }
            }
            return .init(id: id, fingerprint: fingerprint, latitude: lat, longitude: lon, date: captured)
        }
    }
}

/// Only selected directories are traversed. No previews, writes, deletes, or account-wide files
/// endpoint. Originals are streamed to a temporary file one at a time with hard byte limits.
nonisolated struct YandexDiskClient: Sendable {
    static let defaultSession = URLSession(configuration: .ephemeral, delegate: YandexDiskRedirectPolicy(), delegateQueue: nil)
    let token: String
    let accountID: String
    static let maximumPhotoBytes = 64 * 1_024 * 1_024
    static let maximumScanBytes = 512 * 1_024 * 1_024
    let session: URLSession
    init(token: String, accountID: String, session: URLSession = YandexDiskClient.defaultSession) {
        self.token = token; self.accountID = accountID; self.session = session
    }

    func account() async throws -> YandexDiskAccount {
        struct Owner: Decodable { let user: YandexDiskAccount }
        let value: Owner = try await get("/", operation: "yandex.account", query: [.init(name: "fields", value: "user.uid,user.display_name,user.login")])
        guard !value.user.uid.isEmpty else { throw YandexDiskError.badResponse }
        return value.user
    }
    func page(in folder: String, offset: Int) async throws -> YandexDiskResource.Listing {
        guard YandexDiskSelection.contains(folder, in: "disk:/"), offset >= 0 else { throw YandexDiskError.badResponse }
        let result: YandexDiskResource = try await get("/resources", operation: "yandex.folderPage", query: [
            .init(name: "path", value: folder), .init(name: "limit", value: "200"),
            .init(name: "offset", value: String(offset)), .init(name: "sort", value: "name")])
        guard result.type == "dir", let list = result._embedded else { throw YandexDiskError.badResponse }
        return list
    }
    func folders(in folder: String) async throws -> [YandexDiskResource] {
        Log.feature("yandex.folders", "started")
        var offset = 0; var result: [YandexDiskResource] = []
        while true {
            try Task.checkCancellation()
            let list = try await page(in: folder, offset: offset)
            result.append(contentsOf: list.items.filter { $0.type == "dir" && YandexDiskSelection.contains($0.path, in: folder) && $0.path != folder })
            offset += list.items.count
            if list.items.isEmpty || offset >= (list.total ?? Int.max) { break }
            guard offset < 100_000 else { throw YandexDiskError.smallerFolder }
        }
        Log.feature("yandex.folders", "succeeded", count: result.count)
        return result
    }
    func scan(_ selection: YandexDiskSelection, checkpoint: ImportCheckpointRepository,
              progress: @Sendable (Int, Int) async -> Void) async throws -> [YandexDiskPhoto] {
        Log.feature("yandex.scan", "started")
        do {
            guard selection.accountID == accountID else { throw YandexDiskError.accountChanged }
            removeStaleOriginals()
            checkpoint.begin(kind: .yandex, sourceIdentity: selection.checkpointIdentity)
            let recovered = checkpoint.yandexPhotos(sourceIdentity: selection.checkpointIdentity)
            Log.feature("yandex.checkpoint", "recovered", count: recovered.count)
            var queue = [selection.path]; var directories = Set<String>()
            var photos: [String: YandexDiskPhoto] = [:]
            var processed = 0; var total = 0; var downloaded = 0; var located = 0
            var batch: [YandexDiskPhoto] = []
            defer {
                if !batch.isEmpty { checkpoint.appendYandexPhotos(batch, processed: processed, total: total, sourceIdentity: selection.checkpointIdentity) }
            }
            while !queue.isEmpty {
                try Task.checkCancellation()
                let folder = queue.removeLast()
                guard directories.insert(folder).inserted else { continue }
                guard directories.count <= 5_000 else { throw YandexDiskError.smallerFolder }
                var offset = 0
                while true {
                    let list = try await page(in: folder, offset: offset)
                    for resource in list.items {
                        try Task.checkCancellation()
                        guard YandexDiskSelection.contains(resource.path, in: selection.path),
                              YandexDiskSelection.contains(resource.path, in: folder), resource.path != folder else { continue }
                        if resource.type == "dir" { queue.append(resource.path); continue }
                        guard resource.isPhoto, let resourceID = resource.resource_id, !resourceID.isEmpty else { continue }
                        total += 1
                        let id = YandexDiskMetadata.sourceID(account: accountID, resource: resourceID)
                        var photo: YandexDiskPhoto
                        if let saved = recovered[id], saved.fingerprint == resource.fingerprint,
                           (saved.isLocated || (saved.latitude == nil && saved.longitude == nil)),
                           resource.sha256 != nil || resource.md5 != nil { photo = saved }
                        else if let metadata = resource.metadata(account: accountID) { photo = metadata }
                        else if let size = resource.size, size > 0, size <= Int64(Self.maximumPhotoBytes) {
                            guard downloaded + Int(size) <= Self.maximumScanBytes else { throw YandexDiskError.limit }
                            do {
                                let (file, bytes) = try await original(path: resource.path, remaining: Self.maximumScanBytes - downloaded)
                                defer { try? FileManager.default.removeItem(at: file) }
                                downloaded += bytes
                                photo = YandexDiskMetadata.original(file, id: id, fingerprint: resource.fingerprint)
                            } catch YandexDiskError.photoTooLarge {
                                Log.imports.debug("Skipped a Yandex original above the per-photo download limit")
                                photo = .init(id: id, fingerprint: resource.fingerprint, latitude: nil, longitude: nil, date: nil)
                            } catch YandexDiskError.provider(404) {
                                photo = .init(id: id, fingerprint: resource.fingerprint, latitude: nil, longitude: nil, date: nil)
                            }
                        } else { photo = .init(id: id, fingerprint: resource.fingerprint, latitude: nil, longitude: nil, date: nil) }
                        if photos[id] == nil, photo.isLocated { located += 1 }
                        photos[id] = photo; processed += 1; batch.append(photo)
                        if batch.count >= 100 {
                            checkpoint.appendYandexPhotos(batch, processed: processed, total: total, sourceIdentity: selection.checkpointIdentity); batch = []
                        }
                        if processed % 25 == 0 { await progress(processed, located) }
                        guard processed <= 100_000 else { throw YandexDiskError.smallerFolder }
                    }
                    offset += list.items.count
                    if list.items.isEmpty || offset >= (list.total ?? Int.max) { break }
                    guard offset <= 100_000 else { throw YandexDiskError.smallerFolder }
                }
            }
            if !batch.isEmpty { checkpoint.appendYandexPhotos(batch, processed: processed, total: total, sourceIdentity: selection.checkpointIdentity); batch = [] }
            await progress(processed, located)
            checkpoint.update(processed: processed, total: total, downloadComplete: true, sourceIdentity: selection.checkpointIdentity)
            Log.imports.info("Yandex Disk scan finished: \(processed, privacy: .public) photos, \(downloaded, privacy: .public) downloaded bytes")
            Log.feature("yandex.scan", "succeeded", count: processed)
            Log.feature("yandex.scan.located", "succeeded", count: located)
            return photos.values.sorted { $0.id < $1.id }
        } catch {
            Log.feature("yandex.scan", error is CancellationError ? "cancelled" : "failed", error: error)
            throw error
        }
    }
    private func get<T: Decodable>(_ suffix: String, operation: StaticString, query: [URLQueryItem]) async throws -> T {
        var c = URLComponents(string: YandexDiskConfig.api.absoluteString + suffix)!
        c.queryItems = query
        var r = URLRequest(url: c.url!); r.setValue("OAuth \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.timeoutInterval = 30
        Log.feature(operation, "started")
        do {
            for attempt in 0..<3 {
                try Task.checkCancellation()
                let (data, response) = try await session.data(for: r)
                guard let http = response as? HTTPURLResponse else { throw YandexDiskError.badResponse }
                if http.statusCode != 200 {
                    Log.feature(operation, "response", status: http.statusCode, detail: YandexDiskDiagnostics.providerCode(data))
                }
                if http.statusCode == 401 {
                    try await YandexDiskAuth.shared.invalidate(expectedToken: token)
                    throw YandexDiskError.signedOut
                }
                if http.statusCode == 429 || (500...599).contains(http.statusCode), attempt < 2 {
                    let delay = min(10, max(1, Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? pow(2, Double(attempt))))
                    Log.feature(operation, "retry", count: attempt + 1, status: http.statusCode)
                    try await Task.sleep(for: .seconds(delay)); continue
                }
                guard http.statusCode == 200 else {
                    Log.imports.error("Yandex Disk read failed: HTTP \(http.statusCode, privacy: .public)")
                    if http.statusCode == 403 { throw YandexDiskError.accessDenied }
                    throw YandexDiskError.provider(http.statusCode)
                }
                let value = try JSONDecoder().decode(T.self, from: data)
                Log.feature(operation, "succeeded", status: http.statusCode)
                return value
            }
            throw YandexDiskError.badResponse
        } catch {
            Log.feature(operation, error is CancellationError ? "cancelled" : "failed", error: error)
            throw error
        }
    }
    private func removeStaleOriginals() {
        let directory = FileManager.default.temporaryDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.lastPathComponent.hasPrefix("mapsake-yandex-") && file.pathExtension == "original" {
            if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               date < Date.now.addingTimeInterval(-3_600) { try? FileManager.default.removeItem(at: file) }
        }
    }

    private func original(path: String, remaining: Int) async throws -> (URL, Int) {
        Log.feature("yandex.original", "started")
        do {
            struct Link: Decodable { let href: String; let method: String; let templated: Bool? }
            let link: Link = try await get("/resources/download", operation: "yandex.downloadLink", query: [.init(name: "path", value: path)])
            guard link.method == "GET", link.templated != true, let url = URL(string: link.href),
                  url.scheme == "https", url.user == nil, url.password == nil, url.port == nil, let host = url.host,
                  ["yandex.net", "yandex.ru", "yandex.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { throw YandexDiskError.badResponse }
            var request = URLRequest(url: url); request.timeoutInterval = 60
            // The signed original URL authenticates the download. Never attach the OAuth token.
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse else { throw YandexDiskError.badResponse }
            guard http.statusCode == 200 else {
                Log.feature("yandex.original", "response", status: http.statusCode)
                throw YandexDiskError.provider(http.statusCode)
            }
            let byteLimit = min(Self.maximumPhotoBytes, remaining)
            guard response.expectedContentLength <= Int64(byteLimit) else {
                throw remaining < Self.maximumPhotoBytes ? YandexDiskError.limit : YandexDiskError.photoTooLarge
            }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("mapsake-yandex-\(UUID().uuidString).original")
            #if targetEnvironment(macCatalyst)
            let attributes: [FileAttributeKey: Any] = [:]
            #else
            let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            #endif
            guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: attributes) else { throw YandexDiskError.storage }
            let handle = try FileHandle(forWritingTo: file)
            var success = false
            defer { try? handle.close(); if !success { try? FileManager.default.removeItem(at: file) } }
            var buffer = Data(); buffer.reserveCapacity(65_536); var count = 0
            for try await byte in bytes {
                if count % 65_536 == 0 { try Task.checkCancellation() }
                count += 1
                guard count <= byteLimit else {
                    throw remaining < Self.maximumPhotoBytes ? YandexDiskError.limit : YandexDiskError.photoTooLarge
                }
                buffer.append(byte)
                if buffer.count == 65_536 { try handle.write(contentsOf: buffer); buffer.removeAll(keepingCapacity: true) }
            }
            try handle.write(contentsOf: buffer)
            try Task.checkCancellation()
            success = true
            Log.feature("yandex.original", "succeeded", count: count)
            return (file, count)
        } catch {
            Log.feature("yandex.original", error is CancellationError ? "cancelled" : "failed", error: error)
            throw error
        }
    }
}
#endif
