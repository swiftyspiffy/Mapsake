import SwiftUI
import MapKit
import SwiftData

struct TVPlaceBrowser: View {
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    var country: String? = nil
    var kind: PlaceKind? = nil
    var status: TravelStatus? = nil
    var year: Int? = nil
    var suppliedMarks: [PlaceMark]? = nil
    @State private var search = ""
    @State private var selectedKind = "all"
    @State private var selectedStatus = "all"
    @State private var selectedContinent = "all"
    @State private var pageSize = 120

    private var source: [PlaceMark] { suppliedMarks ?? marks.marks }
    private var filtered: [PlaceMark] {
        source.filter { mark in
            (country == nil || CanonicalPlaceResolver.effectiveCountryISO2(mark).map(normalizedISO2) == country)
            && (kind == nil || mark.kind == kind)
            && (status == nil || mark.status == status)
            && (selectedKind == "all" || mark.kindRaw == selectedKind)
            && (selectedStatus == "all" || mark.statusRaw == selectedStatus)
            && (selectedContinent == "all" || CanonicalPlaceResolver.effectiveCountryISO2(mark).map { appState.continentSet([$0]).contains(selectedContinent) } == true)
            && (year == nil || TVReadModel.overlaps(mark, year: year!))
            && (search.isEmpty || mark.localizedName.localizedStandardContains(search)
                || (mark.note?.localizedStandardContains(search) ?? false))
        }.sorted {
            let order = $0.localizedName.localizedStandardCompare($1.localizedName)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
    }
    var body: some View {
        let places = filtered
        TVPage(title: "Places", subtitle: country.map { PlaceNameLocalization.countryName(iso2: $0) }) {
            HStack(spacing: 24) {
                Picker("Type", selection: $selectedKind) {
                    Text("All").tag("all")
                    ForEach(PlaceKind.allCases) { Text(verbatim: $0.pluralTitle).tag($0.rawValue) }
                }
                Picker("Lens", selection: $selectedStatus) {
                    Text("All").tag("all")
                    ForEach(TravelStatus.allCases) { Text($0.localizedTitle).tag($0.rawValue) }
                }
                Picker("Continent", selection: $selectedContinent) {
                    Text("All").tag("all")
                    ForEach(GazetteerService.shared.continents()) { Text(verbatim: $0.localizedName).tag($0.rawID) }
                }
            }.focusSection()
            if places.isEmpty { TVEmptyState(title: "No places found", message: "Try a different search or filter.", icon: "magnifyingglass") }
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                ForEach(places.prefix(pageSize)) { mark in
                    NavigationLink { TVPlaceDetailView(mark: mark) } label: {
                        TVTile(title: mark.localizedName,
                               subtitle: [mark.kind.title, mark.status.title, tvDateRange(mark.startDate, mark.endDate)].filter { !$0.isEmpty }.joined(separator: " · "),
                               icon: mark.status.systemImage, color: appState.accent(for: mark.status))
                    }.buttonStyle(.card).accessibilityIdentifier("tv.place.\(mark.id)")
                }
            }
            if places.count > pageSize { Button("Show more") { pageSize += 120 } }
        }
        .searchable(text: $search, prompt: "Search places")
        .onChange(of: search) { pageSize = 120 }
    }
}

