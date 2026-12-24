//
//  WikiInfoViews.swift
//  Mapsake
//
//  The opt-in Wikipedia place-info UI: a one-time permission prompt (shown the first time the
//  Places browser opens) and the panel that renders a place's photo + summary + "learn more" link
//  on its detail screen. Both are no-ops unless the user turns the feature on.
//

import SwiftUI

/// One-time prompt asking which optional online place-information sources may be used.
struct PlaceInfoPermissionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let accent: Color
    let originalWikipedia: Bool
    let originalOEC: Bool
    let originalWeather: Bool
    let originalCurrency: Bool
    let onChoice: (Bool, Bool, Bool, Bool) -> Void
    @State private var wikipediaEnabled: Bool
    @State private var oecEnabled: Bool
    @State private var weatherEnabled: Bool
    @State private var currencyEnabled: Bool

    init(
        accent: Color,
        originalWikipedia: Bool,
        originalOEC: Bool,
        originalWeather: Bool,
        originalCurrency: Bool,
        wikipediaEnabled: Bool,
        oecEnabled: Bool,
        weatherEnabled: Bool,
        currencyEnabled: Bool,
        onChoice: @escaping (Bool, Bool, Bool, Bool) -> Void
    ) {
        self.accent = accent
        self.originalWikipedia = originalWikipedia
        self.originalOEC = originalOEC
        self.originalWeather = originalWeather
        self.originalCurrency = originalCurrency
        self.onChoice = onChoice
        _wikipediaEnabled = State(initialValue: wikipediaEnabled)
        _oecEnabled = State(initialValue: oecEnabled)
        _weatherEnabled = State(initialValue: weatherEnabled)
        _currencyEnabled = State(initialValue: currencyEnabled)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack {
                    Circle().fill(accent.opacity(0.18)).frame(width: 78, height: 78)
                    Image(systemName: "book.fill").font(.system(size: 32)).foregroundStyle(accent)
                }
                .padding(.top, 10)
                Text("Online connections")
                    .font(.title2.bold()).multilineTextAlignment(.center)
                Text("Choose the online extras Mapsake may use. Place information loads when you open a place, and currency rates load only when you refresh. You can change every source any time in Settings.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 6)
                VStack(spacing: 12) {
                    Toggle(isOn: $wikipediaEnabled) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Wikipedia summaries")
                                Text("Photos, introductions, and article links")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "book.fill") }
                    }
                    Toggle(isOn: $oecEnabled) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Economic insights from OEC")
                                Text("Chief exports, imports, trade balance, and complexity")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "chart.bar.xaxis") }
                    }
                    Toggle(isOn: $weatherEnabled) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Current capital weather")
                                Text("Open-Meteo receives only the bundled capital coordinate")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "thermometer.sun.fill") }
                    }
                    Toggle(isOn: $currencyEnabled) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Currency rates from Frankfurter")
                                Text("Downloads the public rate table only when you refresh")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "dollarsign.arrow.circlepath") }
                    }
                }
                .tint(accent)
                VStack(spacing: 10) {
                    Button { onChoice(wikipediaEnabled, oecEnabled, weatherEnabled, currencyEnabled); dismiss() } label: {
                        Text("Save choices").font(.headline)
                            .frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(Theme.controlTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(Theme.controlForeground)
                    }
                    .buttonStyle(.pressableSoft)
                    Button { onChoice(originalWikipedia, originalOEC, originalWeather, originalCurrency); dismiss() } label: {
                        Text("Not now").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            }
            .padding(24)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// A place's Wikipedia photo + summary + "learn more" link, with a clean loading state. Renders
/// nothing if there's no usable article.
struct WikiInfoPanel: View {
    let title: String
    let countryISO2: String?
    let accent: Color

    init(title: String, countryISO2: String? = nil, accent: Color) {
        self.title = title
        self.countryISO2 = countryISO2
        self.accent = accent
    }

    private enum Phase: Equatable { case loading, none; case loaded(WikiSummary)
        static func == (l: Phase, r: Phase) -> Bool {
            switch (l, r) { case (.loading, .loading), (.none, .none): return true
            case (.loaded(let a), .loaded(let b)): return a.title == b.title
            default: return false } }
    }
    @State private var phase: Phase = .loading

    var body: some View {
        Group {
            switch phase {
            case .loading:
                HStack { Spacer(); ProgressView(); Spacer() }
                    .frame(maxWidth: .infinity).frame(height: 90)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            case .none:
                EmptyView()
            case .loaded(let s):
                content(s)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: phase)
        .task(id: "\(title)|\(countryISO2 ?? "")") { await load() }
    }

    @ViewBuilder
    private func content(_ s: WikiSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("About", systemImage: "book.fill").font(.headline)
                Spacer()
                Text("Wikipedia").font(.caption2).foregroundStyle(.tertiary)
            }
            if let url = s.thumbnailURL {
                AsyncImage(url: url) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    Rectangle().fill(.secondary.opacity(0.12))
                        .overlay(ProgressView())
                }
                .frame(maxWidth: .infinity).frame(height: 175).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if let d = s.description, !d.isEmpty {
                Text(d).font(.subheadline.weight(.semibold)).foregroundStyle(accent)
            }
            Text(s.extract).font(.subheadline).foregroundStyle(.primary).lineLimit(7)
            if let page = s.pageURL {
                Link(destination: page) {
                    HStack(spacing: 4) { Text("Learn more"); Image(systemName: "arrow.up.right") }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func load() async {
        phase = .loading
        if let s = await WikipediaService.summary(forTitle: title, countryISO2: countryISO2) {
            phase = .loaded(s)
        }
        else { phase = .none }
    }
}

/// Country-level goods-trade and complexity highlights from OEC. This panel is read-only and
/// disappears quietly when OEC has no record or the service is unavailable.
struct OECInfoPanel: View {
    let countryISO2: String
    let accent: Color

    private enum Phase: Equatable {
        case loading, none, loaded(OECCountrySnapshot)
    }
    @State private var phase: Phase = .loading

    var body: some View {
        Group {
            switch phase {
            case .loading:
                HStack { Spacer(); ProgressView(); Spacer() }
                    .frame(maxWidth: .infinity).frame(height: 90)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            case .none:
                EmptyView()
            case .loaded(let snapshot):
                content(snapshot)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: phase)
        .task(id: normalizedISO2(countryISO2)) { await load() }
    }

    private func content(_ snapshot: OECCountrySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Trade snapshot", systemImage: "chart.bar.xaxis").font(.headline)
                Spacer()
                Text(verbatim: "OEC • \(snapshot.year)")
                    .font(.caption2).foregroundStyle(.tertiary)
            }

            HStack(spacing: 12) {
                tradeTotal("Exports", value: snapshot.exportValue, icon: "arrow.up.right")
                tradeTotal("Imports", value: snapshot.importValue, icon: "arrow.down.left")
            }

            if !snapshot.exports.isEmpty {
                productList("Chief exports", products: snapshot.exports)
            }
            if !snapshot.imports.isEmpty {
                productList("Chief imports", products: snapshot.imports)
            }

            VStack(alignment: .leading, spacing: 6) {
                if snapshot.balance >= 0 {
                    Label {
                        Text("Goods trade surplus")
                        + Text(verbatim: " • \(compactUSD(snapshot.balance))")
                    } icon: {
                        Image(systemName: "plus.circle.fill")
                    }
                } else {
                    Label {
                        Text("Goods trade deficit")
                        + Text(verbatim: " • \(compactUSD(abs(snapshot.balance)))")
                    } icon: {
                        Image(systemName: "minus.circle.fill")
                    }
                }
                if let rank = snapshot.complexityRank, let count = snapshot.complexityCountryCount {
                    Label {
                        Text("Economic complexity")
                        + Text(verbatim: " • #\(rank) / \(count)")
                    } icon: {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                    }
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(accent)

            HStack {
                Text("Goods trade data from OEC/BACI • CC BY 4.0")
                    .font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Link(destination: snapshot.profileURL) {
                    HStack(spacing: 3) {
                        Text("Explore on OEC")
                        Image(systemName: "arrow.up.right")
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func tradeTotal(_ title: LocalizedStringKey, value: Double, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption).foregroundStyle(.secondary)
            Text(verbatim: compactUSD(value))
                .font(.title3.bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func productList(_ title: LocalizedStringKey, products: [OECTradeProduct]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold))
            ForEach(products) { product in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(product.name).font(.subheadline).lineLimit(2)
                    Spacer(minLength: 6)
                    Text(product.share, format: .percent.precision(.fractionLength(0)))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func compactUSD(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").notation(.compactName).precision(.fractionLength(0...1)))
    }

    private func load() async {
        phase = .loading
        if let snapshot = await OECService.snapshot(forCountryISO2: countryISO2) {
            phase = .loaded(snapshot)
        } else {
            phase = .none
        }
    }
}
