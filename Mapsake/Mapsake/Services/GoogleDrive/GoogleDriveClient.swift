// Selected Google Drive photos: read metadata only, never list folders or download image bytes.
import Foundation
import OSLog

#if !os(tvOS) && canImport(UIKit)
struct GoogleDriveClient {
    /// A located photo read from Drive metadata (no pixels downloaded).
    struct DrivePhoto {
        let id: String; let lat: Double; let lon: Double; let date: Date?
        var device: String? = nil
        var altitude: Double? = nil
    }

    private let token: String
    private let session: URLSession

    init(token: String, session: URLSession = .sameOriginHTTPS) { self.token = token; self.session = session }

    /// Fetch exactly the selected file IDs. No listing, folder traversal, thumbnails or alt=media.
    func locatedPhotos(fileIDs: [String], onProgress: @MainActor (Int) -> Void = { _ in }) async throws -> [DrivePhoto] {
        let ids = try GoogleDriveSelection.validatedIDs(fileIDs)
        var photos: [DrivePhoto] = []
        for (index, id) in ids.enumerated() {
            try Task.checkCancellation()
            var url = URLComponents(string: "https://www.googleapis.com/drive/v3/files/\(id)")!
            url.queryItems = [.init(name: "fields", value: "id,mimeType,imageMediaMetadata(time,location(latitude,longitude,altitude),cameraMake,cameraModel)"),
                              .init(name: "supportsAllDrives", value: "true")]
            var request = URLRequest(url: url.url!); request.httpMethod = "GET"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization"); request.timeoutInterval = 60
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 1_000_000 else {
                Log.feature("drive.photoMetadata", "failed", status: (response as? HTTPURLResponse)?.statusCode ?? -1)
                throw GoogleAuth.AuthError.badResponse
            }
            let file = try JSONDecoder().decode(FileMetadata.self, from: data)
            guard file.id == id else { throw GoogleAuth.AuthError.badResponse }
            if let photo = Self.locatedPhoto(file) { photos.append(photo) }
            await onProgress(index + 1)
        }
        Log.feature("drive.photoMetadata", "succeeded", count: photos.count)
        return photos
    }

    private static func locatedPhoto(_ file: FileMetadata) -> DrivePhoto? {
        guard file.mimeType.hasPrefix("image/"), let metadata = file.imageMediaMetadata,
              let lat = metadata.location?.latitude, let lon = metadata.location?.longitude,
              lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon),
              !(lat == 0 && lon == 0) else { return nil }
        let camera = [metadata.cameraMake, metadata.cameraModel].compactMap { $0 }.joined(separator: " ")
        return DrivePhoto(id: file.id, lat: lat, lon: lon, date: parseDate(metadata.time),
                          device: camera.isEmpty ? nil : String(camera.prefix(160)),
                          altitude: metadata.location?.altitude.flatMap { $0.isFinite ? $0 : nil })
    }

    /// Convenience: a client with a freshly-validated access token, or nil if signed out.
    @MainActor
    static func make() async -> GoogleDriveClient? {
        guard let token = try? await GoogleAuth.shared.validAccessToken() else { return nil }
        return GoogleDriveClient(token: token)
    }

    private struct FileMetadata: Decodable {
        let id: String
        let mimeType: String
        let imageMediaMetadata: ImageMeta?
        struct ImageMeta: Decodable {
            let time: String?
            let cameraMake: String?
            let cameraModel: String?
            let location: Location?
            struct Location: Decodable {
                let latitude: Double?; let longitude: Double?; let altitude: Double?
            }
        }
    }

    /// Drive's imageMediaMetadata.time is "YYYY:MM:DD HH:MM:SS" (EXIF style), local to the camera.
    /// One shared formatter: DateFormatter construction is expensive, and this parses per photo
    /// (tens of thousands on a large Drive).
    nonisolated(unsafe) private static let exifDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return fmt
    }()

    private static func parseDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        return exifDateFormatter.date(from: s)
    }
}
#endif
