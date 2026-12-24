//
//  FeaturedDestinationsView.swift
//  Mapsake
//
//  A bundled catalog of parks and heritage sites. Entries become
//  ordinary manual custom marks only after an explicit toggle, so browsing never changes user data.
//

import MapKit
import OSLog
import SwiftUI

enum FeaturedDestinationKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case nationalPark
    case worldHeritage

    var id: String { rawValue }
    var title: LocalizedStringKey {
        self == .nationalPark ? "National Parks" : "World Heritage & Landmarks"
    }
    var rowTitle: String {
        self == .nationalPark
            ? String(localized: "National park")
            : String(localized: "World Heritage or landmark")
    }
    var icon: String { self == .nationalPark ? "leaf.fill" : "building.columns.fill" }
}

/// Original, scalable Mapsake line art for recognizable landmarks. The icons are destination-
/// specific rather than generic map symbols and remain crisp in lists, map badges, and details.
enum FeaturedLandmarkIcon: String, Codable, CaseIterable, Sendable {
    case eiffelTower = "eiffel_tower"
    case statueOfLiberty = "statue_of_liberty"
    case colosseum
    case bigBen = "big_ben"
    case leaningTower = "leaning_tower"
    case burjKhalifa = "burj_khalifa"
    case greatPyramid = "great_pyramid"
    case christRedeemer = "christ_redeemer"
    case mountRushmore = "mount_rushmore"
    case empireState = "empire_state"
    case sydneyOpera = "sydney_opera"

    static let allowedNames = Set(allCases.map(\.rawValue))
    var assetName: String { "landmark-\(rawValue)" }
}

struct FeaturedDestination: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let name: String
    let countryISO2: String
    let latitude: Double
    let longitude: Double
    let kind: FeaturedDestinationKind
    let continentCode: String?
    let wikidataID: String?
    let establishedYear: Int?
    let areaSquareKilometers: Double?
    let website: String?
    let websiteKind: String?
    let landmarkIcon: FeaturedLandmarkIcon?

    init(id: String, name: String, countryISO2: String, latitude: Double, longitude: Double,
         kind: FeaturedDestinationKind, continentCode: String? = nil,
         wikidataID: String? = nil, establishedYear: Int? = nil,
         areaSquareKilometers: Double? = nil, website: String? = nil,
         websiteKind: String? = nil, landmarkIcon: FeaturedLandmarkIcon? = nil) {
        self.id = id
        self.name = name
        self.countryISO2 = countryISO2
        self.latitude = latitude
        self.longitude = longitude
        self.kind = kind
        self.continentCode = continentCode
        self.wikidataID = wikidataID
        self.establishedYear = establishedYear
        self.areaSquareKilometers = areaSquareKilometers
        self.website = website
        self.websiteKind = websiteKind
        self.landmarkIcon = landmarkIcon
    }

    var place: GazetteerPlace {
        let country = GazetteerService.shared.country(iso2: countryISO2)
        return GazetteerPlace(
            rawID: "destination:\(id)", kind: .custom, name: name,
            subtitle: kind.rowTitle,
            countryISO2: countryISO2, regionCode: nil,
            continentCode: continentCode ?? country?.continentCode,
            latitude: latitude, longitude: longitude)
    }

    var websiteURL: URL? {
        guard let website, let url = URL(string: website), url.scheme == "https" else { return nil }
        return url
    }

    var landmarkIconName: String? { landmarkIcon?.rawValue }
    var iconAssetName: String? { landmarkIcon?.assetName }
}

struct FeaturedDestinationIcon: View {
    let destination: FeaturedDestination
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let asset = destination.iconAssetName {
                Image(asset).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName: destination.kind.icon).resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .foregroundStyle(.primary)
        .padding(size * 0.38)
        .background(.thinMaterial, in: RoundedRectangle(
            cornerRadius: size * 0.42, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.42, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        }
        .accessibilityHidden(true)
    }
}

