import SwiftUI

struct TVInsightsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TVPhotoLibrary.self) private var media
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @State private var dna = TravelDNAModel()
    @State private var bodyClock = BodyClockStats()
    @State private var statistics: [TravelStatItem] = []
    var body: some View {
        TVPage(title: "Statistics") {
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                ForEach(statistics) { item in
                    VStack(alignment: .leading, spacing: 16) {
                        Label(item.label, systemImage: item.icon).foregroundStyle(appState.accent)
                        Text(verbatim: item.value).font(.largeTitle.weight(.bold))
                        Text(verbatim: item.caption).font(.title3).foregroundStyle(.secondary)
                    }.padding(30).frame(maxWidth: .infinity, minHeight: 240, alignment: .leading)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
                        .focusable().accessibilityElement(children: .combine)
                }
            }
            TVSection(title: "Travel DNA") {
                if let result = dna.result, !result.forming {
                    Text(verbatim: result.primary?.name ?? String(localized: "Your Travel DNA is forming"))
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                    LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                        ForEach(result.present) { trait in
                            let score = result.score(trait) ?? 0
                            VStack(alignment: .leading, spacing: 18) {
                                Text(verbatim: trait.name).font(.title2.weight(.bold))
                                ProgressView(value: score).tint(.purple)
                                HStack {
                                    Text(verbatim: trait.lowPole)
                                    Spacer()
                                    Text(verbatim: trait.highPole)
                                }.font(.body).foregroundStyle(.secondary)
                                Text(verbatim: trait.lean(score)).font(.title3)
                            }.padding(28).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
                                .focusable().accessibilityElement(children: .combine)
                        }
                    }
                    ForEach(result.facts) { fact in Text(verbatim: fact.text).font(.title3) }
                } else {
                    TVEmptyState(title: "My Travel DNA is still forming", message: "Mark places you've visited to see how off the beaten path your map is.", icon: "sparkles")
                }
            }
            TVSection(title: "Body Clock") {
                Text("Approximate time-zone crossings from your dated places")
                    .font(.title3).foregroundStyle(.secondary)
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    evidence("Time zones crossed", bodyClock.zonesCrossed.formatted(), "airplane")
                    evidence("Days tracked", bodyClock.daysTracked.formatted(), "calendar")
                    evidence("Hour bands visited", bodyClock.bandsVisited.count.formatted(), "clock")
                }
                if let hop = bodyClock.biggestHop {
                    Text(verbatim: "\(hop.from) → \(hop.to) · \(hop.zones) h · \(hop.year)").font(.title2)
                }
            }
            if let rarity = RaritySummary.build(countryISOs: marks.countryCodes(status: .visited)) {
                TVSection(title: "Rarity") {
                    Text("\(rarity.totalPoints) points").font(.largeTitle)
                    LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                        ForEach(marks.countryCodes(status: .visited).sorted(), id: \.self) { code in
                            NavigationLink { TVCountryView(iso2: code) } label: {
                                TVTile(title: PlaceNameLocalization.countryName(iso2: code), icon: "sparkles", color: .purple)
                            }.buttonStyle(.card)
                        }
                    }
                }
            }
            TVSection(title: "Time Spent") {
                let groups = Dictionary(grouping: marks.marks.filter { $0.status != .next }, by: { CanonicalPlaceResolver.effectiveCountryISO2($0) ?? "" })
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(groups.keys.filter { !$0.isEmpty }.sorted(), id: \.self) { code in
                        NavigationLink { TVPlaceBrowser(country: code) } label: {
                            TVTile(title: PlaceNameLocalization.countryName(iso2: code),
                                   subtitle: String(localized: "Days recorded"),
                                   icon: "calendar", value: Self.days(groups[code] ?? []).formatted(), color: .teal)
                        }.buttonStyle(.card)
                    }
                }
            }
        }
        .onExitCommand { dismiss() }
        .task(id: "\(marks.revision)|\(media.revision)") {
            let metadata = media.records.map(\.meta)
            let cache = await Task.detached(priority: .utility) { TravelStats.computeCacheStats(metadata) }.value
            guard !Task.isCancelled else { return }
            statistics = TravelStats.compute(marks, cache: cache)
            await dna.refresh(marks, photoEvidence: (media.records.compactMap(\.meta.altitude), media.records.count))
            var samples = marks.marks.filter { $0.status != .next }.flatMap { mark -> [BodyClockProjection.Sample] in
                guard let lat = mark.latitude, let lon = mark.longitude else { return [] }
                let dates = mark.presenceDays.isEmpty ? [mark.startDate].compactMap { $0 } : mark.presenceDays
                return dates.map { BodyClockProjection.Sample(date: $0, lat: lat, lon: lon, name: mark.name, hasExactTime: false) }
            }
            samples += media.records.compactMap { record in
                guard let date = record.meta.date else { return nil }
                return BodyClockProjection.Sample(date: date, lat: record.meta.lat, lon: record.meta.lon,
                                                  name: record.primaryLocation, hasExactTime: true)
            }
            let home = marks.profile?.homeLongitude
            bodyClock = await Task.detached(priority: .utility) { BodyClockProjection.evaluate(homeLongitude: home, samples: samples) }.value
        }
    }
    private func evidence(_ label: String.LocalizationValue, _ value: String, _ icon: String) -> some View {
        NavigationLink { TVPlaceBrowser() } label: {
            TVTile(title: String(localized: label), icon: icon, value: value, color: appState.accent)
        }.buttonStyle(.card)
    }
    static func days(_ marks: [PlaceMark]) -> Int {
        Int(DataMapMetric.values(marks, .time).values.reduce(0, +))
    }
}
