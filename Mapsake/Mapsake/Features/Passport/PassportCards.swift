import SwiftUI

// MARK: - Card chrome

extension View {
    func passportCard(_ accent: Color, theme: ShareTheme = .dark) -> some View {
        self
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: theme.bgOverride ?? theme.bg, startPoint: .top, endPoint: .bottom))
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(accent.opacity(theme.isLight ? 0.35 : 0.3), lineWidth: 1)
            )
    }
}

/// Branded footer baked into every share image: app logo, wordmark, durable URL, and a campaign QR.
/// The QR contains no travel data; it resolves only to the Mapsake App Store page.
func passportBrandFooter(_ colors: [Color], _ theme: ShareTheme) -> some View {
    let accent = colors.indices.contains(0) ? colors[0] : TravelStatus.visited.defaultAccent
    return HStack(spacing: 8) {
        Image("app_logo")
            .resizable().frame(width: 22, height: 22)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        (Text(verbatim: "Mapsake").foregroundColor(theme.text)
         + Text(verbatim: ".").foregroundColor(accent))
            .font(.caption.weight(.semibold))
        Spacer()
        VStack(alignment: .trailing, spacing: 1) {
            Text("Make your map")
                .font(.system(size: 8, weight: .semibold, design: .rounded))
                .foregroundStyle(theme.text.opacity(0.72))
            Text(verbatim: "mapsake.app")
                .font(.system(size: 8, weight: .medium, design: .rounded))
                .foregroundStyle(theme.subtext.opacity(0.72))
        }
        #if !os(tvOS)
        if let qr = ShareQRCode.image(for: .passport, dimension: 128) {
            Image(uiImage: qr)
                .interpolation(.none)
                .resizable()
                .frame(width: 32, height: 32)
                .padding(3)
                .background(.white, in: RoundedRectangle(cornerRadius: 4))
                .accessibilityLabel("QR code to download Mapsake")
        }
        #endif
    }
}

// MARK: - Hero card (big numbers)

struct PassportCard: View {
    let data: PassportData
    var theme: ShareTheme = .dark
    private let cols = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(data.lensTitle.uppercased())
                .font(.caption.weight(.bold)).tracking(2).foregroundStyle(data.accent)
            LazyVGrid(columns: cols, spacing: 22) {
                BigStat(value: "\(data.countries)", label: "Countries", theme: theme)
                BigStat(value: "\(data.continents)", label: "Continents", theme: theme)
                BigStat(value: "\(data.regions)", label: "Regions", theme: theme)
                BigStat(value: "\(data.cities)", label: "Cities", theme: theme)
                BigStat(value: "\(data.airports)", label: "Airports", theme: theme)
                BigStat(value: "\(data.percent)%", label: data.region.fractionLabel, accent: data.accent, theme: theme)
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(data.accent, theme: theme)
    }
}

private struct BigStat: View {
    let value: String
    let label: LocalizedStringKey
    var accent: Color? = nil
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(accent ?? theme.text)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .contentTransition(.numericText())
            Text(label)
                .font(.caption2)
                .foregroundStyle(theme.subtext)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Stamps card

struct StampsCard: View {
    let data: PassportData
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("PASSPORT STAMPS")
                .font(.caption.weight(.bold)).tracking(2).foregroundStyle(data.accent)
            if data.flags.isEmpty {
                Text("No stamps yet. Mark some countries to fill your passport.")
                    .font(.subheadline).foregroundStyle(theme.subtext)
            } else {
                Text(data.flags.joined(separator: "  "))
                    .font(.system(size: 30)).lineSpacing(6)
            }
            Text(data.region.countriesCaption(count: data.countries, percent: data.percent)).shareSensitive(.places)
                .font(.subheadline).foregroundStyle(theme.text.opacity(0.7))
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(data.accent, theme: theme)
    }
}

// MARK: - Continents card

