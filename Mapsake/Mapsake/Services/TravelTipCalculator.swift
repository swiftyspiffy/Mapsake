import Foundation

nonisolated enum TravelTipCalculator {
    struct Result: Equatable, Sendable {
        let tip: Decimal
        let total: Decimal
        let lowerShare: Decimal
        let upperShare: Decimal
        let extraPeople: Int
    }

    static func amount(_ text: String, locale: Locale) -> Decimal? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = NSRegularExpression.escapedPattern(for: locale.decimalSeparator ?? ".")
        guard value.count <= 30, value.range(of: "^[0-9]+(?:" + separator + "[0-9]+)?$", options: .regularExpression) != nil else { return nil }
        let formatter = NumberFormatter(); formatter.locale = locale; formatter.numberStyle = .decimal
        formatter.isLenient = false; formatter.generatesDecimalNumbers = true
        return formatter.number(from: value)?.decimalValue
    }

    static func fractionDigits(currency: String) -> Int {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US@currency=\(currency)")
        formatter.numberStyle = .currency; formatter.currencyCode = currency
        return min(4, max(0, formatter.maximumFractionDigits))
    }

    static func calculate(bill: Decimal, percent: Decimal, people: Int, currency: String) -> Result? {
        guard bill >= 0, bill <= 1_000_000_000, percent >= 0, percent <= 100,
              (1...100).contains(people), Locale.commonISOCurrencyCodes.contains(currency) else { return nil }
        return Log.measure("tools.tip") {
            let digits = fractionDigits(currency: currency)
            func rounded(_ value: Decimal) -> Decimal {
                var input = value, result = Decimal(); NSDecimalRound(&result, &input, digits, .plain); return result
            }
            guard rounded(bill) == bill else { return nil }
            let tip = rounded(bill * percent / 100), total = bill + tip
            let scale = [1, 10, 100, 1000, 10000][digits]
            let units = NSDecimalNumber(decimal: total * Decimal(scale)).int64Value
            let lower = units / Int64(people), extra = Int(units % Int64(people))
            return Result(tip: tip, total: total,
                          lowerShare: Decimal(lower) / Decimal(scale),
                          upperShare: Decimal(lower + (extra > 0 ? 1 : 0)) / Decimal(scale),
                          extraPeople: extra)
        }
    }
}

/// Small, sourced restaurant guide. Unknown countries stay unknown rather than inheriting a
/// neighboring country's customs. Calculator inputs and results never leave the device.
nonisolated struct TravelTipGuide: Sendable {
    let country: String
    let currency: String
    let percent: Int
    let detail: String
    let source: URL
    static let reviewed = "2026-10-15"
    static func guide(for country: String) -> Self? { all.first { $0.country == country.uppercased() } }
    static let all: [Self] = [
        .init(country: "US", currency: "USD", percent: 18,
              detail: String(localized: "Restaurant tips of 15–20% are customary. Check whether gratuity is already on the bill, especially for groups."),
              source: URL(string: "https://traveltrade.visittheusa.com/travel-trade/faq/")!),
        .init(country: "CA", currency: "CAD", percent: 15,
              detail: String(localized: "Restaurant tipping is customary. Ontario's tourism board suggests 15–20%; regional practices vary. Check the bill first."),
              source: URL(string: "https://www.destinationontario.com/en-ca/travel-resources/about-ontario")!),
        .init(country: "GB", currency: "GBP", percent: 10,
              detail: String(localized: "A service charge may already be added. Without one, 10–15% is a common optional restaurant tip for good service."),
              source: URL(string: "https://www.visitbritain.com/en/plan-your-trip/useful-information")!),
        .init(country: "FR", currency: "EUR", percent: 0,
              detail: String(localized: "Service is usually included in restaurant prices. An extra tip is optional; small change or 2–3% can recognize good service."),
              source: URL(string: "https://www.france.fr/en/article/money-france/")!),
        .init(country: "DE", currency: "EUR", percent: 10,
              detail: String(localized: "Service is included in restaurant bills. A separate tip around 10% is common for good service."),
              source: URL(string: "https://www.germany.travel/media/redaktion/trade_relaunch/news_services/GNTO_Germany_Resource_Guide_2024.pdf")!),
        .init(country: "IT", currency: "EUR", percent: 10,
              detail: String(localized: "Tipping is optional. Around 10% may recognize good restaurant service. Check the bill for existing charges."),
              source: URL(string: "https://www.italia.it/en/italy/practical-information/money-payments-and-tipping-in-italy")!),
        .init(country: "JP", currency: "JPY", percent: 0,
              detail: String(localized: "Restaurant tipping is not customary. Pay the amount on the bill; a cash tip may cause confusion."),
              source: URL(string: "https://www.japan.travel/en/plan/tipping-in-japan/")!),
        .init(country: "AU", currency: "AUD", percent: 0,
              detail: String(localized: "Tipping is your choice and is not expected in most venues. Around 10% may be offered for good service in upmarket restaurants."),
              source: URL(string: "https://www.australia.com/en-gb/facts-and-planning/about-australia/key-facts-about-australia.html")!),
        .init(country: "NZ", currency: "NZD", percent: 0,
              detail: String(localized: "Restaurant tipping is optional. You may choose to reward good service; check your bill before adding anything."),
              source: URL(string: "https://www.newzealand.com/int/feature/new-zealand-currency/")!)
    ]
}
