import Foundation

/// One disposable value and one shared task, owned by the UI rather than by a navigation visit.
/// A changed revision cancels obsolete work and prevents it from publishing over a newer result.
/// No source models or preferences are written here. `createTask` runs only on a cache miss.
// Isolate the methods, not the generic class destructor: Swift 6.3's optimized back-deployed
// isolated deinit currently crashes the compiler. All mutable state remains private to these
// main-actor methods; no executor hop or unsafe isolation override is used.
nonisolated final class RevisionTaskMemo<Key: Equatable, Value: Sendable> {
    private var key: Key?
    private var cached: Value?
    private var task: Task<Value, Never>?
    private var generation: UInt = 0

    @MainActor func cachedValue(for key: Key) -> Value? {
        self.key == key ? cached : nil
    }

    @MainActor func value(for key: Key, createTask: () -> Task<Value, Never>) async -> Value? {
        if self.key != key {
            invalidate()
            self.key = key
        }
        if let cached { return cached }
        let request = generation
        if task == nil { task = createTask() }
        guard let pending = task else { return nil }
        let result = await pending.value
        guard generation == request, self.key == key else { return nil }
        cached = result
        task = nil
        return result
    }

    @MainActor func invalidate() {
        generation &+= 1
        task?.cancel()
        task = nil
        cached = nil
        key = nil
    }
}