struct TVPlaceDetailView: View {
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    let mark: PlaceMark
    private var visits: [PlaceMark] {
        marks.marks.filter {
            CanonicalPlaceResolver.placeIdentity($0, includeDates: false)
                == CanonicalPlaceResolver.placeIdentity(mark, includeDates: false)
        }.sorted { ($0.startDate ?? .distantPast) > ($1.startDate ?? .distantPast) }
    }
    var body: some View {
        TVPage(title: "Place", subtitle: mark.localizedName) {
            TVGeographicMap(places: [GazetteerPlace(from: mark)], countries: Set([CanonicalPlaceResolver.effectiveCountryISO2(mark)].compactMap { $0 }))
                .frame(height: 440).clipShape(RoundedRectangle(cornerRadius: 30))
            HStack(spacing: 30) {
                Label(mark.status.localizedTitle, systemImage: mark.status.systemImage)
                    .foregroundStyle(appState.accent(for: mark.status))
                Text(verbatim: mark.kind.title)
                if mark.daysSpent > 0 { Text("\(mark.daysSpent) days") }
                if mark.photoCount > 0 { Text("\(mark.photoCount) photos") }
            }.font(.title2)
            if let note = mark.note, !note.isEmpty { Text(verbatim: note).font(.title3).fixedSize(horizontal: false, vertical: true) }
            TVSection(title: "Visits") {
                ForEach(visits) { visit in
                    HStack {
                        Text(visit.status.localizedTitle)
                        Spacer()
                        Text(verbatim: tvDateRange(visit.startDate, visit.endDate))
                    }.font(.title3).padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
            }
            HStack(spacing: 28) {
                if let code = CanonicalPlaceResolver.effectiveCountryISO2(mark) {
                    NavigationLink { TVCountryView(iso2: code) } label: { Label("Country", systemImage: "globe") }
                }
                NavigationLink { TVPhotosView(country: CanonicalPlaceResolver.effectiveCountryISO2(mark), start: mark.startDate, end: mark.endDate) } label: {
                    Label("Photos", systemImage: "photo.on.rectangle")
                }
            }
        }
    }
}

struct TVCountryView: View {
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    let iso2: String
    var showPersonalData = true
    var body: some View {
        let code = normalizedISO2(iso2)
        let facts = GazetteerService.shared.countryTravelFacts(iso2: code)
        TVPage(title: "Country", subtitle: "\(countryFlag(code)) \(PlaceNameLocalization.countryName(iso2: code))") {
            TVGeographicMap(places: GazetteerService.shared.country(iso2: code).map { [$0] } ?? [], countries: [code])
                .frame(height: 440).clipShape(RoundedRectangle(cornerRadius: 30))
            if showPersonalData { HStack(spacing: 28) {
                NavigationLink { TVPlaceBrowser(country: code) } label: { Label("Places", systemImage: "mappin.and.ellipse") }
                NavigationLink { TVStampsView(country: code) } label: { Label("Passport stamps", systemImage: "seal.fill") }
                NavigationLink { TVPhotosView(country: code) } label: { Label("Photos", systemImage: "photo.on.rectangle") }
            }
            }
            if let facts {
                TVSection(title: "Travel essentials") {
                    LazyVGrid(columns: TVDesign.columns, spacing: 28) {
                        fact("Capital", facts.capital, "building.columns")
                        fact("Population", facts.population?.formatted(), "person.3")
                        fact("Currency", facts.currencyCode, "banknote")
                        fact("Languages", facts.languageCodes.compactMap { Locale.current.localizedString(forLanguageCode: $0) }.joined(separator: ", "), "character.bubble")
                        fact("Calling code", facts.callingCode.map { $0.hasPrefix("+") ? $0 : "+\($0)" }, "phone")
                        fact("Internet domain", facts.internetDomain, "network")
                        fact("Driving side", facts.drivingSide.map { $0 == "left" ? String(localized: "Left") : String(localized: "Right") }, "car")
                        fact("Emergency numbers", emergencyText(facts.emergencyNumbers), "cross.case")
                        fact("Electricity", facts.voltages.map { "\($0) V" }.joined(separator: " / "), "bolt")
                        fact("Plug types", facts.plugTypes.map(\.rawValue).joined(separator: " · "), "powerplug")
                        fact("Airport", facts.capitalAirportIATA, "airplane")
                    }
                }
            }
            TVCountryReferenceView(iso2: code)
        }
    }
    private func emergencyText(_ values: [CountryEmergencyNumber]) -> String {
        values.prefix(5).map { item in
            let label: String
            switch item.use.lowercased() {
            case "police", "municipal police", "gendarmerie": label = String(localized: "Police")
            case "fire department", "firefighter", "wildfire": label = String(localized: "Fire")
            case "emergency medical services": label = String(localized: "Medical")
            default: label = String(localized: "General")
            }
            return "\(label) \(item.number)"
        }.joined(separator: " · ")
    }
    @ViewBuilder private func fact(_ title: String.LocalizationValue, _ value: String?, _ icon: String) -> some View {
        if let value, !value.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Label(String(localized: title), systemImage: icon).foregroundStyle(appState.accent)
                Text(verbatim: value).font(.title3).fixedSize(horizontal: false, vertical: true)
            }.padding(26).frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                .focusable().accessibilityElement(children: .combine)
        }
    }
}

