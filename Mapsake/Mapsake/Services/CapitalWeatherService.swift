//
//  CapitalWeatherService.swift
//  Mapsake
//
//  Opt-in current weather. Requests contain only a bundled capital coordinate.
//

import Foundation

struct CapitalWeatherSnapshot: Equatable, Sendable {
    let temperatureCelsius: Double
    let weatherCode: Int
    let observedAt: Date?
}

enum WeatherPresentation {
    static func symbol(for code: Int) -> String {
        switch code {
        case 0: "sun.max.fill"
        case 1...3: "cloud.sun.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "thermometer.sun.fill"
        }
    }

    static func description(for code: Int) -> String {
        switch code {
        case 0: String(localized: "Clear")
        case 1...3: String(localized: "Partly cloudy")
        case 45, 48: String(localized: "Fog")
        case 51...67, 80...82: String(localized: "Rain")
        case 71...77, 85, 86: String(localized: "Snow")
        case 95...99: String(localized: "Thunderstorms")
        default: String(localized: "Current conditions")
        }
    }

    static func temperature(_ celsius: Double, unit: WeatherTemperatureUnit) -> String {
        String(format: "%.0f %@", unit.value(celsius: celsius), unit.symbol)
    }
}

actor WorldClockWeatherCache {
    static let shared = WorldClockWeatherCache()

    private struct Item {
        let snapshot: CapitalWeatherSnapshot
        let loadedAt: Date
    }
    private var values: [String: Item] = [:]
    private let lifetime: TimeInterval = 20 * 60
    private let maximumEntries = 64

    func current(latitude: Double, longitude: Double, now: Date = .now) async throws
        -> CapitalWeatherSnapshot {
        let key = String(format: "%.3f,%.3f", latitude, longitude)
        if let item = values[key], now.timeIntervalSince(item.loadedAt) < lifetime {
            return item.snapshot
        }
        let snapshot = try await CapitalWeatherService.current(
            latitude: latitude, longitude: longitude)
        if values.count >= maximumEntries, let oldest = values.min(by: {
            $0.value.loadedAt < $1.value.loadedAt
        })?.key {
            values.removeValue(forKey: oldest)
        }
        values[key] = Item(snapshot: snapshot, loadedAt: now)
        return snapshot
    }
}

/// Keeps the one-time, contextual weather offer deterministic and independently testable. The
/// versioned marker intentionally lives outside the user's travel records: accepting or declining
/// this prompt can only change a local preference.
enum CapitalWeatherPromptPolicy {
    static let currentVersion = 1

    static func shouldPrompt(
        isCountryDetail: Bool,
        weatherEnabled: Bool,
        shownVersion: Int
    ) -> Bool {
        isCountryDetail && !weatherEnabled && shownVersion < currentVersion
    }
}

enum CapitalWeatherService {
    private struct Response: Decodable {
        struct Current: Decodable {
            let time: String?
            let temperature2m: Double
            let weatherCode: Int

            enum CodingKeys: String, CodingKey {
                case time
                case temperature2m = "temperature_2m"
                case weatherCode = "weather_code"
            }
        }
        let current: Current
    }

    static func requestURL(latitude: Double, longitude: Double) -> URL? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.5f", latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.5f", longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "timezone", value: "auto")
        ]
        return components?.url
    }

    static func decode(_ data: Data) throws -> CapitalWeatherSnapshot {
        let response = try JSONDecoder().decode(Response.self, from: data)
        let observed = response.current.time.flatMap {
            ISO8601DateFormatter().date(from: $0)
        }
        return CapitalWeatherSnapshot(
            temperatureCelsius: response.current.temperature2m,
            weatherCode: response.current.weatherCode,
            observedAt: observed)
    }

    static func current(latitude: Double, longitude: Double) async throws
        -> CapitalWeatherSnapshot {
        guard let url = requestURL(latitude: latitude, longitude: longitude) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.cachePolicy = .returnCacheDataElseLoad
        let (data, response) = try await URLSession.httpsDownloads.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try decode(data)
    }
}
