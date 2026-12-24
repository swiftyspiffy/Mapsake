import Foundation

/// Off-main import work must remain owned by the task that requested it.
nonisolated enum CancellableImportWork {
    static func run<Value: Sendable>(
        priority: TaskPriority = .utility,
        operation: @escaping @Sendable () async -> Value
    ) async -> Value {
        await withTaskGroup(of: Value.self) { group in
            // Structured ownership handles both mid-flight and already-cancelled callers.
            // Exactly one nonthrowing child is added, so next always contains its result.
            group.addTask(priority: priority) { await operation() }
            return await group.next()!
        }
    }
}

/// A tiny retry receipt, not user travel data. Metadata can commit before its derived map
/// transaction; cancellation in between must leave work due, even when the next scan is empty.
nonisolated enum PendingPhotoMapReconciliation {
    private static let key = "photos.pendingMapReconciliation"
    private static let lock = NSLock()
    static func token(defaults: UserDefaults = .standard) -> String? {
        lock.withLock { defaults.string(forKey: key) }
    }
    static func request(defaults: UserDefaults = .standard) {
        lock.withLock { defaults.set(UUID().uuidString, forKey: key) }
    }
    static func complete(_ token: String?, defaults: UserDefaults = .standard) {
        lock.withLock {
            guard let token, defaults.string(forKey: key) == token else { return }
            defaults.removeObject(forKey: key)
        }
    }
}
