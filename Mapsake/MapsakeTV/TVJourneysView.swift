import SwiftUI
import UIKit

struct TVJourneysView: View {
    @Environment(TVReadModel.self) private var library
    @Environment(MarkController.self) private var marks
    @State private var year = 0
    @State private var search = ""
    @State private var pageSize = 60
    private var years: [Int] {
        Set(library.trips.flatMap { trip -> [Int] in
            let start = Calendar.current.component(.year, from: trip.startDate)
            let end = Calendar.current.component(.year, from: trip.endDate)
            return abs(end - start) < 1_000 ? Array(min(start, end)...max(start, end)) : [start]
        }).sorted(by: >)
    }
    private var filtered: [CrossPlatformTripSummary] {
        library.trips.filter {
            (year == 0 || (Calendar.current.component(.year, from: $0.startDate) <= year
                && Calendar.current.component(.year, from: $0.endDate) >= year))
            && (search.isEmpty || $0.title.localizedStandardContains(search)
                || $0.stopNames.contains { $0.localizedStandardContains(search) }
                || library.saved($0)?.notes.localizedStandardContains(search) == true)
        }
    }
    var body: some View {
        TVPage(title: "Journeys") {
            HStack(spacing: 28) {
                Picker("Year", selection: $year) {
                    Text("All years").tag(0)
                    ForEach(years, id: \.self) { Text(verbatim: String($0)).tag($0) }
                }
                NavigationLink { TVNextView() } label: { Label("Next", systemImage: "sparkles") }
                NavigationLink { TripPlansView() } label: { Label("Next trips", systemImage: "calendar.badge.plus") }
                    .accessibilityIdentifier("tv.journeys.tripPlans")
            }
            if filtered.isEmpty {
                TVEmptyState(title: "No journeys yet", message: "Add dated places on your iPhone, iPad, or Mac. They will appear here through iCloud.", icon: "calendar")
            }
            let pending = library.savedTrips.values.filter { saved in
                saved.hiddenFromHistory != true && !library.trips.contains { $0.id == saved.id.uuidString }
                    && (search.isEmpty || saved.title.localizedStandardContains(search) || saved.notes.localizedStandardContains(search))
                    && (year == 0 || saved.startDate.map { Calendar.current.component(.year, from: $0) == year } == true)
            }.sorted { $0.updatedAt > $1.updatedAt }
            if !pending.isEmpty {
                TVSection(title: "Trips with unlinked places") {
                    Text("Your saved trip details are available, but their linked places are not on this device. Open the trip on iPhone, iPad or Mac to review its links.")
                        .font(.callout).foregroundStyle(.secondary)
                    LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                        ForEach(pending) { saved in
                            NavigationLink { TVPendingTripView(trip: saved) } label: {
                                TVTile(title: saved.title, subtitle: tvDateRange(saved.startDate, saved.endDate), icon: "bookmark")
                            }.buttonStyle(.card)
                        }
                    }
                }
            }
            LazyVGrid(columns: TVDesign.wideColumns, spacing: 32) {
                ForEach(filtered.prefix(pageSize)) { trip in
                    NavigationLink { TVTripDetailView(trip: trip) } label: { TVTripTile(trip: trip) }
                        .buttonStyle(.card).accessibilityIdentifier("tv.trip.\(trip.id)")
                }
            }
            if filtered.count > pageSize { Button("Show more") { pageSize += 60 } }
        }
        .searchable(text: $search, prompt: "Search trips")
        .onChange(of: search) { pageSize = 60 }
        .onChange(of: year) { pageSize = 60 }
    }
}

struct TVTripTile: View {
    @Environment(TVReadModel.self) private var library
    @Environment(TVPhotoLibrary.self) private var media
    @State private var coverAssetID: String?
    let trip: CrossPlatformTripSummary
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                LinearGradient(colors: [.indigo.opacity(0.7), .teal.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
                if let saved = library.saved(trip), saved.coverIsPresent != false,
                   let bytes = saved.coverImageData, let image = UIImage(data: bytes) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if let coverAssetID, media.authorized {
                    TVPhotoImage(assetID: coverAssetID)
                } else {
                    WorldMapCanvas(visited: Set(trip.countryISO2), visitedColor: .orange)
                        .padding(24)
                }
            }.frame(height: 220).clipped()
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: trip.title).font(.title2.weight(.bold)).lineLimit(2)
                Text(verbatim: tvDateRange(trip.startDate, trip.endDate)).foregroundStyle(.secondary).lineLimit(2)
                // A long multi-country journey must not produce a card taller than the screen.
                // The complete route remains available in the journey detail.
                Text(verbatim: trip.countryISO2.map(countryFlag).joined(separator: " "))
                    .font(.title2).lineLimit(1)
            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
            .clipShape(RoundedRectangle(cornerRadius: 28)).accessibilityElement(children: .combine)
            .task(id: "\(library.saved(trip)?.updatedAt.timeIntervalSince1970 ?? 0)|\(media.revision)") {
                coverAssetID = nil
                guard let saved = library.saved(trip), saved.coverIsPresent != false, saved.coverImageData == nil else { return }
                let identifier = await media.resolve(cloudID: saved.coverAssetCloudID)
                guard !Task.isCancelled else { return }
                coverAssetID = identifier
            }
    }
}

