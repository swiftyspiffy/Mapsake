import Foundation
import OSLog

/// Small derived snapshot shared by achievements, widgets, Watch, and diagnostics. The SwiftData
/// chunks remain authoritative; this file is disposable and is rebuilt whenever Atlas refreshes.
nonisolated enum MaplightSnapshotStore {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var memo: MaplightCoverageSnapshot?

    private static var url: URL? {
        guard let dir = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("maplight-coverage-v1.json")
    }

    static func load() -> MaplightCoverageSnapshot {
        lock.lock()
        if let memo { lock.unlock(); return memo }
        lock.unlock()
        guard let url, let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder.mapsake.decode(
                MaplightCoverageSnapshot.self, from: data) else {
            return .empty
        }
        #if !os(tvOS)
        StoragePolicy.excludeFromBackup(url)
        #endif
        lock.lock(); memo = value; lock.unlock()
        return value
    }

    static func save(_ snapshot: MaplightCoverageSnapshot) {
        guard let url, let data = try? JSONEncoder.mapsake.encode(snapshot) else { return }
        do {
            try data.write(to: url, options: .atomic)
            #if !os(tvOS)
            StoragePolicy.excludeFromBackup(url)
            #endif
            lock.lock(); memo = snapshot; lock.unlock()
            Log.maplight.debug(
                "Maplight coverage snapshot cached (\(Int(snapshot.landSquareKilometers), privacy: .public) km²)")
        } catch {
            Log.maplight.error(
                "Maplight coverage cache failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func reset() {
        if let url { try? FileManager.default.removeItem(at: url) }
        lock.lock(); memo = nil; lock.unlock()
    }
}

nonisolated enum MaplightDiagnostics {
    static func text() -> String {
        let snapshot = MaplightSnapshotStore.load()
        return """
        --- Maplight ---
        generation: \(snapshot.generationID.uuidString)
        radiusKm: \(snapshot.radius.rawValue)
        origins: \(snapshot.originCount)
        generalizedCells: \(snapshot.generalizedCells.count)
        countries: \(snapshot.countriesLit)
        landKm2: \(snapshot.landSquareKilometers)
        landPercent: \(snapshot.earthLandPercent)
        calculatedAt: \(snapshot.calculatedAt.ISO8601Format())
        """
    }
}

private extension JSONEncoder {
    nonisolated static var mapsake: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    nonisolated static var mapsake: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
