//
//  OECService.swift
//  Mapsake
//
//  Optional, read-only country enrichment from the Observatory of Economic Complexity. Nothing
//  is fetched until the user opts in, results live only in a session cache, and a network/API
//  failure simply hides the panel without touching any Mapsake model.
//

import Foundation
import OSLog

nonisolated struct OECTradeProduct: Equatable, Identifiable, Sendable {
    let name: String
    let value: Double
    let share: Double
    var id: String { name }
}

nonisolated struct OECCountrySnapshot: Equatable, Sendable {
    let countryISO2: String
    let year: Int
    let exports: [OECTradeProduct]
    let imports: [OECTradeProduct]
    let exportValue: Double
    let importValue: Double
    let complexityRank: Int?
    let complexityCountryCount: Int?
    let profileURL: URL

    var balance: Double { exportValue - importValue }
}

@MainActor
enum OECService {
    private static let baseURL = URL(string: "https://api-v2.oec.world/tesseract/data.jsonrecords")!
    private static let tradeCube = "trade_i_baci_a_96"
    private static let complexityCube = "complexity_eci_a_hs96_hs4"
    /// Cache successful, read-only summaries only. Failures and cancelled view tasks are retried
    /// the next time a country is opened instead of becoming a session-long false negative.
    private static var cache: [String: OECCountrySnapshot] = [:]
    private static var oecCountryIDs: [String: String]?
    private static var complexityRanks: [Int: [String: (rank: Int, count: Int)]] = [:]

    private static var localeCode: String {
        Locale.current.language.languageCode?.identifier.lowercased() ?? "en"
    }

    nonisolated private struct Envelope<Row: Decodable>: Decodable {
        let data: [Row]
    }

    nonisolated private struct CountryRow: Decodable {
        let id: String
        enum CodingKeys: String, CodingKey { case id = "Exporter Country ID" }
    }

    nonisolated private struct YearRow: Decodable {
        let year: Int
        enum CodingKeys: String, CodingKey { case year = "Year" }
    }

    nonisolated struct ProductRow: Decodable, Equatable {
        let name: String
        let year: Int
        let value: Double
        enum CodingKeys: String, CodingKey {
            case name = "HS2"
            case year = "Year"
            case value = "Trade Value"
        }
    }

    nonisolated private struct ComplexityRow: Decodable {
        let countryID: String
        let value: Double
        enum CodingKeys: String, CodingKey {
            case countryID = "Country Official ID"
            case value = "ECI"
        }
    }

    static func snapshot(forCountryISO2 rawISO2: String) async -> OECCountrySnapshot? {
        let iso2 = normalizedISO2(rawISO2)
        guard let iso3 = CountryCodes.iso3(fromISO2: iso2)?.lowercased() else { return nil }
        let cacheKey = "\(iso2)|\(localeCode)"
        if let cached = cache[cacheKey] { return cached }

        guard let countryID = await countryID(forISO3: iso3),
              let year = await latestYear(countryID: countryID) else { return nil }

        async let exportRows = productRows(flowDimension: "Exporter Country", countryID: countryID, year: year)
        async let importRows = productRows(flowDimension: "Importer Country", countryID: countryID, year: year)
        async let rank = complexityRank(iso3: iso3, year: year)
        let (rawExports, rawImports, complexity) = await (exportRows, importRows, rank)
        guard let rawExports, let rawImports, !rawExports.isEmpty || !rawImports.isEmpty,
              let profileURL = URL(
                string: "https://oec.world/\(localeCode == "es" ? "es" : "en")/profile/country/\(iso3)")
        else { return nil }

        let exports = summarize(rawExports)
        let imports = summarize(rawImports)
        let result = OECCountrySnapshot(
            countryISO2: iso2,
            year: year,
            exports: exports.products,
            imports: imports.products,
            exportValue: exports.total,
            importValue: imports.total,
            complexityRank: complexity?.rank,
            complexityCountryCount: complexity?.count,
            profileURL: profileURL)
        cache[cacheKey] = result
        return result
    }

