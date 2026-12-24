import Foundation

enum ShareImageFormat: String, CaseIterable, Codable, Identifiable {
    case square, portrait, story
    var id: String { rawValue }
    var pixelWidth: Int { 1080 }
    var pixelHeight: Int { switch self { case .square: 1080; case .portrait: 1350; case .story: 1920 } }
    var title: String {
        switch self {
        case .square: String(localized: "Square")
        case .portrait: String(localized: "Portrait")
        case .story: String(localized: "Story")
        }
    }
}
struct ShareExportOptions: Codable, Equatable, Hashable {
    var format = ShareImageFormat.portrait
    var light = false
    var content = ShareContentOptions()
    static func key(family: String) -> String { "share.appearance.v1." + family }
    static func load(family: String, initialLight: Bool, defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key(family: family)),
              let value = try? JSONDecoder().decode(Self.self, from: data) else {
            return Self(light: initialLight)
        }
        return value
    }
    func save(family: String, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(family: family)) }
    }
}
