import Foundation
import OSLog

/// Upload sources live until the awaited operation (including retries) finishes, not longer.
/// Unique per-operation directories prevent overlapping publications from overwriting inputs.
/// Never sweeps a directory or removes an original/imported file.
nonisolated enum UploadScratchFiles {
    static func withDirectory<T: Sendable>(in root: URL = FileManager.default.temporaryDirectory,
        operation: @Sendable (URL) async throws -> T) async throws -> T {
        try Task.checkCancellation()
        let directory = root.appendingPathComponent("mapsake-upload-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { Log.data.error("Upload scratch cleanup failed (code \((error as NSError).code, privacy: .public))") }
        }
        return try await operation(directory)
    }
}