struct ContinentsCard: View {
    let data: PassportData
    let stats: [WorldCount.ContinentStat]
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(stats.filter { $0.visited > 0 }.count)")
                    .font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(theme.text)
                Text("/ \(stats.count) continents").font(.headline).foregroundStyle(theme.subtext)
            }
            ForEach(stats) { s in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(s.name).shareSensitive(.places).font(.subheadline).foregroundStyle(theme.text)
                        Spacer()
                        Text("\(s.visited)/\(s.total)").font(.caption).foregroundStyle(theme.subtext)
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(theme.text.opacity(0.1))
                            Capsule().fill(data.accent)
                                .frame(width: g.size.width * (s.total > 0 ? CGFloat(s.visited) / CGFloat(s.total) : 0))
                        }
                    }
                    .frame(height: 6)
                }
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(data.accent, theme: theme)
    }
}

// MARK: - Time spent card

struct TimeSpentCard: View {
    let data: PassportData
    let locales: [TopLocale]
    var theme: ShareTheme = .dark

    private var maxDays: Int { max(1, locales.map(\.days).max() ?? 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("TIME SPENT").font(.caption.weight(.bold)).tracking(2).foregroundStyle(data.accent)
            if locales.isEmpty {
                Text("No days tracked yet. Import photos or trips with dates to see where you've spent the most time.")
                    .font(.subheadline).foregroundStyle(theme.subtext)
            } else {
                ForEach(locales) { loc in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text((loc.iso.map { countryFlag($0) + " " } ?? "") + loc.name).shareSensitive(.places)
                                .font(.subheadline).foregroundStyle(theme.text).lineLimit(1)
                            Spacer()
                            Text("\(loc.days) days")
                                .font(.caption.weight(.semibold)).foregroundStyle(theme.subtext)
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(theme.text.opacity(0.1))
                                Capsule().fill(data.accent)
                                    .frame(width: g.size.width * CGFloat(loc.days) / CGFloat(maxDays))
                            }
                        }
                        .frame(height: 6)
                    }
                }
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(data.accent, theme: theme)
    }
}

// MARK: - Achievements card

struct AchievementsCard: View {
    let data: PassportData
    let achievements: [Achievement]
    var theme: ShareTheme = .dark
    private let cols = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

    private var unlocked: [Achievement] { achievements.filter(\.isUnlocked) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(unlocked.count)")
                    .font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(theme.text)
                Text("of \(achievements.count) achievements").font(.headline).foregroundStyle(theme.subtext)
            }
            let show = unlocked.isEmpty ? Array(achievements.prefix(6)) : Array(unlocked.prefix(9))
            LazyVGrid(columns: cols, spacing: 16) {
                ForEach(show) { a in
                    VStack(spacing: 6) {
                        AchievementIcon(achievement: a, point: 22,
                                        color: a.isUnlocked ? data.accent : theme.subtext)
                        Text(a.title)
                            .font(.caption2.weight(.semibold)).foregroundStyle(theme.text)
                            .multilineTextAlignment(.center).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity)
                    .opacity(a.isUnlocked ? 1 : 0.45)
                }
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(data.accent, theme: theme)
    }
}

// MARK: - Map share card (headline % + world map + counts + branding)

struct MapShareCard: View {
    let data: PassportData
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            (Text(verbatim: data.verb).foregroundColor(theme.text)
             + Text(verbatim: " ")
             + Text(verbatim: "\(data.percent)%").foregroundColor(data.accent)
             + Text(verbatim: "\n")
             + Text(data.region.fractionLabel).foregroundColor(theme.text))
                .shareSensitive(.places)
                .font(.title.bold())
                .padding(.trailing, 40)

            WorldMapCanvas(visited: Set(data.iso), land: theme.mapLand, visitedColor: data.accent,
                           colors: data.colors, cropBounds: data.cropBounds)
                .aspectRatio(2, contentMode: .fit)

            HStack(spacing: 0) {
                shareStat("\(data.countries)", "/ \(data.total)", "Countries")
                Spacer()
                shareStat("\(data.continents)", "/ \(data.continentsTotal)", "Continents")
                Spacer()
                shareStat("\(data.cities)", "", "Cities")
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(data.accent, theme: theme)
    }

    private func shareStat(_ value: String, _ total: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            (Text(value).foregroundColor(data.accent)
             + Text(total.isEmpty ? "" : " \(total)").foregroundColor(theme.subtext))
                .font(.title3.weight(.bold))
            Text(label).font(.caption2).foregroundStyle(theme.subtext)
        }
    }
}

