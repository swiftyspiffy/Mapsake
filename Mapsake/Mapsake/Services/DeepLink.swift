//
//  DeepLink.swift
//  Mapsake
//
//  Parses the app's internal `mapsake://` deep links into an `AppNavigation`, and builds them. Used by
//  App Intents / Shortcuts ("open my passport") and as a fallback route for Spotlight results.
//  Examples:
//    mapsake://tab/passport?lens=visited
//    mapsake://place/country/US?status=visited
//    mapsake://achievement/c50
//    mapsake://atlas/maplight
//

import Foundation
import OSLog

enum DeepLink {
    nonisolated static let scheme = "mapsake"

    // Older widgets, notifications and saved shortcuts can still open legacy links.
    nonisolated static func isAppURL(_ url: URL) -> Bool {
        let value = url.scheme?.lowercased()
        return value == scheme || value == "vln"
    }

    nonisolated static func isYandexOAuth(_ url: URL) -> Bool {
        url.scheme == "vln" && url.host == "oauth" && url.path == "/yandex"
    }

    /// Parse a `mapsake://` URL into a navigation request (nil for anything else).
    static func navigation(from url: URL) -> AppNavigation? {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if comps?.scheme?.lowercased() == "https", comps?.host?.lowercased() == FriendLink.host.lowercased() {
            let webParts = (comps?.path ?? "").split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard webParts.first == "open", webParts.count >= 2 else { return nil }
            switch webParts[1] {
            case "photo-explorer": return .photoExplorer
            case "passport": return .tab(.passport, lens: nil)
            case "import" where webParts.count == 3: return .importSource(webParts[2])
            case "tools" where webParts.count == 3:
                guard let tool = MapsakeTool(rawValue: webParts[2]) else { return nil }
                return .tool(toolLaunch(tool: tool, components: comps))
            default: return nil
            }
        }
        guard isAppURL(url) else { return nil }
        let host = (url.host ?? comps?.host ?? "").lowercased()
        let parts = (comps?.path ?? "").split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        func q(_ name: String) -> String? { comps?.queryItems?.first { $0.name == name }?.value }

        switch host {
        case "tab":
            guard let first = parts.first, let tab = AppNavTab(rawValue: first) else { return nil }
            return .tab(tab, lens: q("lens").flatMap { TravelStatus(rawValue: $0) })
        case "atlas" where parts.first == "maplight":
            return .maplight
        case "atlas" where parts.first == "time-zones":
            return .timeZones
        case "atlas" where parts.first == "parks":
            return .parks
        case "record":
            return .record
        case "place":
            guard parts.count >= 2 else { return nil }
            let status = q("status").flatMap { TravelStatus(rawValue: $0) } ?? .visited
            return .place(kind: parts[0], id: parts[1], status: status)
        case "place-record":
            guard let value = parts.first, let id = UUID(uuidString: value) else { return nil }
            return .placeRecord(id)
        case "trip":
            guard let value = parts.first, let id = UUID(uuidString: value) else { return nil }
            return .trip(id)
        case "achievement":
            guard let id = parts.first else { return nil }
            return .achievement(id: id)
        case "memories":
            return .memories
        case "constellations":
            return .constellations
        case "photo-explorer":
            return .photoExplorer
        case "import":
            guard let source = parts.first, !source.isEmpty else { return nil }
            return .importSource(source)
        case "tools":
            guard let value = parts.first, let tool = MapsakeTool(rawValue: value) else { return nil }
            return .tool(toolLaunch(tool: tool, components: comps))
        default:
            Log.app.debug("Unrecognized Mapsake deep link host: \(host, privacy: .public)")
            return nil
        }
    }

    /// Build a `mapsake://` URL for a navigation request (used by App Intents to open the app to a screen).
    static func url(_ nav: AppNavigation) -> URL {
        switch nav {
        case .tab(let t, let lens):
            var c = URLComponents(); c.scheme = scheme; c.host = "tab"; c.path = "/\(t.rawValue)"
            if let lens { c.queryItems = [URLQueryItem(name: "lens", value: lens.rawValue)] }
            return c.url ?? URL(string: "\(scheme)://tab/\(t.rawValue)")!
        case .maplight:
            return URL(string: "\(scheme)://atlas/maplight")!
        case .timeZones:
            return URL(string: "\(scheme)://atlas/time-zones")!
        case .parks:
            return URL(string: "\(scheme)://atlas/parks")!
        case .record:
            return URL(string: "\(scheme)://record")!
        case .place(let kind, let id, let status):
            var c = URLComponents(); c.scheme = scheme; c.host = "place"; c.path = "/\(kind)/\(id)"
            c.queryItems = [URLQueryItem(name: "status", value: status.rawValue)]
            return c.url ?? URL(string: "\(scheme)://place/\(kind)/\(id)")!
        case .placeRecord(let id):
            return URL(string: "\(scheme)://place-record/\(id.uuidString)")!
        case .trip(let id):
            return URL(string: "\(scheme)://trip/\(id.uuidString)")!
        case .achievement(let id):
            return URL(string: "\(scheme)://achievement/\(id)")!
        case .memories:
            return URL(string: "\(scheme)://memories")!
        case .constellations:
            return URL(string: "\(scheme)://constellations")!
        case .photoExplorer:
            return URL(string: "\(scheme)://photo-explorer")!
        case .importSource(let source):
            return URL(string: "\(scheme)://import/\(source)")!
        case .tool(let launch):
            var components = URLComponents()
            components.scheme = scheme
            components.host = "tools"
            components.path = "/\(launch.tool.rawValue)"
            if let flight = launch.flight {
                components.queryItems = [
                    URLQueryItem(name: "stops", value: flight.airportCodes.joined(separator: ",")),
                    URLQueryItem(name: "unit", value: flight.unit.rawValue),
                    URLQueryItem(name: "trip", value: flight.roundTrip ? "roundtrip" : "oneway"),
                ]
            }
            return components.url ?? URL(string: "\(scheme)://tools/\(launch.tool.rawValue)")!
        }
    }

    private static func toolLaunch(
        tool: MapsakeTool, components: URLComponents?
    ) -> ToolLaunch {
        guard tool == .flightDistanceCalculator else { return ToolLaunch(tool: tool) }
        func query(_ name: String) -> String? {
            components?.queryItems?.first { $0.name == name }?.value
        }
        let codes = query("stops")?.split(separator: ",").map(String.init) ?? []
        let unit = query("unit").flatMap(FlightDistanceUnit.init(rawValue:)) ?? .miles
        return ToolLaunch(
            tool: tool,
            flight: FlightToolInput(
                airportCodes: codes, unit: unit, roundTrip: query("trip") == "roundtrip"))
    }
}

/// Bridges a tapped notification's deep link into the running app. Notification taps go through the
/// `UNUserNotificationCenterDelegate` (not `onOpenURL`), so `AppDelegate` stashes the URL here and
/// posts `.deepLinkReceived`; `RootView` drains it through the normal incoming-URL path.
enum PendingDeepLink {
    nonisolated(unsafe) private static var _url: URL?
    private static let lock = NSLock()
    static func set(_ url: URL) { lock.lock(); _url = url; lock.unlock() }
    static func take() -> URL? { lock.lock(); defer { lock.unlock() }; let u = _url; _url = nil; return u }
}

extension Notification.Name {
    static let deepLinkReceived = Notification.Name("mapsake.deepLinkReceived")
}
