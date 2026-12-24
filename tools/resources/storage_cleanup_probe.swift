// Standalone macOS diagnostic. Compile with Services/StorageScratchCleanup.swift only.
import Foundation
import OSLog
import Darwin

nonisolated enum Log {
    static let data = Logger(subsystem: "mapsake.storage-probe", category: "fixture")
    static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T { try body() }
}

@main struct StorageProbe {
    static func memory() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return Double(info.phys_footprint) / 1_048_576
    }
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("storage-probe-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for _ in 0..<5_000 {
            try autoreleasepool {
                let file = root.appendingPathComponent("sharedmap-\(UUID()).json")
                try Data("disposable fixture".utf8).write(to: file)
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: file.path)
            }
        }
        let before = memory()
        let plan = StorageScratchCleanup.scan(temporaryRoot: root)
        print("scan: \(plan.files.count) files; footprint growth \(memory() - before) MB")
        let result = StorageScratchCleanup.remove(plan)
        print("removed: \(result.removedFiles); total footprint growth \(memory() - before) MB")
        precondition(result.removedFiles == 5_000, "Equivalent Foundation file URLs must not prevent safe cleanup")
        precondition(memory() - before < 50, "Filesystem temporaries must stay bounded")
    }
}
