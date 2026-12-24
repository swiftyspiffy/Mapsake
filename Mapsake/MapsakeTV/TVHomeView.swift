import SwiftUI
import UIKit

struct TVHomeView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(TVReadModel.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("tv.reduceMotion") private var tvReduceMotion = false
    var body: some View {
        TVPage(title: "Home") {
            HStack(spacing: 36) {
                VStack(alignment: .leading, spacing: 24) {
                    Text(verbatim: marks.profile?.displayName ?? "Mapsake")
                        .font(.system(size: 66, weight: .bold, design: .rounded))
                    Text("Your world, together").font(.title).foregroundStyle(.secondary)
                    Text("\(appState.countedCount(marks.countryCodes(status: .visited))) countries visited")
                        .font(.title2).foregroundStyle(appState.accent)
                    NavigationLink { TVPlaceBrowser() } label: {
                        Label("Explore your places", systemImage: "globe.americas.fill")
                    }.accessibilityIdentifier("tv.home.places")
                    NavigationLink { TVSearchView() } label: {
                        Label("Search", systemImage: "magnifyingglass")
                    }.accessibilityIdentifier("tv.home.search")
                }.frame(maxWidth: .infinity, alignment: .leading)
                RealisticGlobeView(highlighted: marks.countryCodes(status: .visited),
                    accent: UIColor(appState.accent), theme: appState.globeTheme,
                    rotationDuration: reduceMotion || tvReduceMotion || !appState.globeAutoRotate ? 0 : 120, interactive: false)
                    .frame(maxWidth: 600).frame(height: 450).accessibilityHidden(true)
            }.padding(36).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 36))
            if marks.marks.isEmpty { TVEmptyState() }
            if !library.trips.isEmpty {
                TVSection(title: "Recent trips") {
                    LazyVGrid(columns: TVDesign.wideColumns, alignment: .leading, spacing: 32) {
                        ForEach(library.trips.prefix(6)) { trip in
                            NavigationLink { TVTripDetailView(trip: trip) } label: { TVTripTile(trip: trip) }
                                .buttonStyle(.card).accessibilityIdentifier("tv.home.trip.\(trip.id)")
                        }
                    }
                }
            }
            TVSection(title: "Discover") {
                // Three fixed shortcuts must exist even below the empty-library message.
                // A lazy grid can leave no focusable child to scroll toward across that gap.
                HStack(alignment: .top, spacing: 32) {
                    NavigationLink { TVMemoriesView() } label: {
                        TVTile(title: String(localized: "Memories"), subtitle: String(localized: "On This Day"), icon: "clock.arrow.circlepath", color: .purple)
                    }.buttonStyle(.card).accessibilityIdentifier("tv.home.discover.memories")
                    NavigationLink { TVAchievementsView() } label: {
                        TVTile(title: String(localized: "Achievements"), subtitle: String(localized: "Almost There"), icon: "rosette", color: .orange)
                    }.buttonStyle(.card).accessibilityIdentifier("tv.home.discover.achievements")
                    NavigationLink { TVPlaceBrowser(status: .next) } label: {
                        TVTile(title: String(localized: "Next"), icon: "sparkles", color: appState.accent(for: .next))
                    }.buttonStyle(.card).accessibilityIdentifier("tv.home.discover.next")
                }
            }
        }
    }
}

struct TVExploreView: View {
    var body: some View {
        TVPage(title: "Explore") {
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                link("Search", "magnifyingglass", .blue) { TVSearchView() }
                link("Achievements", "rosette", .orange) { TVAchievementsView() }
                link("Memories", "clock.arrow.circlepath", .purple) { TVMemoriesView() }
                link("Travel DNA", "sparkles", .pink) { TVInsightsView() }
                link("Photo Routes", "point.topleft.down.to.point.bottomright.curvepath", .blue) { TVPhotoRoutesView() }
                link("World Clock", "clock", .teal) { TVWorldClockView() }
                link("Tools", "wrench.and.screwdriver", .cyan) { TVToolsView() }
                link("Parks & Heritage", "leaf.fill", .green) { TVParksView() }
                link("Photos", "photo.on.rectangle.angled", .blue) { TVPhotosView() }
                link("Constellations", "sparkles", .purple) { TVConstellationsView() }
                link("Travel Games", "gamecontroller.fill", .orange) { TVGamesView() }
                link("Imported Routes", "point.topleft.down.to.point.bottomright.curvepath", .blue) { ImportedRoutesView() }
            }
        }
    }
    private func link<Destination: View>(_ title: String.LocalizationValue, _ icon: String, _ color: Color,
                                        @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            TVTile(title: String(localized: title), icon: icon, color: color)
        }.buttonStyle(.card).accessibilityIdentifier("tv.explore.\(String(localized: title))")
    }
}