struct TVTripDetailView: View {
    @Environment(TVReadModel.self) private var library
    @Environment(MarkController.self) private var marks
    let trip: CrossPlatformTripSummary
    @State private var playing = false
    @State private var step = 0
    @State private var showAll = true
    private var stops: [PlaceMark] { library.stops(trip, marks: marks.marks) }
    var body: some View {
        TVPage(title: "Journey", subtitle: trip.title) {
            if let id = UUID(uuidString: trip.id) { TripPlanHistoryLink(tripID: id) }
            TVGeographicMap(places: (showAll ? stops : Array(stops.prefix(step + 1))).map(GazetteerPlace.init(from:)),
                            countries: Set(trip.countryISO2), route: true)
                .frame(height: 460).clipShape(RoundedRectangle(cornerRadius: 30))
                .id(showAll ? -1 : step)
            HStack(spacing: 28) {
                Text(verbatim: tvDateRange(trip.startDate, trip.endDate)).font(.title3)
                Spacer()
                Button("Previous") { playing = false; showAll = false; step = max(0, step - 1) }.disabled(stops.isEmpty)
                Button { showAll = false; playing.toggle(); if step >= stops.count - 1 { step = 0 } } label: {
                    Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill")
                }.disabled(stops.isEmpty)
                Button("Next") { playing = false; showAll = false; step = min(max(0, stops.count - 1), step + 1) }.disabled(stops.isEmpty)
                Button("Reset") { playing = false; showAll = true; step = 0 }
                NavigationLink { TVPhotosView(start: trip.startDate, end: trip.endDate) } label: {
                    Label("Photos", systemImage: "photo.on.rectangle")
                }
            }
            if let saved = library.saved(trip), !saved.notes.isEmpty {
                Text(verbatim: saved.notes).font(.title3).fixedSize(horizontal: false, vertical: true)
            }
            TVSection(title: "Stops") {
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                        NavigationLink { TVPlaceDetailView(mark: stop) } label: {
                            TVTile(title: stop.localizedName, subtitle: stop.kind.title,
                                   icon: "mappin.and.ellipse", value: String(index + 1))
                        }.buttonStyle(.card)
                    }
                }
            }
        }
        .onPlayPauseCommand { showAll = false; playing.toggle(); if step >= stops.count - 1 { step = 0 } }
        .task(id: playing) {
            guard playing else { return }
            while !Task.isCancelled, step < stops.count - 1 {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                step += 1
            }
            playing = false
        }
    }
}

struct TVNextView: View {
    @Environment(MarkController.self) private var marks
    private var countries: [String] {
        Set(marks.marks.filter { $0.status == .next }.compactMap { CanonicalPlaceResolver.effectiveCountryISO2($0) }).sorted {
            PlaceNameLocalization.countryName(iso2: $0) < PlaceNameLocalization.countryName(iso2: $1)
        }
    }
    var body: some View {
        TVPage(title: "Next") {
            NavigationLink { TVPlaceBrowser(status: .next) } label: {
                Label("All planned places", systemImage: "list.bullet")
            }
            if countries.isEmpty { TVEmptyState() }
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                ForEach(countries, id: \.self) { code in
                    NavigationLink { TVCountryView(iso2: code) } label: {
                        let start = marks.marks.filter { $0.status == .next && CanonicalPlaceResolver.effectiveCountryISO2($0) == code }.compactMap(\.startDate).min()
                        TVTile(title: "\(countryFlag(code)) \(PlaceNameLocalization.countryName(iso2: code))",
                               subtitle: start.map { date in
                                   let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now),
                                                                            to: Calendar.current.startOfDay(for: date)).day ?? 0
                                   return days >= 0 ? String(localized: "\(days) days to go") : date.formatted(date: .abbreviated, time: .omitted)
                               } ?? String(localized: "No date planned"),
                               icon: "sparkles", color: .blue)
                    }.buttonStyle(.card)
                }
            }
        }
    }
}

private struct TVPendingTripView: View {
    @Environment(MarkController.self) private var marks
    let trip: TVSavedTrip
    var body: some View {
        TVPage(title: "Journey", subtitle: trip.title) {
            Text(verbatim: tvDateRange(trip.startDate, trip.endDate)).font(.title2)
            Text(verbatim: trip.notes).font(.title3).fixedSize(horizontal: false, vertical: true)
            TVEmptyState(title: "Trips with unlinked places",
                         message: "Your saved trip details are available, but their linked places are not on this device. Open the trip on iPhone, iPad or Mac to review its links.", icon: "link")
            NavigationLink { TVPlaceBrowser(suppliedMarks: marks.marks.filter { trip.stopIDs.contains($0.id) }) } label: {
                Label("Stops", systemImage: "mappin.and.ellipse")
            }
        }
    }
}
