import Foundation
import Observation
import OSLog

nonisolated struct TravelCurrencySnapshot: Codable, Equatable, Sendable {
    let date: Date
    let rates: [String: Double]
    // Optional fields keep the previous ECB snapshot readable during the upgrade.
    var rateDates: [String: Date]? = nil
    var provider: String? = nil

    func date(from source: String, to target: String) -> Date {
        min(rateDates?[source] ?? date, rateDates?[target] ?? date)
    }
    func convert(_ amount: Double, from: String, to: String) -> Double? {
        guard amount.isFinite, abs(amount) <= 1_000_000_000_000,
              let source = rates[from], let target = rates[to],
              source.isFinite, target.isFinite, source > 0, target > 0 else { return nil }
        let result = amount / source * target
        return result.isFinite ? result : nil
    }
    var isValid: Bool {
        date.timeIntervalSince1970.isFinite && rates["EUR"] == 1 && rates.count >= 2
            && rates.count <= 300 && rates.allSatisfy {
                $0.key.count == 3 && $0.key.utf8.allSatisfy { (65...90).contains($0) }
                    && $0.value.isFinite && $0.value > 0
            } && (rateDates?.allSatisfy {
                rates[$0.key] != nil && $0.value.timeIntervalSince1970.isFinite
            } ?? true)
    }
}

/// Frankfurter v2 publishes a dated row for each quote, using EUR as the fixed base. Fetch the
/// complete public table only after consent and Refresh, never amounts or selected destinations.
nonisolated enum TravelCurrencyRates {
    static let permissionKey = "currency.frankfurter.enabled"
    static let endpoint = URL(string: "https://api.frankfurter.dev/v2/rates?base=EUR")!
    static func amount(_ text: String, locale: Locale) -> Double? {
        let formatter = NumberFormatter(); formatter.locale = locale; formatter.numberStyle = .decimal
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
        if let grouping = formatter.groupingSeparator, !grouping.isEmpty {
            input = input.replacingOccurrences(of: grouping, with: "")
        }
        input = input.replacingOccurrences(of: formatter.decimalSeparator ?? ".", with: ".")
        let normalized = input.map { character -> String in
            if character.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains), let digit = character.wholeNumberValue {
                return String(digit)
            }
            return String(character)
        }.joined()
        guard normalized.range(of: #"^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$"#, options: .regularExpression) != nil,
              let value = Double(normalized), value.isFinite, abs(value) <= 1_000_000_000_000 else { return nil }
        return value
    }
    static func parse(_ data: Data, now: Date = .now) throws -> TravelCurrencySnapshot {
        try Log.measure("tools.currencyRates") {
            guard data.count <= 100_000 else { throw RateError.invalidFeed }
            let rows = try JSONDecoder().decode([RateRow].self, from: data)
            guard !rows.isEmpty, rows.count < 300 else { throw RateError.invalidFeed }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = .gmt
            formatter.dateFormat = "yyyy-MM-dd"
            formatter.isLenient = false
            var rates: [String: Double] = ["EUR": 1]
            var dates: [String: Date] = [:]
            var seen = Set<String>()
            for row in rows {
                guard row.base == "EUR", seen.insert(row.quote).inserted,
                      row.quote != "EUR" || row.rate == 1,
                      row.quote.count == 3, row.quote.utf8.allSatisfy({ (65...90).contains($0) }),
                      row.rate.isFinite, row.rate > 0,
                      let date = formatter.date(from: row.date), formatter.string(from: date) == row.date,
                      date <= now.addingTimeInterval(86400) else { throw RateError.invalidFeed }
                rates[row.quote] = row.rate
                dates[row.quote] = date
            }
            guard let oldest = dates.values.min(), let newest = dates.values.max() else { throw RateError.invalidFeed }
            // EUR is the unit base, so the other selected currency determines a EUR pair's date.
            dates["EUR"] = newest
            let snapshot = TravelCurrencySnapshot(date: oldest, rates: rates,
                                                  rateDates: dates, provider: "Frankfurter")
            guard snapshot.isValid else { throw RateError.invalidFeed }
            return snapshot
        }
    }
    private struct RateRow: Decodable {
        let date: String
        let base: String
        let quote: String
        let rate: Double
    }
    enum RateError: Error { case invalidFeed, unavailable }
}

@MainActor @Observable final class TravelCurrencyModel {
    private(set) var snapshot: TravelCurrencySnapshot?
    private(set) var loading = false
    private(set) var failed = false
    private let defaults: UserDefaults
    private static let key = "tools.currency.snapshot.v2"
    private static let legacyKey = "tools.currency.ecbSnapshot.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for key in [Self.key, Self.legacyKey] {
            if let data = defaults.data(forKey: key),
               let cached = try? JSONDecoder().decode(TravelCurrencySnapshot.self, from: data), cached.isValid {
                snapshot = cached
                break
            }
        }
    }
    func refresh() async {
        guard !loading, defaults.bool(forKey: TravelCurrencyRates.permissionKey) else {
            Log.app.debug("Currency tool: refresh skipped without Frankfurter permission")
            return
        }
        loading = true; failed = false
        defer { loading = false }
        Log.app.info("Currency tool: requesting public Frankfurter reference rates")
        do {
            var request = URLRequest(url: TravelCurrencyRates.endpoint)
            request.timeoutInterval = 20
            let session = URLSession(configuration: .ephemeral, delegate: HTTPSRedirectPolicy.download, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TravelCurrencyRates.RateError.unavailable }
            let value = try TravelCurrencyRates.parse(data)
            guard value.date <= Date.now.addingTimeInterval(86400) else { throw TravelCurrencyRates.RateError.invalidFeed }
            try Task.checkCancellation()
            guard defaults.bool(forKey: TravelCurrencyRates.permissionKey) else {
                Log.app.info("Currency tool: discarded refresh after permission was disabled")
                return
            }
            defaults.set(try JSONEncoder().encode(value), forKey: Self.key)
            snapshot = value
            Log.app.info("Currency tool: reference rates loaded")
        } catch is CancellationError { return }
        catch {
            failed = true
            Log.app.error("Currency tool: rate refresh failed, preserving the last usable snapshot")
        }
    }
}