struct TVGeographicMap: View {
    var places: [GazetteerPlace]
    var countries: Set<String> = []
    var route = false
    @State private var streetMap = false
    private var allPins: [MapPin] {
        places.compactMap { place in
            guard let lat = place.latitude, let lon = place.longitude else { return nil }
            return MapPin(id: place.id, coordinate: .init(latitude: lat, longitude: lon), name: place.localizedName)
        }
    }
    var body: some View {
        let all = allPins
        // Keep dense marker layers bounded while preserving the entire journey line and endpoints.
        let pins = all.count <= 100 ? all : (0..<100).map { all[$0 * (all.count - 1) / 99] }
        ZStack {
            if streetMap {
                Map(initialPosition: .automatic, interactionModes: []) {
                    ForEach(pins) { pin in Marker(pin.name, coordinate: pin.coordinate) }
                    if route, all.count > 1 { MapPolyline(coordinates: all.map(\.coordinate)).stroke(.orange, lineWidth: 5) }
                }.mapStyle(.standard(elevation: .realistic))
            } else {
                TVOfflineMap(pins: pins, countries: countries,
                    lines: route ? [.init(points: all.map(\.coordinate), color: .orange)] : [])
            }
        }
        .accessibilityLabel("Map")
        .overlay(alignment: .topTrailing) {
            Button(streetMap ? "Offline map" : "Street map") { streetMap.toggle() }.padding(20)
        }
        .overlay(alignment: .bottomTrailing) {
            if route { Text("Straight-line route").font(.caption).padding(12).background(.regularMaterial, in: Capsule()).padding(16) }
        }
    }
}

