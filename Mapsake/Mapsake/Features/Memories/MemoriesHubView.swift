//
//  MemoriesHubView.swift
//  Mapsake
//
//  A single Profile entry point for reflective travel features, plus the read-only Travel Calendar
//  and Elevation & Speed projections introduced in 1.12.0.
//

import SwiftUI
import Charts

struct MemoriesHubView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(ConstellationModel.self) private var constellations
    @Environment(\.dismiss) private var dismiss
    @State private var showOnThisDay = false
    @State private var showConstellations = false
    @State private var showThenNow = false

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    NavigationLink {
                        TravelGamesView().environment(appState).environment(marks)
                    } label: {
                        hubLabel("Travel Games", "Play your journeys", "puzzlepiece.extension.fill")
                    }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("memories.travelGames")
                    hubButton("On This Day", "Past journeys on today’s date", "calendar") {
                        showOnThisDay = true
                    }
                    .accessibilityIdentifier("memories.onThisDay")
                    hubButton("Constellations", "See how your memories connect", "sparkles") {
                        showConstellations = true
                    }
                    .accessibilityIdentifier("memories.constellations")
                    hubButton("Then & Now", "Compare places years apart", "photo.on.rectangle.angled") {
                        showThenNow = true
                    }
                    .accessibilityIdentifier("memories.thenNow")
                    NavigationLink {
                        TravelCalendarView()
                            .environment(appState).environment(marks)
                    } label: {
                        hubLabel("Travel Calendar", "Countries and photo activity by day", "calendar.badge.clock")
                    }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("memories.travelCalendar")
                    NavigationLink {
                        ElevationSpeedMemoriesView()
                    } label: {
                        hubLabel("Elevation & Speed", "Explore motion in photo metadata", "chart.xyaxis.line")
                    }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("memories.elevationSpeed")
                }
                .padding()
            }
            .background(Theme.background)
            .navigationTitle("Memories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $showOnThisDay) {
                MemoriesView().environment(appState).environment(marks)
            }
            .sheet(isPresented: $showThenNow) {
                ThenAndNowView().environment(appState)
            }
            .fullScreenCover(isPresented: $showConstellations) {
                ConstellationSkyView().environment(constellations)
            }
        }
        .frameContext("memories.hub")
    }

    private func hubButton(
        _ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { hubLabel(title, detail, icon) }
            .buttonStyle(.pressable)
    }

    private func hubLabel(
        _ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ icon: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon)
                .font(.title2).foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 13))
            Text(title).font(.headline).foregroundStyle(.primary)
            Text(detail).font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading).lineLimit(3)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 156, alignment: .leading)
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .contentShape(Rectangle())
    }
}

private enum TravelCalendarMode: String, CaseIterable, Identifiable, Sendable {
    case countries, photos
    var id: String { rawValue }
    var title: LocalizedStringKey { self == .countries ? "Countries" : "Photo Count" }
}

private enum TravelCalendarPeriod: String, CaseIterable, Identifiable, Sendable {
    case day, week, month, year
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }
}

