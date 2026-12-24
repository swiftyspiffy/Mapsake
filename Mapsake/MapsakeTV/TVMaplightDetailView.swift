import SwiftUI
import Charts

struct TVMaplightDetailView: View {
    @Environment(TVReadModel.self) private var library
    private var snapshot: MaplightCoverageSnapshot { library.maplight }
    var body: some View {
        TVPage(title: "Maplight") {
            HStack(spacing: 40) {
                Text("\(snapshot.landSquareKilometers.formatted(.number.precision(.fractionLength(0)))) km² uncovered")
                Text("\(snapshot.countriesLit) countries")
                Text("\(snapshot.originCount) origins")
            }.font(.title2)
            if !snapshot.timeline.isEmpty {
                TVSection(title: "History") {
                    Chart(snapshot.timeline) { value in
                        BarMark(x: .value("Year", String(value.year)),
                                y: .value("Area", value.squareKilometers))
                            .foregroundStyle(.orange.gradient)
                    }.frame(height: 330)
                    ForEach(snapshot.timeline.reversed()) { value in
                        HStack {
                            Text(verbatim: String(value.year)).font(.title2)
                            Spacer()
                            Text("\(value.squareKilometers.formatted(.number.precision(.fractionLength(0)))) km²")
                            Text("\(value.countries) countries")
                        }.padding(20).focusable().accessibilityElement(children: .combine)
                    }
                }
            }
            TVSection(title: "Sources") {
                ForEach(snapshot.sourceBreakdown, id: \.source) { value in
                    HStack {
                        Label(value.source.title, systemImage: value.source.systemImage)
                        Spacer()
                        Text("\(value.origins) origins")
                    }.padding(20).focusable().accessibilityElement(children: .combine)
                }
            }
            TVSection(title: "Countries") {
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(snapshot.countries.sorted { $0.squareKilometers > $1.squareKilometers }, id: \.iso2) { value in
                        NavigationLink { TVCountryView(iso2: value.iso2) } label: {
                            TVTile(title: PlaceNameLocalization.countryName(iso2: value.iso2),
                                   subtitle: String(localized: "\(value.squareKilometers.formatted(.number.precision(.fractionLength(0)))) km²"),
                                   icon: "sparkles", color: .orange)
                        }.buttonStyle(.card)
                    }
                }
            }
        }
    }
}