/// Uses the same bundled polygons and projection as the Atlas, including when map tiles are unavailable.
struct TVOfflineMap: View {
    struct Line {
        let points: [CLLocationCoordinate2D]
        let color: Color
    }
    var pins: [MapPin] = []
    var countries: Set<String> = []
    var lines: [Line] = []
    private var bounds: MapBounds {
        let points = pins.map(\.coordinate) + lines.flatMap(\.points)
        guard let first = points.first else { return MapBounds(minLat: -85, maxLat: 85, minLon: -180, maxLon: 180) }
        let minLat = points.map(\.latitude).min() ?? first.latitude
        let maxLat = points.map(\.latitude).max() ?? first.latitude
        let minLon = points.map(\.longitude).min() ?? first.longitude
        let maxLon = points.map(\.longitude).max() ?? first.longitude
        let latPadding = max(4, (maxLat - minLat) * 0.15)
        let lonPadding = max(7, (maxLon - minLon) * 0.15)
        return MapBounds(minLat: max(-90, minLat - latPadding), maxLat: min(90, maxLat + latPadding),
                         minLon: max(-180, minLon - lonPadding), maxLon: min(180, maxLon + lonPadding))
    }
    var body: some View {
        let b = bounds
        ZStack {
            WorldMapCanvas(visited: countries, land: Theme.text.opacity(0.16), visitedColor: .orange.opacity(0.4),
                background: Theme.surface, labelMode: .names, friendPins: pins, cropBounds: b)
            Canvas { context, size in
                let spanLon = max(1, b.maxLon - b.minLon), spanLat = max(1, b.maxLat - b.minLat)
                let scale = min(size.width / spanLon, size.height / spanLat)
                let x = (size.width - spanLon * scale) / 2, y = (size.height - spanLat * scale) / 2
                for line in lines {
                    var path = Path()
                    var previous: CLLocationCoordinate2D?
                    for point in line.points {
                        let pixel = CGPoint(x: x + (point.longitude - b.minLon) * scale, y: y + (b.maxLat - point.latitude) * scale)
                        if previous == nil || abs(point.longitude - previous!.longitude) > 180 { path.move(to: pixel) }
                        else { path.addLine(to: pixel) }
                        previous = point
                    }
                    context.stroke(path, with: .color(line.color), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
            }.allowsHitTesting(false)
        }.clipped()
    }
}

struct TVSearchView: View {
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @Environment(TVReadModel.self) private var library
    @Query private var stamps: [PassportStamp]
    @Query private var friends: [Friend]
    @State private var search = ""
    @State private var catalog: [GazetteerPlace] = []
    @State private var limit = 30
    var body: some View {
        TVPage(title: "Search") {
            TVSection(title: "Places") {
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(marks.marks.filter { search.isEmpty || $0.localizedName.localizedStandardContains(search)
                        || $0.note?.localizedStandardContains(search) == true }.prefix(limit)) { mark in
                        NavigationLink { TVPlaceDetailView(mark: mark) } label: { TVTile(title: mark.localizedName, subtitle: mark.kind.title) }.buttonStyle(.card)
                    }
                }
            }
            if !search.isEmpty {
                TVSection(title: "Journeys") {
                    LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                        ForEach(library.trips.filter { $0.title.localizedStandardContains(search)
                            || library.saved($0)?.notes.localizedStandardContains(search) == true }.prefix(limit)) { trip in
                            NavigationLink { TVTripDetailView(trip: trip) } label: { TVTripTile(trip: trip) }.buttonStyle(.card)
                        }
                    }
                }
                TVSection(title: "Friends") {
                    LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                        ForEach(friends.filter { $0.isIncoming && $0.sharedProfile != nil && $0.displayName.localizedStandardContains(search) }.prefix(limit)) { friend in
                            NavigationLink { TVFriendDetailView(friend: friend) } label: {
                                TVTile(title: friend.displayName, icon: "person.crop.circle")
                            }.buttonStyle(.card)
                        }
                    }
                }
                TVSection(title: "Passport stamps") {
                    LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                        ForEach(stamps.filter { stamp in
                            PlaceNameLocalization.countryName(iso2: stamp.countryISO2).localizedStandardContains(search)
                                || stamp.note?.localizedStandardContains(search) == true
                                || stamp.pointOfEntryName?.localizedStandardContains(search) == true
                        }.prefix(limit)) { stamp in
                            NavigationLink { TVStampDetailView(stamp: stamp) } label: {
                                TVTile(title: PlaceNameLocalization.countryName(iso2: stamp.countryISO2),
                                       subtitle: stamp.pointOfEntryName ?? "", icon: "seal")
                            }.buttonStyle(.card)
                        }
                    }
                }
                TVSection(title: "Achievements") {
                    LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                        ForEach(library.achievementItems.filter { $0.title.localizedStandardContains(search)
                            || $0.detail.localizedStandardContains(search) }.prefix(limit)) { item in
                            NavigationLink { TVAchievementDetailView(achievement: item) } label: {
                                TVTile(title: item.title, subtitle: item.detail, icon: item.icon)
                            }.buttonStyle(.card)
                        }
                    }
                }
                TVSection(title: "Explore the world") {
                    LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                        ForEach(catalog) { place in
                            if let code = place.countryISO2 ?? (place.kind == .country ? place.rawID : nil) {
                                NavigationLink { TVCatalogPlaceView(place: place, country: code) } label: { TVTile(title: place.localizedName, subtitle: place.subtitle) }.buttonStyle(.card)
                            }
                        }
                    }
                }
            }
            Button("Show more") { limit += 30 }
        }
        .searchable(text: $search, prompt: "Places, journeys, friends, stamps, achievements")
        .task(id: search) {
            limit = 30
            guard !search.isEmpty else { catalog = []; return }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard !Task.isCancelled else { return }
            catalog = GazetteerService.shared.search(search, limit: 60)
        }
    }
}

private struct TVCatalogPlaceView: View {
    let place: GazetteerPlace
    let country: String
    var body: some View {
        TVPage(title: "Place", subtitle: place.localizedName) {
            TVGeographicMap(places: [place], countries: [country]).frame(height: 500)
            Text(verbatim: place.subtitle).font(.title2)
            Text(verbatim: place.kind.title).font(.title3).foregroundStyle(.secondary)
            NavigationLink { TVCountryView(iso2: country) } label: { Label("Country details", systemImage: "globe") }
        }
    }
}