struct TravelCalendarView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @State private var mode: TravelCalendarMode = .countries
    @State private var period: TravelCalendarPeriod = .month
    @State private var selectedDate = Date.now
    @State private var showDatePicker = false
    @State private var countryDays: [Date: [String]] = [:]
    @State private var photoDays: [Date: Int] = [:]
    @State private var loading = true
    @State private var loadGeneration = 0

    private var calendar: Calendar { .current }
    private var visibleInterval: DateInterval {
        Self.interval(period: period, date: selectedDate, calendar: calendar)
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("Calendar data", selection: $mode) {
                ForEach(TravelCalendarMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: mode) { _, _ in reload() }
            Picker("Calendar period", selection: $period) {
                ForEach(TravelCalendarPeriod.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: period) { _, _ in reload() }
            dateNavigator
            if loading {
                Spacer(); ProgressView(); Spacer()
            } else if mode == .photos && photoDays.isEmpty {
                ContentUnavailableView(
                    "No photo activity in this period", systemImage: "photo.on.rectangle",
                    description: Text("Try another period, or use Countries to see manually logged travel without photos."))
                Spacer()
            } else if mode == .countries && countryDays.isEmpty {
                ContentUnavailableView(
                    "No logged travel in this period", systemImage: "calendar",
                    description: Text("Try another period to see your visited and lived countries."))
                Spacer()
            } else {
                ScrollView { calendarContent.padding(.bottom, 24) }
            }
        }
        .padding(.horizontal)
        .background(Theme.background)
        .navigationTitle("Travel Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: marks.revision) { reload() }
        .sheet(isPresented: $showDatePicker) {
            NavigationStack {
                DatePicker("Date", selection: $selectedDate, displayedComponents: .date)
                    .datePickerStyle(.graphical).padding()
                    .navigationTitle("Choose a date")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showDatePicker = false; reload() }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .frameContext("memories.calendar")
    }

    private var dateNavigator: some View {
        HStack {
            Button { move(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Previous period")
            Spacer()
            Button { showDatePicker = true } label: {
                Text(periodTitle).font(.headline).foregroundStyle(.primary)
            }
            Spacer()
            Button { move(1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Next period")
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder
    private var calendarContent: some View {
        if period == .year {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270))], spacing: 14) {
                ForEach(0..<12, id: \.self) { monthOffset in
                    if let month = calendar.date(
                        byAdding: .month, value: monthOffset, to: visibleInterval.start) {
                        TravelMonthGrid(
                            month: month, mode: mode,
                            countryDays: countryDays, photoDays: photoDays,
                            accent: appState.accent, calendar: calendar)
                    }
                }
            }
        } else if period == .month {
            TravelMonthGrid(
                month: visibleInterval.start, mode: mode,
                countryDays: countryDays, photoDays: photoDays,
                accent: appState.accent, calendar: calendar)
        } else {
            let days = Self.days(in: visibleInterval, calendar: calendar)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: period == .day ? 240 : 74))], spacing: 10) {
                ForEach(days, id: \.self) { day in
                    TravelCalendarDayCell(
                        day: day, mode: mode,
                        countries: countryDays[calendar.startOfDay(for: day)] ?? [],
                        photoCount: photoDays[calendar.startOfDay(for: day)] ?? 0,
                        maximumPhotoCount: max(1, photoDays.values.max() ?? 1),
                        accent: appState.accent, expanded: period == .day)
                }
            }
        }
    }

    private var periodTitle: String {
        switch period {
        case .day: selectedDate.formatted(date: .long, time: .omitted)
        case .week:
            String(localized: "Week of \(visibleInterval.start.formatted(date: .abbreviated, time: .omitted))")
        case .month: selectedDate.formatted(.dateTime.month(.wide).year())
        case .year: selectedDate.formatted(.dateTime.year())
        }
    }

    private func move(_ offset: Int) {
        let component: Calendar.Component
        switch period {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        }
        selectedDate = calendar.date(byAdding: component, value: offset, to: selectedDate) ?? selectedDate
        reload()
    }

    private func reload() {
        loadGeneration &+= 1
        let generation = loadGeneration
        let interval = visibleInterval
        let places = marks.marks.map(TravelCalendarPlaceInput.init)
        let requestedMode = mode
        loading = true
        Task {
            let result = await Task.detached(priority: .utility) {
                if requestedMode == .countries {
                    let countries = TravelCalendarProjection.countryDays(
                        places: places, interval: interval)
                    return (
                        Dictionary(uniqueKeysWithValues: countries.map { ($0.day, $0.countryISO2) }),
                        [Date: Int]())
                }
                let photos = PhotoMetadataStore.sharedViewableSpots().map(TravelMemoryPhoto.init)
                let counts = TravelCalendarProjection.photoCounts(photos: photos, interval: interval)
                return (
                    [Date: [String]](),
                    Dictionary(uniqueKeysWithValues: counts.map { ($0.day, $0.count) }))
            }.value
            guard !Task.isCancelled, generation == loadGeneration, requestedMode == mode else { return }
            if requestedMode == .countries { countryDays = result.0 }
            else { photoDays = result.1 }
            loading = false
        }
    }

    private static func interval(
        period: TravelCalendarPeriod, date: Date, calendar: Calendar
    ) -> DateInterval {
        let component: Calendar.Component
        switch period {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        }
        return calendar.dateInterval(of: component, for: date)
            ?? DateInterval(start: calendar.startOfDay(for: date), duration: 86_400)
    }

    static func days(in interval: DateInterval, calendar: Calendar) -> [Date] {
        var result: [Date] = []
        var date = calendar.startOfDay(for: interval.start)
        while date < interval.end, result.count < 366 {
            result.append(date)
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        return result
    }
}

private struct TravelMonthGrid: View {
    let month: Date
    let mode: TravelCalendarMode
    let countryDays: [Date: [String]]
    let photoDays: [Date: Int]
    let accent: Color
    let calendar: Calendar

    private var interval: DateInterval {
        calendar.dateInterval(of: .month, for: month)
            ?? DateInterval(start: month, duration: 2_592_000)
    }
    private var leading: Int {
        let weekday = calendar.component(.weekday, from: interval.start)
        return (weekday - calendar.firstWeekday + 7) % 7
    }
    private var days: [Date] { TravelCalendarView.days(in: interval, calendar: calendar) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(month.formatted(.dateTime.month(.wide).year())).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 5) {
                ForEach(0..<leading, id: \.self) { _ in Color.clear.frame(height: 52) }
                ForEach(days, id: \.self) { day in
                    TravelCalendarDayCell(
                        day: day, mode: mode,
                        countries: countryDays[calendar.startOfDay(for: day)] ?? [],
                        photoCount: photoDays[calendar.startOfDay(for: day)] ?? 0,
                        maximumPhotoCount: max(1, photoDays.values.max() ?? 1),
                        accent: accent, expanded: false)
                }
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct TravelCalendarDayCell: View {
    let day: Date
    let mode: TravelCalendarMode
    let countries: [String]
    let photoCount: Int
    let maximumPhotoCount: Int
    let accent: Color
    let expanded: Bool

    var body: some View {
        VStack(spacing: expanded ? 12 : 3) {
            Text(day.formatted(.dateTime.day()))
                .font(expanded ? .title.bold() : .caption2)
                .foregroundStyle(.secondary)
            if mode == .countries {
                if countries.isEmpty {
                    Text("·").foregroundStyle(.tertiary)
                } else {
                    Text(countries.map(countryFlag).joined())
                        .font(expanded ? .system(size: 42) : .system(size: countries.count > 1 ? 12 : 17))
                        .minimumScaleFactor(0.5).lineLimit(1)
                }
            } else {
                Text(photoCount == 0 ? "" : "\(photoCount)")
                    .font(expanded ? .title2.bold() : .caption2.bold())
                    .foregroundStyle(photoCount > 0 ? Color.white : Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: expanded ? 80 : 25)
                    .background(
                        photoCount > 0
                            ? accent.opacity(0.2 + 0.8 * Double(photoCount) / Double(maximumPhotoCount))
                            : Color.secondary.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .frame(maxWidth: .infinity, minHeight: expanded ? 220 : 52)
        .padding(expanded ? 18 : 2)
        .background(Color.secondary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(date: .long, time: .omitted))
        .accessibilityValue(mode == .countries
            ? countries.joined(separator: ", ")
            : String(localized: "\(photoCount) photos"))
    }
}

struct ElevationSpeedMemoriesView: View {
    @State private var period: MotionMemoryPeriod = .month
    @State private var selectedDate = Date.now
    @State private var series = MotionMemorySeries.empty
    @State private var loading = true
    @State private var loadGeneration = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Picker("Period", selection: $period) {
                    Text("Day").tag(MotionMemoryPeriod.day)
                    Text("Week").tag(MotionMemoryPeriod.week)
                    Text("Month").tag(MotionMemoryPeriod.month)
                    Text("Year").tag(MotionMemoryPeriod.year)
                }
                .pickerStyle(.segmented)
                .onChange(of: period) { _, _ in reload() }
                HStack {
                    Button { move(-1) } label: { Image(systemName: "chevron.left") }
                    Spacer()
                    Text(periodTitle).font(.headline)
                    Spacer()
                    Button { move(1) } label: { Image(systemName: "chevron.right") }
                }
                .buttonStyle(.bordered)
                if loading {
                    ProgressView().frame(height: 280)
                } else if series.isEmpty {
                    ContentUnavailableView(
                        "No elevation or speed data", systemImage: "chart.xyaxis.line",
                        description: Text("Photos only appear here when their metadata contains GPS elevation or speed."))
                        .frame(minHeight: 300)
                } else {
                    if !series.altitude.isEmpty {
                        motionChart(
                            title: String(localized: "Elevation"), icon: "mountain.2.fill",
                            points: series.altitude, multiplier: altitudeMultiplier,
                            unit: RecordSettings.measurementSystem == .metric ? "m" : "ft",
                            color: .indigo)
                    }
                    if !series.speed.isEmpty {
                        motionChart(
                            title: String(localized: "Speed"), icon: "speedometer",
                            points: series.speed, multiplier: speedMultiplier,
                            unit: RecordSettings.measurementSystem == .metric ? "km/h" : "mph",
                            color: .orange)
                    }
                    Text("Values come only from metadata already indexed on this device. A photo represents its nearby time window; additional photos improve the detail. Nothing is uploaded or added to your travel records.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .background(Theme.background)
        .navigationTitle("Elevation & Speed")
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
        .frameContext("memories.motion")
    }

    private func motionChart(
        title: String, icon: String, points: [MotionMemoryPoint],
        multiplier: Double, unit: String, color: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.headline)
            Chart(points) { point in
                AreaMark(
                    x: .value("Date", point.date),
                    yStart: .value("Minimum", point.minimum * multiplier),
                    yEnd: .value("Maximum", point.maximum * multiplier))
                    .foregroundStyle(color.opacity(0.12))
                LineMark(
                    x: .value("Date", point.date),
                    y: .value(title, point.value * multiplier))
                    .foregroundStyle(color.gradient)
                    .interpolationMethod(.catmullRom)
                PointMark(
                    x: .value("Date", point.date),
                    y: .value(title, point.value * multiplier))
                    .foregroundStyle(color)
            }
            .frame(height: 220)
            Text("\(points.count) intervals  •  \(unit)")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var altitudeMultiplier: Double {
        RecordSettings.measurementSystem == .metric ? 1 : 3.28084
    }
    private var speedMultiplier: Double {
        RecordSettings.measurementSystem == .metric ? 3.6 : 2.23694
    }

    private var periodTitle: String {
        guard let interval = series.interval else { return selectedDate.formatted(date: .abbreviated, time: .omitted) }
        switch period {
        case .day: return selectedDate.formatted(date: .long, time: .omitted)
        case .week: return String(localized: "Week of \(interval.start.formatted(date: .abbreviated, time: .omitted))")
        case .month: return selectedDate.formatted(.dateTime.month(.wide).year())
        case .year: return selectedDate.formatted(.dateTime.year())
        }
    }

    private func move(_ amount: Int) {
        let component: Calendar.Component
        switch period {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        }
        selectedDate = Calendar.current.date(
            byAdding: component, value: amount, to: selectedDate) ?? selectedDate
        reload()
    }

    private func reload() {
        loadGeneration &+= 1
        let generation = loadGeneration
        loading = true
        let currentPeriod = period
        let date = selectedDate
        Task {
            let result = await Task.detached(priority: .utility) {
                let photos = PhotoMetadataStore.sharedViewableSpots().map(TravelMemoryPhoto.init)
                return MotionMemoryProjection.series(
                    photos: photos, period: currentPeriod, containing: date)
            }.value
            guard !Task.isCancelled, generation == loadGeneration,
                  currentPeriod == period, date == selectedDate else { return }
            series = result
            loading = false
        }
    }
}
