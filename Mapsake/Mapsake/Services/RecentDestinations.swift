import Foundation
import Observation
import OSLog

/// Explicit selections only. This history stays on this device and never changes travel records.
@MainActor @Observable
final class RecentDestinationStore {
    static let shared = RecentDestinationStore()
    static let key = "recent.destinations.v1"
    private let defaults: UserDefaults
    private(set) var places: [GazetteerPlace] = []
    private(set) var unreadable = false
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key) {
            do { places = Array(try JSONDecoder().decode([GazetteerPlace].self, from: data).prefix(20)) }
            catch { unreadable = true; Log.ui.error("Recent destinations could not be read") }
        }
    }
    nonisolated deinit {}
    func remember(_ place: GazetteerPlace) {
        guard !unreadable else { return }
        Log.measure("destinations.remember") {
            let next = Array(([place] + places.filter { $0.id.uppercased() != place.id.uppercased() }).prefix(20))
            do {
                defaults.set(try JSONEncoder().encode(next), forKey: Self.key)
                places = next
            } catch { Log.ui.error("Recent destination could not be saved") }
        }
    }
    func clear() {
        defaults.removeObject(forKey: Self.key)
        places = []; unreadable = false
        Log.ui.info("Cleared device-local recent destinations")
    }
}
