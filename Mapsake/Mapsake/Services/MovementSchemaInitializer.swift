#if DEBUG && targetEnvironment(macCatalyst)
import Foundation
import SwiftData
import CoreData
import OSLog

/// Release tooling only. Never opens the owner's Mapsake store or inserts travel fixtures.
@MainActor enum MovementSchemaInitializer {
    /// `-initializePrivateSchema` covers every private SwiftData type. Development only gains a
    /// field when a record sets it, so optional fields (place notes, day overrides, stamp crops)
    /// were never promoted until the whole model was initialized.
    static var fullModel: Bool { ProcessInfo.processInfo.arguments.contains("-initializePrivateSchema") }
    static var requested: Bool {
        fullModel || ProcessInfo.processInfo.arguments.contains("-initializeMovementSchema")
    }
    private static var modelTypes: [any PersistentModel.Type] {
        fullModel ? MapsakeApp.schemaModelTypes : [MovementChunk.self, MovementChange.self]
    }
    static func run() async {
        let log = Logger(subsystem: "Mapsake", category: "movement-schema")
        let resultURL = FileManager.default.temporaryDirectory.appendingPathComponent("mapsake-movement-schema.result")
        do {
            try Data("loading Development models (full: \(fullModel))\n".utf8).write(to: resultURL, options: .atomic)
            guard let model = NSManagedObjectModel.makeManagedObjectModel(for: modelTypes) else { throw CocoaError(.persistentStoreInvalidType) }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MapsakeMovementSchema-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let container = NSPersistentCloudKitContainer(name: "MapsakeMovementSchema", managedObjectModel: model)
            let description = NSPersistentStoreDescription(url: directory.appendingPathComponent("schema.sqlite"))
            description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: "iCloud.org.example.Mapsake")
            description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
            description.shouldAddStoreAsynchronously = true
            container.persistentStoreDescriptions = [description]
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                container.loadPersistentStores { _, error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
            // Apple's initializer creates representative records, then removes those records.
            // A Development-signed build is required; production archives omit this entire path.
            // The synchronous initializer waits for CloudKit callbacks. Keep the main executor
            // available while it runs, otherwise schema creation can stall after uploading fields.
            try Data("initializing Development Movement models\n".utf8).write(to: resultURL, options: .atomic)
            try await Task.detached(priority: .utility) { try container.initializeCloudKitSchema() }.value
            for store in container.persistentStoreCoordinator.persistentStores {
                try container.persistentStoreCoordinator.remove(store)
            }
            try FileManager.default.removeItem(at: directory)
            log.notice("Development schema initialization succeeded (full model: \(fullModel, privacy: .public))")
            FileHandle.standardError.write(Data("MAPSAKE_MOVEMENT_SCHEMA_READY\n".utf8))
            try Data("initialized Development Movement models\n".utf8).write(to: resultURL, options: .atomic)
        } catch {
            FileHandle.standardError.write(Data("MAPSAKE_MOVEMENT_SCHEMA_FAILED\n".utf8))
            log.error("Movement Development schema initialization failed: \(String(describing: error), privacy: .public)")
            try? Data("failed\n".utf8).write(to: resultURL, options: .atomic)
        }
    }
}
#endif
