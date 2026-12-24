import SwiftUI

struct TVMemoriesView: View {
    @Environment(MarkController.self) private var marks
    @Environment(TVReadModel.self) private var library
    @Environment(TVPhotoLibrary.self) private var media
    @State private var mode = "today"
    @State private var month = Calendar.current.component(.month, from: .now)
    @State private var day = Calendar.current.component(.day, from: .now)
    @State private var pairs: [PhotoPair] = []
    @State private var pairLimit = 30
    private var dayCount: Int {
        let date = Calendar.current.date(from: DateComponents(year: 2000, month: month, day: 1)) ?? .now
        return Calendar.current.range(of: .day, in: .month, for: date)?.count ?? 28
    }
    private struct MemoryDay: Identifiable {
        let id: Date
        let places: [PlaceMark]
        let photos: [TVPhoto]
    }
    private var memories: [MemoryDay] {
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: .now)
        func matches(_ date: Date) -> Bool {
            let components = calendar.dateComponents([.year, .month, .day], from: date)
            return (components.year ?? currentYear) < currentYear && components.month == month && components.day == day
        }
        let photos = Dictionary(grouping: media.photos.filter { $0.date.map(matches) == true },
                                by: { calendar.startOfDay(for: $0.date!) })
        var places: [Date: [PlaceMark]] = [:]
        for mark in marks.marks where mark.status != .next {
            for date in Set((mark.presenceDays + [mark.startDate].compactMap { $0 }).filter(matches).map { calendar.startOfDay(for: $0) }) {
                places[date, default: []].append(mark)
            }
        }
        let lived = MemoryPlaceFilter.livedLocationKeys(in: marks.marks)
        let statuses = places.mapValues {
            library.excludeLivedMemories ? MemoryPlaceFilter.statusesAfterExcludingLived($0, livedLocationKeys: lived) : Set($0.map(\.status))
        }
        let dates = MemoryPlaceFilter.includedDayKeys(photoDays: Set(photos.keys), placeStatuses: statuses,
                                                      excludeLived: library.excludeLivedMemories)
        return dates.sorted(by: >).map { date in
            let rows = places[date] ?? []
            return MemoryDay(id: date, places: library.excludeLivedMemories
                ? MemoryPlaceFilter.placesExcludingLived(rows, livedLocationKeys: lived) : rows,
                photos: photos[date] ?? [])
        }
    }
    var body: some View {
        TVPage(title: "Memories") {
            Picker("Memories", selection: $mode) {
                Text("On This Day").tag("today")
                Text("Rewind").tag("rewind")
                Text("Then & Now").tag("then")
                Text("Almost There").tag("almost")
            }.pickerStyle(.segmented)
            switch mode {
            case "almost":
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(library.achievementItems.filter { !$0.isUnlocked && $0.progress > 0 }
                        .sorted { $0.fraction > $1.fraction }) { achievement in
                        NavigationLink { TVAchievementDetailView(achievement: achievement) } label: {
                            TVTile(title: achievement.title, subtitle: achievement.detail, icon: achievement.icon,
                                   value: "\(achievement.progress) / \(achievement.target)")
                        }.buttonStyle(.card)
                    }
                }
            case "rewind": TVRewindView()
            case "then":
                if pairs.isEmpty {
                    TVEmptyState(title: "Then & Now", message: "Photos taken near the same spot at least two years apart appear here.", icon: "photo.on.rectangle.angled")
                }
                ForEach(pairs) { pair in
                    NavigationLink { TVPhotoPairView(pair: pair) } label: {
                        HStack(spacing: 26) {
                            TVPhotoImage(assetID: pair.thenID).frame(width: 380, height: 240).clipped()
                            TVPhotoImage(assetID: pair.nowID).frame(width: 380, height: 240).clipped()
                            VStack(alignment: .leading, spacing: 22) {
                                Text(verbatim: pair.placeName).font(.title2.weight(.bold))
                                Text(verbatim: tvDateRange(pair.thenDate, pair.nowDate)).font(.title3)
                            }.padding(24)
                        }.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
                    }.buttonStyle(.card)
                }
                if pairs.count == pairLimit { Button("Show more") { pairLimit += 30 } }
            default:
                HStack(spacing: 30) {
                    Picker("Month", selection: $month) {
                        ForEach(1...12, id: \.self) { month in
                            Text(verbatim: Calendar.current.monthSymbols[month - 1]).tag(month)
                        }
                    }
                    Picker("Day", selection: $day) {
                        ForEach(1...dayCount, id: \.self) { Text(verbatim: $0.formatted()).tag($0) }
                    }
                    Button("Today") { month = Calendar.current.component(.month, from: .now); day = Calendar.current.component(.day, from: .now) }
                }
                if memories.isEmpty {
                    TVEmptyState(title: "No memories today", message: "Explore Rewind to revisit your travel history.", icon: "clock.arrow.circlepath")
                }
                ForEach(memories) { memory in
                    VStack(alignment: .leading, spacing: 26) {
                        Text(memory.id, format: .dateTime.month().day().year()).font(.largeTitle.weight(.bold))
                        if !memory.photos.isEmpty {
                            NavigationLink { TVPhotosView(start: memory.id, end: memory.id) } label: {
                                HStack(spacing: 20) {
                                    ForEach(memory.photos.prefix(3)) { photo in
                                        TVPhotoImage(assetID: photo.id).frame(height: 280).clipped()
                                    }
                                }
                            }.buttonStyle(.card).accessibilityLabel("Photos")
                        }
                        LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                            ForEach(memory.places) { mark in
                                NavigationLink { TVPlaceDetailView(mark: mark) } label: {
                                    TVTile(title: mark.localizedName, subtitle: mark.kind.title, icon: "calendar", color: .purple)
                                }.buttonStyle(.card)
                            }
                        }
                    }.focusSection()
                }
            }
        }
        .onChange(of: month) { day = min(day, dayCount) }
        .task(id: "\(media.revision)|\(pairLimit)") {
            let spots = media.records.map { (id: $0.id, meta: $0.meta) }, limit = pairLimit
            let result = await Task.detached(priority: .utility) { ThenAndNow.build(spots: spots, limit: limit) }.value
            guard !Task.isCancelled else { return }
            pairs = result
        }
    }
}