enum FeaturedDestinationCatalog {
    /// Curated from public Wikidata, National Park Service, Parks Canada, and UNESCO references.
    /// The fallback keeps every previously shipped identity available without a network dependency.
    private static let fallbackDestinations: [FeaturedDestination] = [
        // United States national parks
        .init(id: "us-yellowstone", name: "Yellowstone National Park", countryISO2: "US", latitude: 44.60, longitude: -110.50, kind: .nationalPark),
        .init(id: "us-yosemite", name: "Yosemite National Park", countryISO2: "US", latitude: 37.75, longitude: -119.59, kind: .nationalPark),
        .init(id: "us-grand-canyon", name: "Grand Canyon National Park", countryISO2: "US", latitude: 36.06, longitude: -112.14, kind: .nationalPark),
        .init(id: "us-zion", name: "Zion National Park", countryISO2: "US", latitude: 37.30, longitude: -113.03, kind: .nationalPark),
        .init(id: "us-glacier", name: "Glacier National Park", countryISO2: "US", latitude: 48.76, longitude: -113.79, kind: .nationalPark),
        .init(id: "us-rocky-mountain", name: "Rocky Mountain National Park", countryISO2: "US", latitude: 40.34, longitude: -105.68, kind: .nationalPark),
        .init(id: "us-acadia", name: "Acadia National Park", countryISO2: "US", latitude: 44.34, longitude: -68.27, kind: .nationalPark),
        .init(id: "us-smokies", name: "Great Smoky Mountains National Park", countryISO2: "US", latitude: 35.61, longitude: -83.43, kind: .nationalPark),
        .init(id: "us-olympic", name: "Olympic National Park", countryISO2: "US", latitude: 47.80, longitude: -123.60, kind: .nationalPark),
        .init(id: "us-joshua-tree", name: "Joshua Tree National Park", countryISO2: "US", latitude: 33.79, longitude: -115.90, kind: .nationalPark),
        .init(id: "us-grand-teton", name: "Grand Teton National Park", countryISO2: "US", latitude: 43.79, longitude: -110.68, kind: .nationalPark),
        .init(id: "us-bryce", name: "Bryce Canyon National Park", countryISO2: "US", latitude: 37.63, longitude: -112.17, kind: .nationalPark),
        .init(id: "us-arches", name: "Arches National Park", countryISO2: "US", latitude: 38.68, longitude: -109.57, kind: .nationalPark),
        .init(id: "us-everglades", name: "Everglades National Park", countryISO2: "US", latitude: 25.29, longitude: -80.90, kind: .nationalPark),
        .init(id: "us-denali", name: "Denali National Park and Preserve", countryISO2: "US", latitude: 63.33, longitude: -150.50, kind: .nationalPark),

        // Canadian national parks
        .init(id: "ca-banff", name: "Banff National Park", countryISO2: "CA", latitude: 51.18, longitude: -115.57, kind: .nationalPark),
        .init(id: "ca-jasper", name: "Jasper National Park", countryISO2: "CA", latitude: 52.87, longitude: -118.08, kind: .nationalPark),
        .init(id: "ca-gros-morne", name: "Gros Morne National Park", countryISO2: "CA", latitude: 49.69, longitude: -57.74, kind: .nationalPark),
        .init(id: "ca-pacific-rim", name: "Pacific Rim National Park Reserve", countryISO2: "CA", latitude: 49.06, longitude: -125.72, kind: .nationalPark),
        .init(id: "ca-cape-breton", name: "Cape Breton Highlands National Park", countryISO2: "CA", latitude: 46.73, longitude: -60.64, kind: .nationalPark),
        .init(id: "ca-fundy", name: "Fundy National Park", countryISO2: "CA", latitude: 45.62, longitude: -65.03, kind: .nationalPark),
        .init(id: "ca-kluane", name: "Kluane National Park and Reserve", countryISO2: "CA", latitude: 60.76, longitude: -137.51, kind: .nationalPark),
        .init(id: "ca-nahanni", name: "Nahanni National Park Reserve", countryISO2: "CA", latitude: 61.61, longitude: -125.90, kind: .nationalPark),
        .init(id: "ca-bruce", name: "Bruce Peninsula National Park", countryISO2: "CA", latitude: 45.23, longitude: -81.52, kind: .nationalPark),
        .init(id: "ca-auyuittuq", name: "Auyuittuq National Park", countryISO2: "CA", latitude: 67.37, longitude: -66.01, kind: .nationalPark),

        // European parks and heritage landscapes
        .init(id: "hr-plitvice", name: "Plitvice Lakes National Park", countryISO2: "HR", latitude: 44.88, longitude: 15.62, kind: .nationalPark),
        .init(id: "is-thingvellir", name: "Þingvellir National Park", countryISO2: "IS", latitude: 64.26, longitude: -21.13, kind: .nationalPark),
        .init(id: "es-teide", name: "Teide National Park", countryISO2: "ES", latitude: 28.27, longitude: -16.64, kind: .nationalPark),
        .init(id: "pl-bialowieza", name: "Białowieża Forest", countryISO2: "PL", latitude: 52.70, longitude: 23.87, kind: .worldHeritage),
        .init(id: "it-dolomites", name: "The Dolomites", countryISO2: "IT", latitude: 46.54, longitude: 12.14, kind: .worldHeritage),
        .init(id: "ch-jungfrau", name: "Swiss Alps Jungfrau-Aletsch", countryISO2: "CH", latitude: 46.50, longitude: 8.03, kind: .worldHeritage),
        .init(id: "gb-lake-district", name: "The English Lake District", countryISO2: "GB", latitude: 54.46, longitude: -3.09, kind: .worldHeritage),
        .init(id: "fr-mont-saint-michel", name: "Mont-Saint-Michel", countryISO2: "FR", latitude: 48.64, longitude: -1.51, kind: .worldHeritage),
        .init(id: "de-museum-island", name: "Museum Island, Berlin", countryISO2: "DE", latitude: 52.52, longitude: 13.40, kind: .worldHeritage),
        .init(id: "gr-acropolis", name: "Acropolis of Athens", countryISO2: "GR", latitude: 37.97, longitude: 23.73, kind: .worldHeritage),
        .init(id: "pt-sintra", name: "Cultural Landscape of Sintra", countryISO2: "PT", latitude: 38.79, longitude: -9.39, kind: .worldHeritage),
        .init(id: "cz-prague", name: "Historic Centre of Prague", countryISO2: "CZ", latitude: 50.09, longitude: 14.42, kind: .worldHeritage),

        // Worldwide heritage and natural landmarks
        .init(id: "pe-machu-picchu", name: "Historic Sanctuary of Machu Picchu", countryISO2: "PE", latitude: -13.16, longitude: -72.55, kind: .worldHeritage),
        .init(id: "ec-galapagos", name: "Galápagos Islands", countryISO2: "EC", latitude: -0.95, longitude: -90.97, kind: .worldHeritage),
        .init(id: "ar-iguazu", name: "Iguazú National Park", countryISO2: "AR", latitude: -25.70, longitude: -54.44, kind: .nationalPark),
        .init(id: "tz-serengeti", name: "Serengeti National Park", countryISO2: "TZ", latitude: -2.33, longitude: 34.57, kind: .nationalPark),
        .init(id: "bw-okavango", name: "Okavango Delta", countryISO2: "BW", latitude: -19.28, longitude: 22.90, kind: .worldHeritage),
        .init(id: "za-robben", name: "Robben Island", countryISO2: "ZA", latitude: -33.81, longitude: 18.37, kind: .worldHeritage),
        .init(id: "au-great-barrier", name: "Great Barrier Reef", countryISO2: "AU", latitude: -18.29, longitude: 147.70, kind: .worldHeritage),
        .init(id: "au-uluru", name: "Uluṟu-Kata Tjuṯa National Park", countryISO2: "AU", latitude: -25.34, longitude: 131.04, kind: .nationalPark),
        .init(id: "nz-fiordland", name: "Te Wāhipounamu", countryISO2: "NZ", latitude: -45.04, longitude: 167.32, kind: .worldHeritage),
        .init(id: "id-komodo", name: "Komodo National Park", countryISO2: "ID", latitude: -8.55, longitude: 119.49, kind: .nationalPark),
        .init(id: "kh-angkor", name: "Angkor", countryISO2: "KH", latitude: 13.41, longitude: 103.87, kind: .worldHeritage),
        .init(id: "vn-ha-long", name: "Ha Long Bay", countryISO2: "VN", latitude: 20.91, longitude: 107.18, kind: .worldHeritage),
        .init(id: "np-sagarmatha", name: "Sagarmatha National Park", countryISO2: "NP", latitude: 27.96, longitude: 86.91, kind: .nationalPark),
        .init(id: "in-taj-mahal", name: "Taj Mahal", countryISO2: "IN", latitude: 27.17, longitude: 78.04, kind: .worldHeritage),
        .init(id: "jo-petra", name: "Petra", countryISO2: "JO", latitude: 30.33, longitude: 35.44, kind: .worldHeritage),
        .init(id: "cn-wulingyuan", name: "Wulingyuan Scenic Area", countryISO2: "CN", latitude: 29.33, longitude: 110.50, kind: .worldHeritage),
        .init(id: "jp-itsukushima", name: "Itsukushima Shinto Shrine", countryISO2: "JP", latitude: 34.30, longitude: 132.32, kind: .worldHeritage),

        // Recognizable highlights rendered with original, destination-specific Mapsake vector art.
        .init(id: "wd-Q243", name: "Eiffel Tower", countryISO2: "FR", latitude: 48.858296, longitude: 2.294479, kind: .worldHeritage, continentCode: "EU", wikidataID: "Q243", landmarkIcon: .eiffelTower),
        .init(id: "wd-Q9202", name: "Statue of Liberty", countryISO2: "US", latitude: 40.689209, longitude: -74.044425, kind: .worldHeritage, continentCode: "NA", wikidataID: "Q9202", landmarkIcon: .statueOfLiberty),
        .init(id: "wd-Q10285", name: "Colosseum", countryISO2: "IT", latitude: 41.890278, longitude: 12.492222, kind: .worldHeritage, continentCode: "EU", wikidataID: "Q10285", landmarkIcon: .colosseum),
        .init(id: "wd-Q41225", name: "Big Ben", countryISO2: "GB", latitude: 51.50067, longitude: -0.12457, kind: .worldHeritage, continentCode: "EU", wikidataID: "Q41225", landmarkIcon: .bigBen),
        .init(id: "wd-Q39054", name: "Leaning Tower of Pisa", countryISO2: "IT", latitude: 43.72301, longitude: 10.396624, kind: .worldHeritage, continentCode: "EU", wikidataID: "Q39054", landmarkIcon: .leaningTower),
        .init(id: "wd-Q12495", name: "Burj Khalifa", countryISO2: "AE", latitude: 25.197222, longitude: 55.274167, kind: .worldHeritage, continentCode: "AS", wikidataID: "Q12495", landmarkIcon: .burjKhalifa),
        .init(id: "wd-Q37200", name: "Great Pyramid of Giza", countryISO2: "EG", latitude: 29.97915, longitude: 31.13422, kind: .worldHeritage, continentCode: "AF", wikidataID: "Q37200", landmarkIcon: .greatPyramid),
        .init(id: "wd-Q79961", name: "Christ the Redeemer", countryISO2: "BR", latitude: -22.951916, longitude: -43.210464, kind: .worldHeritage, continentCode: "SA", wikidataID: "Q79961", landmarkIcon: .christRedeemer),
        .init(id: "wd-Q83497", name: "Mount Rushmore", countryISO2: "US", latitude: 43.878889, longitude: -103.459167, kind: .worldHeritage, continentCode: "NA", wikidataID: "Q83497", landmarkIcon: .mountRushmore),
        .init(id: "wd-Q9188", name: "Empire State Building", countryISO2: "US", latitude: 40.748333, longitude: -73.985556, kind: .worldHeritage, continentCode: "NA", wikidataID: "Q9188", landmarkIcon: .empireState),
        .init(id: "wd-Q45178", name: "Sydney Opera House", countryISO2: "AU", latitude: -33.857058, longitude: 151.214897, kind: .worldHeritage, continentCode: "OC", wikidataID: "Q45178", landmarkIcon: .sydneyOpera),
    ]

