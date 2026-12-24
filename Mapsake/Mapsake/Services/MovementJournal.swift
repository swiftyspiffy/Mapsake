import Foundation

/// A bounded, append-only on-device journal. Sealed files stay on Watch until the phone confirms
/// its durable save. File-transfer completion alone is never an acknowledgement.
nonisolated final class MovementJournal: @unchecked Sendable {
    let directory: URL
    let deviceID: String
    private let lock = NSLock()
    private var currentID: UUID?
    init(deviceID: String, directory: URL? = nil) throws {
        self.deviceID = deviceID
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Movement", isDirectory: true)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        #if os(iOS) || os(watchOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: self.directory.path)
        #endif
    }
    func append(_ sample: MovementSample) throws {
        lock.lock(); defer { lock.unlock() }
        let id = currentID ?? UUID(); currentID = id
        let url = directory.appendingPathComponent(id.uuidString + ".journal")
        if !FileManager.default.fileExists(atPath: url.path) {
            let header = MovementPacket(id: id, deviceID: deviceID, samples: [])
            let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
            try encoder.encode(header).write(to: directory.appendingPathComponent(id.uuidString + ".header"), options: .atomic)
            guard FileManager.default.createFile(atPath: url.path, contents: Data()) else { throw CocoaError(.fileWriteUnknown) }
        }
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        let data = try encoder.encode(sample)
        var length = UInt32(data.count).littleEndian
        var frame = withUnsafeBytes(of: &length) { Data($0) }; frame.append(data)
        let handle = try FileHandle(forWritingTo: url); defer { try? handle.close() }
        try handle.seekToEnd(); try handle.write(contentsOf: frame)
        try handle.synchronize()
    }
    func seal() throws -> [URL] {
        lock.lock(); defer { lock.unlock() }
        currentID = nil
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "journal" {
            let stem = file.deletingPathExtension()
            let header = try PropertyListDecoder().decode(MovementPacket.self, from: Data(contentsOf: stem.appendingPathExtension("header")))
            let raw = try Data(contentsOf: file)
            var offset = 0; var points: [MovementSample] = []
            while offset + 4 <= raw.count {
                let count = Int(raw[offset..<(offset + 4)].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << ($1.offset * 8) })
                offset += 4
                guard count > 0, count <= 4096, offset + count <= raw.count else { break }
                let point = try PropertyListDecoder().decode(MovementSample.self, from: raw[offset..<(offset + count)])
                guard point.valid else { throw MovementCodec.Failure.invalid }
                points.append(point); offset += count
            }
            guard !points.isEmpty else { continue }
            // Every append is bounded by the recorder. Recovery must never silently discard overflow.
            guard points.count <= MovementDefaults.maxSamples else { throw MovementCodec.Failure.oversized }
            var packet = header; packet.samples = points
            let (data, _) = try MovementCodec.encode(packet)
            try data.write(to: stem.appendingPathExtension("movement"), options: .atomic)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.removeItem(at: stem.appendingPathExtension("header"))
        }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "movement" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    func enqueue(_ packet: MovementPacket) throws -> URL {
        lock.lock(); defer { lock.unlock() }
        let (data, _) = try MovementCodec.encode(packet)
        let url = directory.appendingPathComponent(packet.id.uuidString + ".movement")
        try data.write(to: url, options: .atomic)
        return url
    }
    func acknowledge(_ id: UUID) throws {
        let url = directory.appendingPathComponent(id.uuidString + ".movement")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    /// Only a confirmed full deletion may discard observations without a save acknowledgement.
    func discardHistory() throws {
        lock.lock(); defer { lock.unlock() }
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where ["journal", "header", "movement"].contains(file.pathExtension) {
            try FileManager.default.removeItem(at: file)
        }
        currentID = nil
    }
}
