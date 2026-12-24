import SwiftUI
import CoreLocation

struct MaplightHeroCard: View {
    let data: PassportData
    let snapshot: MaplightCoverageSnapshot
    let source: PassportInsightSource
    let theme: ShareTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label("MAPLIGHT", systemImage: "light.beacon.max.fill")
                    .font(.caption.weight(.black)).tracking(1.4)
                    .foregroundStyle(.orange)
                Spacer()
                Text(verbatim: snapshot.radius.label)
                    .font(.caption.weight(.semibold)).foregroundStyle(theme.subtext)
            }
            MaplightCardMap(cells: snapshot.generalizedCells, theme: theme)
                .frame(height: 250)
                .clipShape(Circle())
                .shadow(color: .orange.opacity(0.38), radius: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.title2.bold()).foregroundStyle(theme.text)
                Text("\(snapshot.landSquareKilometers.formatted(.number.precision(.fractionLength(0)))) km² illuminated")
                    .font(.subheadline).foregroundStyle(theme.subtext)
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(.orange, theme: theme)
    }

    private var headline: LocalizedStringKey {
        switch source {
        case .photos: "Your photos light up the world"
        case .addedPlaces: "Your added places light up the world"
        case .both: "Your travels light up the world"
        }
    }
}

struct MaplightStatsCard: View {
    let data: PassportData
    let snapshot: MaplightCoverageSnapshot
    let theme: ShareTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("MAPLIGHT", systemImage: "sparkles")
                .font(.caption.weight(.black)).tracking(1.4).foregroundStyle(.orange)
            Text(String(format: "%.4f%%", snapshot.earthLandPercent))
                .font(.system(size: 52, weight: .black, design: .rounded))
                .foregroundStyle(theme.text)
            Text("estimated Earth land uncovered")
                .font(.subheadline).foregroundStyle(theme.subtext)
            HStack {
                stat(snapshot.countriesLit.formatted(), "countries")
                stat(snapshot.originCount.formatted(), "origins")
                stat(snapshot.continents.count.formatted(), "continents")
            }
            Divider().overlay(theme.subtext.opacity(0.35))
            ForEach(snapshot.sourceBreakdown.filter { $0.origins > 0 }, id: \.source) { item in
                HStack {
                    Label(item.source.title, systemImage: item.source.systemImage)
                    Spacer()
                    Text(item.origins.formatted()).fontWeight(.bold)
                }
                .font(.subheadline).foregroundStyle(theme.text)
            }
            Text("Generalized for sharing · \(snapshot.radius.label) reveal radius")
                .font(.caption).foregroundStyle(theme.subtext)
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(.orange, theme: theme)
    }

    private func stat(_ value: String, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.bold()).foregroundStyle(theme.text)
            Text(label).font(.caption).foregroundStyle(theme.subtext)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MaplightCardMap: View {
    let cells: [String]
    let theme: ShareTheme

    var body: some View {
        Canvas { context, size in
            let store = CountryGeometryStore.shared
            store.loadIfNeeded()
            func point(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
                CGPoint(x: (coordinate.longitude + 180) / 360 * size.width,
                        y: (90 - coordinate.latitude) / 180 * size.height)
            }
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .color(theme.isLight ? Color(white: 0.16) : .black))
            for polygons in store.ringsByISO2.values {
                for ring in polygons where ring.count > 2 {
                    var path = Path()
                    for (index, coordinate) in ring.enumerated() {
                        if index == 0 { path.move(to: point(coordinate)) }
                        else { path.addLine(to: point(coordinate)) }
                    }
                    path.closeSubpath()
                    context.fill(path, with: .color(theme.isLight
                                                    ? Color(white: 0.30) : Color(white: 0.10)))
                }
            }
            for cell in cells {
                let coordinate = MaplightGeohash.center(of: cell)
                let center = point(CLLocationCoordinate2D(
                    latitude: coordinate.latitude, longitude: coordinate.longitude))
                let radius: CGFloat = 7
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: center.x - radius, y: center.y - radius,
                        width: radius * 2, height: radius * 2)),
                    with: .radialGradient(
                        Gradient(colors: [.yellow, .orange.opacity(0.55), .orange.opacity(0)]),
                        center: center, startRadius: 0, endRadius: radius))
            }
        }
    }
}