    static let destinations: [FeaturedDestination] = {
        guard
            let url = Bundle.main.url(forResource: "featured-destinations", withExtension: "json"),
            let data = try? Data(contentsOf: url),
            let decoded = try? JSONDecoder().decode([FeaturedDestination].self, from: data),
            decoded.count >= fallbackDestinations.count
        else { return fallbackDestinations }
        return decoded
    }()
}

/// Lens-aware count for Profile Inventory. Catalog marks use stable namespaced IDs, so the count
/// remains correct across duplicate imports without changing or deleting any stored record.
enum FeaturedDestinationInventory {
    static func count(in marks: [PlaceMark], status: TravelStatus) -> Int {
        Set(marks.compactMap { mark -> String? in
            guard mark.status == status,
                  let id = mark.gazetteerID,
                  id.hasPrefix("destination:") else { return nil }
            return id
        }).count
    }
}

enum FeaturedDestinationHighlights {
    static func destinations(
        from marks: [PlaceMark], statuses: Set<TravelStatus>,
        continentCode: String? = nil, limit: Int = 12
    ) -> [FeaturedDestination] {
        guard limit > 0 else { return [] }
        let selected = Set(marks.compactMap { mark -> String? in
            guard statuses.contains(mark.status),
                  let raw = mark.gazetteerID,
                  raw.hasPrefix("destination:") else { return nil }
            return String(raw.dropFirst("destination:".count))
        })
        return FeaturedDestinationCatalog.destinations.filter { destination in
            selected.contains(destination.id)
                && destination.landmarkIcon != nil
                && (continentCode == nil || destination.continentCode == continentCode)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        .prefix(limit).map { $0 }
    }
}

#if !os(tvOS)
struct FeaturedDestinationsView: View {
    @Environment(\.locale) private var locale
    @State private var query = ""