private struct TVPhotoPairView: View {
    @Environment(TVPhotoLibrary.self) private var media
    let pair: PhotoPair
    @State private var selection: String?
    private var photos: [TVPhoto] { media.photos.filter { $0.id == pair.thenID || $0.id == pair.nowID }.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) } }
    var body: some View {
        TVPage(title: "Then & Now", subtitle: pair.placeName) {
            HStack(spacing: 32) {
                ForEach(photos) { photo in
                    Button { selection = photo.id } label: {
                        VStack(spacing: 20) {
                            TVPhotoImage(assetID: photo.id, fullSize: true).frame(height: 600)
                            if let date = photo.date { Text(date, format: .dateTime.year().month().day()) }
                        }
                    }.buttonStyle(.card)
                }
            }
        }.fullScreenCover(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            TVPhotoViewer(photos: photos, initialID: selection ?? "")
        }
    }
}

private struct TVRewindView: View {
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @State private var year: Int?
    @State private var years: [Int] = []
    @State private var timeline = RewindTimeline(events: [])
    @State private var step = 0
    @State private var playing = false
    var body: some View {
        VStack(spacing: 30) {
            if !years.isEmpty || year != nil {
               Picker("Year", selection: $year) {
                  Text("All time").tag(nil as Int?)
                  ForEach(years, id: \.self) { value in
                     Text(verbatim: String(value)).tag(Optional(value))
              }
               }
               .pickerStyle(.menu)
               .accessibilityIdentifier("rewind.year")
            }
            let visible = Array(timeline.events.prefix(step + 1))
            WorldMapCanvas(visited: Set(visible.map(\.iso)), visitedColor: appState.accent, labelMode: .names)
                .frame(height: 440)
            if let current = visible.last {
                Text(verbatim: current.name).font(.largeTitle.weight(.bold))
                Text(current.date, format: .dateTime.month().day().year()).font(.title2)
                Text("\(Set(visible.map(\.iso)).count) countries").font(.title3)
                HStack(spacing: 30) {
                    Button("Previous") { playing = false; step = max(0, step - 1) }
                    Button { playing.toggle(); if step >= timeline.events.count - 1 { step = 0 } } label: {
                        Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill")
                    }
                    Button("Next") { playing = false; step = min(timeline.events.count - 1, step + 1) }
                    Button("Reset") { playing = false; step = 0 }
                    NavigationLink { TVCountryView(iso2: current.iso) } label: { Label("Country details", systemImage: "globe") }
                }
                ProgressView(value: Double(step + 1), total: Double(timeline.events.count)).tint(appState.accent)
            } else { TVEmptyState() }
        }
        .task(id: marks.revision) {
            years = RewindTimeline.years(marks.marks)
            timeline = RewindTimeline.build(marks, year: year)
            step = min(step, max(0, timeline.events.count - 1))
        }
        .onChange(of: year) { _, value in
            playing = false
            step = 0
            timeline = RewindTimeline.build(marks, year: value)
        }
        .onPlayPauseCommand { playing.toggle() }
        .task(id: playing) {
            guard playing else { return }
            while step < timeline.events.count - 1 {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                step += 1
            }
            playing = false
        }
    }
}
