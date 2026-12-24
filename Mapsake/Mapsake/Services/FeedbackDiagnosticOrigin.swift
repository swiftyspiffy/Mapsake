import Foundation

/// Per-presentation capability, never persisted in Settings or inherited by other feedback links.
nonisolated enum FeedbackDiagnosticOrigin: String, Sendable, CaseIterable {
    case standard, advanced, storageInspector

    var includesDetailedStorage: Bool { self != .standard }
    var storageDetailLevel: StorageDiagnostics.DetailLevel { includesDetailedStorage ? .detailed : .redacted }
}