    private var filtered: [FeaturedDestination] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return FeaturedDestinationCatalog.destinations }
        return FeaturedDestinationCatalog.destinations.filter { destination in
            destination.name.localizedCaseInsensitiveContains(needle)
                || countryName(destination.countryISO2).localizedCaseInsensitiveContains(needle)
        }
    }

    private var grouped: [(String, [FeaturedDestination])] {
        let order = ["NA", "EU", "AS", "OC", "SA", "AF", "other"]
        let groups = Dictionary(grouping: filtered) { $0.continentCode ?? "other" }
        return order.compactMap { code in
            guard let values = groups[code], !values.isEmpty else { return nil }
            return (code, values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
    }

    var body: some View {
        List {
            ForEach(grouped, id: \.0) { code, values in
                Section {
                    ForEach(values) { destination in
                        NavigationLink {
                            FeaturedDestinationDetailView(destination: destination)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: destination.name)
                                    Text(verbatim: "\(countryFlag(destination.countryISO2)) \(countryName(destination.countryISO2))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                FeaturedDestinationIcon(destination: destination)
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                } header: {
                    Text(continentName(code))
                }
            }
            Section {
                Text("This curated offline catalog uses public references from the U.S. National Park Service, Parks Canada, and the UNESCO World Heritage Centre. More destinations can be added in future updates.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Parks & Heritage")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Park, landmark, or country")
    }

    private func countryName(_ iso2: String) -> String {
        locale.localizedString(forRegionCode: iso2)
            ?? GazetteerService.shared.countryName(forISO2: iso2)
            ?? iso2
    }


    private func continentName(_ code: String) -> String {
        switch code {
        case "NA": String(localized: "North America")
        case "EU": String(localized: "Europe")
        case "AS": String(localized: "Asia")
        case "OC": String(localized: "Oceania")
        case "SA": String(localized: "South America")
        case "AF": String(localized: "Africa")
        default: String(localized: "Other")
        }
    }
}

struct FeaturedDestinationDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.locale) private var locale
    let destination: FeaturedDestination
    @State private var wikiSummary: WikiSummary?
    @State private var wikiLoading = false
    @State private var destinationPhotoIDs: [String] = []
    @State private var photosLoading = false
    @State private var selectedSection: DetailSection = .info

    private enum DetailSection: String, CaseIterable, Identifiable {
        case info, photos
        var id: String { rawValue }
        var title: LocalizedStringKey { self == .info ? "Info" : "Photos" }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                destinationHeader
                    .accessibilityIdentifier("featuredDestination.header")

                Map(initialPosition: .region(MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: destination.latitude,
                                                   longitude: destination.longitude),
                    span: MKCoordinateSpan(latitudeDelta: 4, longitudeDelta: 4)))) {
                    Annotation(destination.name,
                               coordinate: CLLocationCoordinate2D(
                                latitude: destination.latitude,
                                longitude: destination.longitude)) {
                        FeaturedDestinationIcon(destination: destination, size: 23)
                            .foregroundStyle(.white)
                            .padding(9)
                            .background(.green, in: Circle())
                            .shadow(radius: 3, y: 2)
                    }
                }
                .frame(height: 230)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityIdentifier("featuredDestination.map")

                HStack(spacing: 10) {
                    ForEach(TravelStatus.allCases) { status in
                        Button {
                            marks.toggle(destination.place, status)
                        } label: {
                            Label(status.localizedTitle, systemImage: status.systemImage)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(marks.isMarked(destination.place, status)
                              ? status.defaultAccent : Color.secondary.opacity(0.45))
                        .foregroundStyle(Theme.controlForeground)
                        .accessibilityIdentifier(
                            "featuredDestination.status.\(status.rawValue)")
                    }
                }

                if photosLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Finding photos from this place")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("featuredDestination.photosLoading")
                }

                if !destinationPhotoIDs.isEmpty {
                    Picker("Section", selection: $selectedSection) {
                        ForEach(DetailSection.allCases) { section in
                            Text(section.title).tag(section)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("featuredDestination.tabs")
                }

                if selectedSection == .photos, !destinationPhotoIDs.isEmpty {
                    PhotoGrid(
                        assetIDs: destinationPhotoIDs, placeName: destination.name,
                        thumbSize: 112)
                        .accessibilityIdentifier("featuredDestination.photos")
                } else {
                    destinationInfo
                }
            }
            .padding()
        }
        .navigationTitle(destination.kind == .nationalPark ? "National Park" : "Park & Monument")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(destination.id)|\(appState.wikiInfoEnabled)") {
            await loadWikipedia()
        }
        .task(id: destination.id) {
            await loadDestinationPhotos()
        }
    }

    private var destinationInfo: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Label(countryLabel, systemImage: "globe")
                HStack(spacing: 8) {
                    FeaturedDestinationIcon(destination: destination, size: 15)
                    Text(destination.kind.rowTitle)
                }
                if let year = destination.establishedYear {
                    Label(String(localized: "Established \(year)"), systemImage: "calendar")
                }
                if let area = destination.areaSquareKilometers {
                    Label(areaLabel(area), systemImage: "square.dashed")
                }
                Label(coordinateLabel, systemImage: "location")
            }
            .font(.subheadline)

            if let url = destination.websiteURL {
                Link(destination: url) {
                    Label(websiteLabel, systemImage: "safari")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("featuredDestination.website")
            }

            if appState.wikiInfoEnabled { destinationWikipedia }
        }
    }

    @ViewBuilder
    private var destinationHeader: some View {
        if appState.wikiInfoEnabled, let url = wikiSummary?.bannerURL {
            ZStack(alignment: .bottomLeading) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Rectangle().fill(.secondary.opacity(0.12)).overlay(ProgressView())
                }
                .frame(maxWidth: .infinity).frame(height: 190).clipped()
                LinearGradient(
                    colors: [.clear, .black.opacity(0.78)],
                    startPoint: .center, endPoint: .bottom)
                Text(verbatim: destination.name)
                    .font(.title2.bold()).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                    .padding(16)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityIdentifier("featuredDestination.wikipediaBanner")
        } else {
            Text(verbatim: destination.name).font(.title2.bold())
        }
    }

    @ViewBuilder
    private var destinationWikipedia: some View {
        if wikiLoading {
            HStack { Spacer(); ProgressView(); Spacer() }
                .frame(height: 80)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        } else if let summary = wikiSummary {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("About", systemImage: "book.fill").font(.headline)
                    Spacer()
                    Text("Wikipedia").font(.caption2).foregroundStyle(.tertiary)
                }
                if let description = summary.description, !description.isEmpty {
                    Text(verbatim: description)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(appState.accent)
                }
                Text(verbatim: summary.extract)
                    .font(.subheadline).lineSpacing(3)
                if let pageURL = summary.pageURL {
                    Link(destination: pageURL) {
                        Label("Read on Wikipedia", systemImage: "arrow.up.right")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
            .padding()
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            .accessibilityIdentifier("featuredDestination.wikipedia")
        }
    }

    private func loadWikipedia() async {
        wikiSummary = nil
        wikiLoading = false
        guard let request = FeaturedDestinationWikiPolicy.request(
            enabled: appState.wikiInfoEnabled,
            title: destination.name,
            countryISO2: destination.countryISO2) else { return }
        wikiLoading = true
        // A park name must remain the article query. Passing its country here would deliberately
        // replace the title with the localized country name for country-detail screens.
        let result = await WikipediaService.summary(forTitle: request.title)
        guard !Task.isCancelled else { return }
        wikiSummary = result
        wikiLoading = false
    }

    private func loadDestinationPhotos() async {
        photosLoading = true
        let destinationID = destination.id
        let rings = FeaturedDestinationBoundaryStore.rings(for: destinationID).map { ring in
            ring.map { GeoCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
        }
        let ids = await Task.detached(priority: .utility) {
            FeaturedDestinationPhotoLoader.assetIDs(rings: rings)
        }.value
        guard !Task.isCancelled else { return }
        destinationPhotoIDs = ids
        photosLoading = false
        if ids.isEmpty { selectedSection = .info }
    }

    private var countryLabel: String {
        let country = locale.localizedString(forRegionCode: destination.countryISO2)
            ?? GazetteerService.shared.countryName(forISO2: destination.countryISO2)
            ?? destination.countryISO2
        return "\(countryFlag(destination.countryISO2)) \(country)"
    }

    private var coordinateLabel: String {
        String(format: "%.4f, %.4f", destination.latitude, destination.longitude)
    }

    private var websiteLabel: String {
        switch destination.websiteKind {
        case "official": String(localized: "Open official website")
        case "unesco": String(localized: "Open UNESCO profile")
        default: String(localized: "Open reference page")
        }
    }

    private func areaLabel(_ area: Double) -> String {
        let formatted = area.formatted(.number.precision(.fractionLength(area < 10 ? 1 : 0)))
        return String(localized: "Area: \(formatted) km²")
    }
}

/// A gallery owns only the matching IDs. Keeping a second full-library dictionary and filtered
/// array alive after this lookup competes with both the Atlas and the detail map's working sets.
/// Release reproducible memory only; never rewrite the metadata file, exclusions, or travel rows.
nonisolated enum FeaturedDestinationPhotoLoader {
    static func assetIDs(rings: [[GeoCoordinate]]) -> [String] {
        guard !rings.isEmpty else { return [] }
        return Log.measure("parks.detailPhotos") {
            let ids = FeaturedDestinationPhotoProjection.assetIDs(
                points: PhotoMetadataStore.sharedViewableSpots().map(DestinationPhotoPoint.init),
                rings: rings)
            if AtlasPhotoSourceMemoryPolicy.shouldReleaseDecodedSource(
                assetCount: PhotoMetadataStore.fastEstimatedAssetCount) {
                PhotoMetadataStore.releaseMemoryCaches()
            }
            Log.atlas.debug("Park gallery lookup completed: \(ids.count, privacy: .public) photo(s)")
            return ids
        }
    }
}

#endif