    /// Fixture-facing decoder used by the compatibility suite; production requests use the same
    /// path, so API key/name drift is caught without a network-dependent test.
    nonisolated static func decodeProductRows(_ data: Data) throws -> [ProductRow] {
        try JSONDecoder().decode(Envelope<ProductRow>.self, from: data).data
    }

    nonisolated static func summarize(_ rows: [ProductRow], limit: Int = 3)
        -> (products: [OECTradeProduct], total: Double) {
        let positive = rows.filter { $0.value.isFinite && $0.value > 0 && !$0.name.isEmpty }
        let total = positive.reduce(0) { $0 + $1.value }
        guard total > 0 else { return ([], 0) }
        let products = positive.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        .prefix(max(0, limit))
        .map { OECTradeProduct(name: $0.name, value: $0.value, share: $0.value / total) }
        return (products, total)
    }

    private static func countryID(forISO3 iso3: String) async -> String? {
        if let cached = oecCountryIDs { return cached[iso3] }
        guard let response: Envelope<CountryRow> = await request(
            cube: tradeCube,
            drilldowns: "Exporter Country",
            measures: "Trade Value") else { return nil }
        var resolved: [String: String] = [:]
        for row in response.data where row.id.count >= 3 {
            resolved[String(row.id.suffix(3)).lowercased()] = row.id
        }
        oecCountryIDs = resolved
        return resolved[iso3]
    }

    private static func latestYear(countryID: String) async -> Int? {
        guard let response: Envelope<YearRow> = await request(
            cube: tradeCube,
            drilldowns: "Year",
            measures: "Trade Value",
            filters: ["Exporter Country": countryID]) else { return nil }
        return response.data.map(\.year).max()
    }

    private static func productRows(
        flowDimension: String,
        countryID: String,
        year: Int
    ) async -> [ProductRow]? {
        let response: Envelope<ProductRow>? = await request(
            cube: tradeCube,
            drilldowns: "Year,HS2",
            measures: "Trade Value",
            filters: ["Year": String(year), flowDimension: countryID])
        return response?.data
    }

    private static func complexityRank(iso3: String, year: Int) async -> (rank: Int, count: Int)? {
        if let cached = complexityRanks[year] { return cached[iso3] }
        guard let response: Envelope<ComplexityRow> = await request(
            cube: complexityCube,
            drilldowns: "Country Official",
            measures: "ECI",
            filters: ["Year": String(year)]) else { return nil }
        let ordered = response.data
            .filter { $0.value.isFinite }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.countryID < rhs.countryID
            }
        let count = ordered.count
        var ranks: [String: (rank: Int, count: Int)] = [:]
        for (offset, row) in ordered.enumerated() where ranks[row.countryID.lowercased()] == nil {
            ranks[row.countryID.lowercased()] = (rank: offset + 1, count: count)
        }
        complexityRanks[year] = ranks
        return ranks[iso3]
    }

    private static func request<Row: Decodable>(
        cube: String,
        drilldowns: String,
        measures: String,
        filters: [String: String] = [:]
    ) async -> Envelope<Row>? {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        var items = [
            URLQueryItem(name: "cube", value: cube),
            URLQueryItem(name: "drilldowns", value: drilldowns),
            URLQueryItem(name: "measures", value: measures),
            URLQueryItem(name: "locale", value: localeCode),
        ]
        items.append(contentsOf: filters.sorted { $0.key < $1.key }.map(URLQueryItem.init(name:value:)))
        components?.queryItems = items
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Mapsake/1.11.9 (https://mapsake.app)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12
        Log.network.info("OEC request: \(cube, privacy: .public) / \(drilldowns, privacy: .public)")
        do {
            let (data, response) = try await URLSession.httpsDownloads.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2_000_000 else {
                Log.network.debug("OEC request returned no usable data")
                return nil
            }
            return try JSONDecoder().decode(Envelope<Row>.self, from: data)
        } catch {
            Log.network.debug("OEC request failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
