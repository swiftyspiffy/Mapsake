//
//  WikipediaService.swift
//  Mapsake
//
//  Opt-in place enrichment: fetches a short summary + lead image + article link for a place from
//  the Wikipedia REST summary endpoint. Only called when the user has turned the feature on
//  (AppState.wikiInfoEnabled), so the app stays fully offline on the Places surfaces otherwise.
//

import Foundation
import OSLog

nonisolated struct WikiSummary: Sendable {
    let title: String
    let description: String?
    let extract: String
    let thumbnailURL: URL?
    let bannerURL: URL?
    let pageURL: URL?

    init(
        title: String, description: String?, extract: String,
        thumbnailURL: URL?, bannerURL: URL? = nil, pageURL: URL?
    ) {
        self.title = title
        self.description = description
        self.extract = extract
        self.thumbnailURL = thumbnailURL
        self.bannerURL = bannerURL
        self.pageURL = pageURL
    }
}

@MainActor
enum WikipediaService {
    private struct Response: Decodable {
        let title: String?
        let description: String?
        let extract: String?
        let thumbnail: Img?
        let content_urls: ContentURLs?
        struct Img: Decodable { let source: String? }
        struct ContentURLs: Decodable {
            let desktop: Page?
            struct Page: Decodable { let page: String? }
        }
    }

    private struct SearchResponse: Decodable {
        let query: Query?
        struct Query: Decodable { let search: [Result] }
        struct Result: Decodable { let title: String }
    }

    /// Session cache so re-opening a place is instant and we don't re-hit Wikipedia. Keyed by
    /// "lang:title" so switching the app language fetches the right edition.
    private static var cache: [String: WikiSummary?] = [:]

    /// The Wikipedia edition (subdomain) to use, derived from the app's current UI language
    /// (per-app language, set in iOS Settings). Chinese variants collapse to "zh".
    private static var languageCode: String {
        let pref = Bundle.main.preferredLocalizations.first ?? "en"
        let base = pref.split(separator: "-").first.map(String.init) ?? pref
        return base.isEmpty ? "en" : base.lowercased()
    }

    /// Best-effort summary for a place title in the app's language, falling back to English when the
    /// localized edition has no article. Returns nil when neither has one (the caller hides the panel).
    static func summary(forTitle rawTitle: String, countryISO2: String? = nil) async -> WikiSummary? {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let lang = languageCode
        let queryTitle = localizedQueryTitle(title, countryISO2: countryISO2, languageCode: lang)
        let key = "\(lang):\(queryTitle)"
        if let cached = cache[key] { return cached }

        // Try the app-language title first, then its search index. The search fallback matters for
        // cities and regions whose English gazetteer name differs from the localized article title.
        var result = lang == "en" ? nil : await fetch(title: queryTitle, lang: lang)
        if result == nil, lang != "en", let match = await search(title: queryTitle, lang: lang) {
            result = await fetch(title: match, lang: lang)
        }
        if result == nil { result = await fetch(title: title, lang: "en") }
        cache[key] = .some(result)
        return result
    }

    nonisolated static func localizedQueryTitle(
        _ title: String, countryISO2: String?, languageCode: String
    ) -> String {
        guard let countryISO2 else { return title }
        return Locale(identifier: languageCode).localizedString(
            forRegionCode: normalizedISO2(countryISO2)) ?? title
    }

    private static func search(title: String, lang: String) async -> String? {
        guard var components = URLComponents(string: "https://\(lang).wikipedia.org/w/api.php") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "list", value: "search"),
            URLQueryItem(name: "srsearch", value: title),
            URLQueryItem(name: "srlimit", value: "1"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "formatversion", value: "2"),
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Mapsake/1.12 (https://mapsake.app)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12
        guard let (data, response) = try? await URLSession.httpsDownloads.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let result = try? JSONDecoder().decode(SearchResponse.self, from: data) else { return nil }
        return result.query?.search.first?.title
    }

    /// Fetch the summary from one Wikipedia edition. nil = no usable article there.
    private static func fetch(title: String, lang: String) async -> WikiSummary? {
        guard let encoded = title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)?
            .replacingOccurrences(of: "/", with: "%2F"),
              let url = URL(string: "https://\(lang).wikipedia.org/api/rest_v1/page/summary/\(encoded)") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.setValue("Mapsake/1.12 (https://mapsake.app)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 12
        Log.network.info("Wikipedia summary (\(lang, privacy: .public)): \(title, privacy: .public)")
        guard let (data, resp) = try? await URLSession.httpsDownloads.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let r = try? JSONDecoder().decode(Response.self, from: data),
              let extract = r.extract, !extract.isEmpty else {
            Log.network.debug("Wikipedia: no \(lang, privacy: .public) summary for \(title, privacy: .public)")
            return nil
        }
        let thumbnail = r.thumbnail?.source.flatMap(URL.init(string:)).flatMap { $0.isHTTPS ? $0 : nil }
        let page = r.content_urls?.desktop?.page.flatMap(URL.init(string:)).flatMap { $0.isHTTPS ? $0 : nil }
        return WikiSummary(
            title: r.title ?? title, description: r.description, extract: extract,
            thumbnailURL: thumbnail,
            // The summary thumbnail is intentionally used for the banner instead of Wikipedia's
            // unbounded original image. It is ample for the 190-point header and avoids decoding a
            // multi-megapixel file while the Atlas remains mounted behind this detail sheet.
            bannerURL: thumbnail,
            pageURL: page)
    }
}
