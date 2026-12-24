import SwiftUI
import SwiftData
import MapKit
import Charts
import UniformTypeIdentifiers
import OSLog

private enum MovementPage: String, CaseIterable, Identifiable {
    case overview, timeline, map, insights
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .timeline: String(localized: "Timeline")
        case .map: String(localized: "Map")
        case .insights: String(localized: "Insights")
        }
    }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .timeline: "list.bullet"
        case .map: "map"
        case .insights: "chart.bar.xaxis"
        }
    }
}

struct MovementView: View {
    var readOnly = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @State private var repository = MovementRepository.shared
    @State private var recorder = MovementRecorder.shared
    @State private var snapshot = MovementSnapshot()
    @State private var legs: [MovementLeg] = []
    @State private var selected = MovementPage.overview
    @State private var showMoreFilters = false
    @State private var explore = MovementExploreProjection()
    @State private var loadedAt = Date.now
    @State private var loadedWindow: DateInterval?
    @State private var loadedRevision: UInt = 0
    @State private var appliedPeriod = 0
    @State private var filtering = false
    @State private var configuredOpening = false
    @State private var snapshotLoaded = false
    @State private var showCustomization = false
    @AppStorage(MovementDashboardPreferences.defaultsKey) private var dashboardAppearance = MovementDashboardPreferences.defaultData
    @State private var period = 0
    @State private var start = Calendar.current.startOfDay(for: .now)
    @State private var end = Date.now
    @State private var mode: MovementMode?
    @State private var weekday = 0
    @State private var hour = -1
    @State private var monthDay = 0
    @State private var zone = 0
    @State private var placeQuery = ""
    @State private var stopNames: [String: String] = [:]
    @State private var selectedHour: Int?
    @State private var selectedMonthDay: Int?
    @State private var showSettings = false
    @State private var enableAfterSettings = false
    @State private var showSetup = false
    @State private var selectedLeg: MovementLeg?
    @State private var error: String?
    @State private var loading = false
    @State private var reloadGeneration: UInt = 0
    @State private var density = false
    @State private var playback = 1.0
    @State private var reviewingVisits = false
    @AppStorage(MovementFeature.defaultsKey) private var movementEnabled = MovementFeature.defaultEnabled
    @State private var visitReview: [MovementVisitReviewItem] = []
    @State private var selectedVisits: Set<String> = []
    private var captureAvailable: Bool { movementEnabled && !readOnly && recorder.canCapture }
    private var filtered: [MovementLeg] { explore.legs }
    private var selectionEnd: Date {
        period == 3 ? (Calendar.current.date(byAdding: .day, value: 1,
            to: Calendar.current.startOfDay(for: end)) ?? end) : loadedAt
    }
    private var scopeKey: String {
        "\(loadedRevision):\(period):\(start.timeIntervalSince1970):\(selectionEnd.timeIntervalSince1970):\(mode?.rawValue ?? "all"):\(weekday):\(hour):\(monthDay):\(zone):\(placeQuery):\(loading)"
    }
    private var periodTitle: String { periodTitle(for: appliedPeriod) }
    private func periodTitle(for value: Int) -> String {
        switch value {
        case 0: String(localized: "Today")
        case 1: String(localized: "This week")
        case 2: String(localized: "Last 30 days")
        default: String(localized: "Custom")
        }
    }
    private var scopeDays: Int {
        max(1, (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: explore.start),
            to: Calendar.current.startOfDay(for: explore.end.addingTimeInterval(-0.001))).day ?? 0) + 1)
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                exploreBar
                if selected == .overview { dashboardView } else if selected == .map { mapView } else { historyList }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { pageBar }
            .navigationTitle("Movement")
            #if !os(tvOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if !os(tvOS)
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Movement settings").accessibilityIdentifier("movement.settings").disabled(loading || !snapshotLoaded)
                }
                #endif
            }
            .task(id: "\(start.timeIntervalSince1970):\(end.timeIntervalSince1970):\(repository.revision)") {
                await reload()
                guard !Task.isCancelled else { return }
                if snapshotLoaded && !configuredOpening {
                    configuredOpening = true
                    if captureAvailable && !recorder.enabled { showSettings = true }
                }
            }
            .task(id: scopeKey) { await applySelection() }
            .onChange(of: recorder.enabled) { _, enabled in if enabled { selected = .overview } }
            .onChange(of: start) { _, value in if end < value { end = value } }
            .onChange(of: movementEnabled) { _, enabled in
                if !enabled { showSettings = false; showSetup = false; showCustomization = false; dismiss() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cloudKitImportDidComplete)) { _ in Task { await reload() } }
            .onChange(of: period) { _, p in
                end = .now
                start = p == 1 ? (Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now)
                    : (Calendar.current.date(byAdding: .day, value: p == 0 ? 0 : -29,
                                             to: Calendar.current.startOfDay(for: .now)) ?? .now)
            }
            #if !os(tvOS)
            .sheet(isPresented: $showSettings, onDismiss: {
                if enableAfterSettings { enableAfterSettings = false; showSetup = true }
            }) { settings }
            .sheet(isPresented: $showSetup) { setup }
            .sheet(isPresented: $showCustomization) { MovementDashboardCustomization().environment(appState) }
            .sheet(isPresented: $showMoreFilters) {
                NavigationStack {
                    Form { additionalFilters }
                        .navigationTitle("More filters")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showMoreFilters = false }
                        } }
                }.presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
            }
            .sheet(item: $selectedLeg) { leg in MovementLegEditor(leg: leg, name: displayName(leg), mergeRange: mergeRange(leg), timeZone: timeZone(offset: leg.offset)) }
            .sheet(isPresented: $reviewingVisits) { visitsReview }
            #endif
            .alert("Movement needs attention", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
        .accessibilityIdentifier("movement.view")
        .tint(dashboardAccent)
        .preferredColorScheme(dashboardPreferences.appearance == "light" ? .light : dashboardPreferences.appearance == "dark" ? .dark : nil)
    }
    private var dashboardPreferences: MovementDashboardPreferences { .decode(dashboardAppearance) }
    private var dashboardAccent: Color { Color(hexRGBA: dashboardPreferences.colorHex) ?? appState.accent }
    private var dashboardView: some View {
        MovementDashboardView(data: explore.dashboard, preferences: dashboardPreferences, accent: dashboardAccent,
            status: captureAvailable ? recorder.status : String(localized: "Saved history"),
            lastObservation: recorder.lastObservation ?? legs.map(\.end).max(),
            activity: captureAvailable && recorder.enabled && !recorder.isPaused && recorder.lastObservation.map({ Date.now.timeIntervalSince($0) < 300 }) == true ? recorder.latestMode : nil,
            loading: loading || filtering, captureAvailable: captureAvailable && snapshotLoaded, recording: captureAvailable && recorder.enabled && !recorder.isPaused,
            recordingPaused: captureAvailable && recorder.isPaused, displayName: displayName, onRecording: {
                if recorder.isPaused { recorder.resumeNow() }
                else if recorder.enabled { recorder.setEnabled(false) } else { showSetup = true }
            }, onCustomize: { showCustomization = true }, onTimeline: { selected = .timeline },
            onMap: { selected = .map }, onInsights: { selected = .insights },
            summary: explore.summary, periodTitle: periodTitle,
            periodCaption: PlacesDateRange.string(explore.start, explore.end.addingTimeInterval(-0.001)),
            scopeDays: scopeDays)
            .refreshable {
                do { if recorder.enabled { try recorder.flush() }; await reload() }
                catch { self.error = String(localized: "Movement needs attention") }
            }
    }
    private var historyList: some View {
        List {
            statusSection
            if loading { ProgressView() }
            if filtered.isEmpty && !loading {
                ContentUnavailableView("Your movement history", systemImage: "figure.walk",
                    description: Text("Enable recording on your iPhone or Watch. Your routes and meaningful stops will appear here."))
                    .listRowBackground(Color.clear)
            } else if selected == .timeline {
                Section("Timeline") {
                    ForEach(filtered.reversed()) { leg in
                        Button {
                            if !readOnly { selectedLeg = leg }
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: leg.gap ? "ellipsis" : leg.mode.icon).frame(width: 24).foregroundStyle(leg.gap ? Color.secondary : Color.accentColor)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(leg.gap ? String(localized: "Gap in recording") : displayName(leg)).font(.headline)
                                    Text(dateText(leg.start, offset: leg.offset, includeDate: true) + " · " + dateText(leg.end, offset: leg.offset, includeDate: false)).font(.caption).foregroundStyle(.secondary)
                                    HStack {
                                        if !leg.gap {
                                            Text(duration(leg.seconds))
                                            if leg.mode != .stationary { Text(distance(leg.meters)) }
                                        }
                                        if leg.corrected { Text("Corrected") }
                                        if leg.excluded { Text("Excluded from insights") }
                                        if leg.compacted { Text("Compacted") }
                                    }.font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                    }
                }
            } else { insights }
        }.frame(maxWidth: 900).frame(maxWidth: .infinity)
    }
    private var statusSection: some View {
        Section {
            if let error = repository.error { Text(error).foregroundStyle(.orange) }
            HStack {
                Label(captureAvailable ? recorder.status : String(localized: "Synced history"), systemImage: "location.circle")
                Spacer()
                if captureAvailable {
                    Button(recorder.enabled ? String(localized: "Turn off recording") : String(localized: "Enable recording")) {
                        if recorder.enabled { recorder.setEnabled(false) } else { showSetup = true }
                    }.accessibilityIdentifier("movement.enable")
                }
            }
            if captureAvailable { MovementPauseControls() }
            if let date = recorder.lastObservation, captureAvailable {
                LabeledContent("Last observation", value: date.formatted(date: .abbreviated, time: .shortened))
            }
            Text("Gaps are shown explicitly. Transport labels are estimates unless you correct them.")
                .font(.caption).foregroundStyle(.secondary)
            if !readOnly, filtered.contains(where: \.isStop) {
                Button("Review Atlas visits") {
                    visitReview = filtered.filter(\.isStop).compactMap { leg in
                        let names = repository.atlasPlaces(for: leg).map(\.name)
                        return names.isEmpty ? nil : MovementVisitReviewItem(leg: leg, places: names)
                    }
                    selectedVisits = Set(visitReview.map(\.id)); reviewingVisits = true
                }.accessibilityIdentifier("movement.reviewVisits")
            }
        }
    }
    private var exploreBar: some View {
        VStack(spacing: 8) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 8) {
                    HStack(spacing: 12) { periodControl; moreFiltersButton }
                    transportControl
                }
            } else {
                HStack(alignment: .center, spacing: 12) {
                    periodControl; transportControl; moreFiltersButton
                }
            }
            if period == 3 {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    DatePicker("From", selection: $start, displayedComponents: .date)
                    DatePicker("Through", selection: $end, in: start..., displayedComponents: .date)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(maxWidth: 960).frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var periodControl: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !dynamicTypeSize.isAccessibilitySize {
                Text("Period").font(.caption).foregroundStyle(.secondary)
            }
            Menu {
                Picker("Period", selection: $period) {
                    Text("Today").tag(0); Text("This week").tag(1)
                    Text("Last 30 days").tag(2); Text("Custom").tag(3)
                }
            } label: {
                HStack(spacing: 4) {
                    if dynamicTypeSize.isAccessibilitySize { Image(systemName: "calendar") }
                    Text(periodTitle(for: period)).lineLimit(2)
                    Image(systemName: "chevron.down").font(.caption2)
                }.font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Period").accessibilityValue(periodTitle(for: period))
            .accessibilityIdentifier("movement.period")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var transportControl: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !dynamicTypeSize.isAccessibilitySize {
                Text("Transport").font(.caption).foregroundStyle(.secondary)
            }
            Menu {
                Picker("Transport", selection: $mode) {
                    Text("All transport").tag(Optional<MovementMode>.none)
                    ForEach(MovementMode.allCases) { Text($0.title).tag(Optional($0)) }
                }
            } label: {
                HStack(spacing: 4) {
                    if dynamicTypeSize.isAccessibilitySize { Image(systemName: mode?.icon ?? "tram.fill") }
                    Text(mode?.title ?? String(localized: "All transport")).lineLimit(2)
                    Image(systemName: "chevron.down").font(.caption2)
                }.font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Transport").accessibilityValue(mode?.title ?? String(localized: "All transport"))
            .accessibilityIdentifier("movement.transport")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var moreFiltersButton: some View {
        Button { showMoreFilters = true } label: {
            VStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease")
                if !dynamicTypeSize.isAccessibilitySize {
                    Text("More filters").font(.caption).multilineTextAlignment(.center)
                }
            }.frame(minWidth: 54, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("More filters")
            .accessibilityIdentifier("movement.moreFilters")
    }

    @ViewBuilder private var additionalFilters: some View {
        Section("Explore") {
                Picker("Weekday", selection: $weekday) {
                    Text("Every weekday").tag(0)
                    ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                }
                Picker("Hour", selection: $hour) {
                    Text("Every hour").tag(-1)
                    ForEach(0..<24, id: \.self) { Text(verbatim: String(format: "%02d:00", $0)).tag($0) }
                }
                Picker("Day of month", selection: $monthDay) {
                    Text("Every day").tag(0)
                    ForEach(1...31, id: \.self) { Text($0.formatted()).tag($0) }
                }
                Picker("Time zone", selection: $zone) { Text("Recorded local time").tag(0); Text("Current time zone").tag(1); Text("UTC").tag(2) }
                HStack {
                    TextField("Filter places", text: $placeQuery).autocorrectionDisabled()
                    if !placeQuery.isEmpty {
                        Button {
                            placeQuery = ""
                            Log.movement.debug("Cleared Movement place filter")
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless).accessibilityLabel("Clear search")
                        .accessibilityIdentifier("movement.clearPlaceFilter")
                    }
                }
        }
    }

    private var pageBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                    ForEach(MovementPage.allCases) { pageButton($0) }
                }
            } else {
                HStack(alignment: .top, spacing: 4) {
                    ForEach(MovementPage.allCases) { pageButton($0) }
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 6)
        .frame(maxWidth: 960).frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 0.5) }
    }

    private func pageButton(_ page: MovementPage) -> some View {
        Button { selected = page } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    Text(page.title).font(.caption).multilineTextAlignment(.center)
                        .lineLimit(1).minimumScaleFactor(0.8)
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: page.icon).font(.title3)
                        Text(page.title).font(.caption).multilineTextAlignment(.center)
                    }
                }
            }
            .foregroundStyle(selected == page ? dashboardAccent : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == page ? .isSelected : [])
        .accessibilityIdentifier("movement.tab.\(page.rawValue)")
    }

    private func dateText(_ date: Date, offset: Int, includeDate: Bool) -> String {
        date.formatted(Date.FormatStyle(date: includeDate ? .abbreviated : .omitted, time: .shortened, timeZone: timeZone(offset: offset)))
    }
    private func timeZone(offset: Int) -> TimeZone {
        zone == 0 ? TimeZone(secondsFromGMT: offset) ?? .gmt : zone == 1 ? .current : .gmt
    }
    private var insights: some View {
        let observed = filtered.filter { !$0.gap && !$0.excluded }
        let moving = observed.filter { $0.mode != .stationary }
        let buckets = MovementAnalytics.buckets(moving, component: .hour, zone: zone)
        let weekdays = MovementAnalytics.buckets(moving, component: .weekday, zone: zone)
        let monthDays = MovementAnalytics.buckets(moving, component: .day, zone: zone)
        return Group {
            Section("Insights") {
                LabeledContent("Observed distance", value: distance(moving.reduce(0) { $0 + $1.meters }))
                LabeledContent("Moving time", value: duration(moving.reduce(0) { $0 + $1.seconds }))
                LabeledContent("Stopped time", value: duration(observed.filter { $0.mode == .stationary }.reduce(0) { $0 + $1.seconds }))
                LabeledContent("Meaningful stops", value: explore.summary.stops.formatted())
                if observed.contains(where: { $0.steps != nil }) { LabeledContent("Recorded steps", value: observed.reduce(0) { $0 + ($1.steps ?? 0) }.formatted()) }
                if moving.reduce(0, { $0 + $1.seconds }) > 0 {
                    LabeledContent("Average observed speed", value: Measurement(value: moving.reduce(0) { $0 + $1.meters } / moving.reduce(0) { $0 + $1.seconds }, unit: UnitSpeed.metersPerSecond).formatted())
                }
                LabeledContent("Supported ascent", value: distance(moving.reduce(0) { $0 + $1.ascent }))
                Text("Distance excludes gaps and stationary drift. Sparse routes and compacted history contain estimates. Steps are shown only when supplied by this device.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Time of day") {
                Chart(0..<24, id: \.self) { h in
                    BarMark(x: .value(String(localized: "Hour"), h), y: .value(String(localized: "Moving time"), (buckets[h] ?? 0) / 60))
                        .foregroundStyle(hour == h ? Color.orange : Color.accentColor)
                }.frame(height: 180)
                    .chartXSelection(value: $selectedHour)
                    .onChange(of: selectedHour) { _, value in if let value { hour = min(23, max(0, value)) } }
                Text("Use the hour, weekday, and day-of-month filters to explore patterns.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Weekday") {
                Chart(1...7, id: \.self) { day in
                    BarMark(x: .value(String(localized: "Weekday"), Calendar.current.shortWeekdaySymbols[day - 1]),
                            y: .value(String(localized: "Moving time"), (weekdays[day] ?? 0) / 60))
                }.frame(height: 150)
            }
            Section("Day of month") {
                Chart(1...31, id: \.self) { day in
                    BarMark(x: .value(String(localized: "Day of month"), day), y: .value(String(localized: "Moving time"), (monthDays[day] ?? 0) / 60))
                }.frame(height: 150).chartXSelection(value: $selectedMonthDay)
                    .onChange(of: selectedMonthDay) { _, value in if let value { monthDay = min(31, max(1, value)) } }
            }
            Section("Recurring places") {
                ForEach(Array(Dictionary(grouping: observed.filter(\.isStop), by: { displayName($0) }).keys.sorted()), id: \.self) { name in
                    LabeledContent(name, value: observed.filter { $0.isStop && displayName($0) == name }.count.formatted())
                }
            }
            Section("Transport") {
                ForEach(MovementMode.allCases.filter { m in moving.contains { $0.mode == m } }) { m in
                    LabeledContent(m.title, value: distance(moving.filter { $0.mode == m }.reduce(0) { $0 + $1.meters }))
                }
            }
        }
    }
    private var mapView: some View {
        let visible = filtered.filter { !$0.gap && !$0.excluded }
        let lower = visible.map(\.start).min() ?? .now
        let upper = visible.map(\.end).max() ?? lower
        let cutoff = lower.addingTimeInterval(upper.timeIntervalSince(lower) * playback)
        let shown = visible.filter { $0.start <= cutoff }.map { leg in
            var part = leg; part.points = leg.points.filter { $0.date <= cutoff }; return part
        }
        return GeometryReader { geometry in
            VStack(spacing: 0) {
                Map {
                    ForEach(shown.prefix(200)) { leg in
                        if leg.isStop, let p = leg.points.first {
                            Annotation(displayName(leg), coordinate: CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude)) {
                                Image(systemName: "mappin.circle.fill").foregroundStyle(.orange)
                            }
                        } else if !density {
                            MapPolyline(coordinates: mapPoints(leg, budget: max(2, 12_000 / max(1, shown.count))))
                                .stroke(.tint, lineWidth: 3)
                        }
                    }
                    if density {
                        ForEach(densityPoints(shown), id: \.id) { item in
                            MapCircle(center: item.coordinate, radius: 100).foregroundStyle(.orange.opacity(item.opacity))
                        }
                    }
                }.accessibilityIdentifier("movement.map")
                    .accessibilityHint("Only observed sections are connected. Filters apply to every view.")
                Group {
                    if geometry.size.height < 320 || dynamicTypeSize.isAccessibilitySize {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 24) {
                                Toggle("Visit density", isOn: $density).fixedSize()
                                #if !os(tvOS)
                                playbackControls
                                #endif
                            }
                            VStack {
                                Toggle("Visit density", isOn: $density)
                                #if !os(tvOS)
                                playbackControls
                                #endif
                            }
                        }
                        .font(.subheadline).frame(minHeight: 44)
                        .padding(.horizontal, 16).padding(.vertical, 4)
                    } else {
                        VStack {
                            Toggle("Visit density", isOn: $density)
                            #if !os(tvOS)
                            playbackControls
                            #endif
                            Text("Only observed sections are connected. Filters apply to every view.").font(.caption).foregroundStyle(.secondary)
                        }.padding()
                    }
                }.background(.regularMaterial)
            }
        }
    }
    #if !os(tvOS)
    private var playbackControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text("Playback").fixedSize(horizontal: true, vertical: false)
                Slider(value: $playback, in: 0.01...1).frame(minWidth: 120)
            }
            VStack(alignment: .leading) {
                Text("Playback")
                Slider(value: $playback, in: 0.01...1).accessibilityLabel("Playback")
            }
        }
    }
    #endif
    private func mapPoints(_ leg: MovementLeg, budget: Int) -> [CLLocationCoordinate2D] {
        let stride = max(1, Int(ceil(Double(leg.points.count) / Double(budget))))
        return leg.points.enumerated().filter { $0.offset % stride == 0 || $0.offset == leg.points.count - 1 }.map { CLLocationCoordinate2D(latitude: $0.element.latitude, longitude: $0.element.longitude) }
    }
    private struct DensityPoint { var id: String; var coordinate: CLLocationCoordinate2D; var opacity: Double }
    private func densityPoints(_ legs: [MovementLeg]) -> [DensityPoint] {
        var counts: [String: (MovementSample, Int)] = [:]
        for leg in legs { for p in leg.points {
            let key = "\(Int(p.latitude * 1000)):\(Int(p.longitude * 1000))"
            counts[key] = (p, (counts[key]?.1 ?? 0) + 1)
        } }
        return counts.sorted { $0.value.1 > $1.value.1 }.prefix(500).map {
            DensityPoint(id: $0.key, coordinate: CLLocationCoordinate2D(latitude: $0.value.0.latitude, longitude: $0.value.0.longitude), opacity: min(0.8, 0.15 + log(Double($0.value.1)) / 10))
        }
    }
    private func displayName(_ leg: MovementLeg) -> String {
        explore.names[leg.id] ?? originalDisplayName(leg)
    }
    private func originalDisplayName(_ leg: MovementLeg) -> String {
        if let name = leg.name, !name.isEmpty { return name }
        if leg.isStop, let point = leg.points.first {
            if let place = snapshot.places.first(where: {
                MovementEngine.distance(point, MovementSample(date: point.date, latitude: $0.latitude, longitude: $0.longitude, accuracy: 0)) <= $0.radius
            }) { return place.name }
        }
        return stopNames[leg.id] ?? leg.mode.title
    }
    private func mergeRange(_ leg: MovementLeg) -> DateInterval? {
        guard let index = legs.firstIndex(where: { $0.start <= leg.start && $0.end >= leg.end && $0.deviceID == leg.deviceID }) else { return nil }
        let previous = index > 0 && !legs[index - 1].gap && legs[index - 1].end == legs[index].start ? legs[index - 1].start : leg.start
        let next = index + 1 < legs.count && !legs[index + 1].gap && legs[index + 1].start == legs[index].end ? legs[index + 1].end : leg.end
        return previous < leg.start || next > leg.end ? DateInterval(start: previous, end: next) : nil
    }
    private func distance(_ meters: Double) -> String { Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)) }
    private func duration(_ seconds: Double) -> String { Duration.seconds(seconds).formatted(.time(pattern: .hourMinute)) }
    private func reload() async {
        reloadGeneration &+= 1
        let generation = reloadGeneration
        loading = true
        defer { if generation == reloadGeneration { loading = false } }
        let container = context.container
        let now = Date.now
        let lower = start
        let upper = period == 3 ? (Calendar.current.date(byAdding: .day, value: 1,
            to: Calendar.current.startOfDay(for: end)) ?? end) : now
        do {
            let work = Task.detached(priority: .userInitiated) {
                let (snapshot, legs) = try MovementRepository.projected(container, from: lower, to: upper)
                var names: [String: String] = [:]
                for leg in legs where leg.isStop {
                    if let p = leg.points.first, let city = GazetteerService.shared.nearestCity(lat: p.latitude, lon: p.longitude),
                       let lat = city.latitude, let lon = city.longitude,
                       MovementEngine.distance(p, MovementSample(date: p.date, latitude: lat, longitude: lon, accuracy: 0)) <= 5000 {
                        names[leg.id] = city.name
                    }
                }
                return (snapshot, legs.filter { $0.end >= lower && $0.start <= upper }, names)
            }
            let result = try await withTaskCancellationHandler {
                try await work.value
            } onCancel: { work.cancel() }
            guard !Task.isCancelled, generation == reloadGeneration else { return }
            snapshot = result.0; legs = result.1; stopNames = result.2
            loadedAt = now; loadedWindow = DateInterval(start: lower, end: upper)
            loadedRevision &+= 1; snapshotLoaded = true
        } catch {
            guard !Task.isCancelled, generation == reloadGeneration else { return }
            Log.movement.error("Movement history read failed")
            self.error = String(localized: "Movement history could not be read. Your saved data has not been changed.")
        }
    }
    private func applySelection() async {
        guard snapshotLoaded, !loading else { return }
        guard let loadedWindow, start >= loadedWindow.start, selectionEnd <= loadedWindow.end else {
            filtering = false
            return // A failed or pending broader read must not replace the last complete selection.
        }
        let key = scopeKey
        let selectedPeriod = period
        let source = legs
        let filter = MovementTimeFilter(start: start, end: selectionEnd, weekday: weekday,
            hour: hour, monthDay: monthDay, zone: zone)
        let selectedMode = mode, query = placeQuery
        let names = Dictionary(source.map { ($0.id, originalDisplayName($0)) }, uniquingKeysWith: { first, _ in first })
        filtering = true
        defer { if key == scopeKey { filtering = false } }
        let work = Task.detached(priority: .userInitiated) {
            MovementExploreProjection.make(source, filter: filter, mode: selectedMode, query: query, names: names)
        }
        let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled, key == scopeKey else { return }
        explore = result; appliedPeriod = selectedPeriod
        Log.movement.info("Applied shared Movement filters to \(result.legs.count, privacy: .public) sections")
    }
    #if !os(tvOS)
    private var setup: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Remember where you go", systemImage: "figure.walk").font(.title2.bold())
                    Text("Movement records routes and meaningful stops, including in the background. Recording uses battery and storage. Balanced adjusts to movement, and you can pause at any time.")
                    Text("History and private place names follow your existing private iCloud sync. Routes are excluded from public maps, Friends, widgets, and AI access.")
                    Text("Automatic visits adds meaningful stops and return visits to Atlas. Those place records follow your existing sharing settings. You can turn this off below.")
                }
                Toggle("Add meaningful stops to Atlas", isOn: $snapshot.preferences.automaticVisits)
                Button("Enable recording") {
                    do {
                        snapshot.preferences.automaticVisitsSince = snapshot.preferences.automaticVisits ? .now : nil
                        try repository.save(snapshot.preferences, key: "preferences")
                        recorder.setEnabled(true); showSetup = false
                    } catch { self.error = String(localized: "Recording could not be enabled.") }
                }.accessibilityIdentifier("movement.confirmEnable")
            }.navigationTitle("Movement")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showSetup = false } } }
        }
    }
    private var visitsReview: some View {
        MovementVisitsReview(items: visitReview, selected: $selectedVisits) {
            let stops = visitReview.filter { selectedVisits.contains($0.id) }.map(\.leg)
            if let since = stops.map(\.start).min() { try repository.addQualifiedVisits(legs, enabledSince: since, selectedStops: stops) }
            reviewingVisits = false
        }
    }
    private var settings: some View { MovementSettings(snapshot: snapshot, readOnly: readOnly, onEnable: { enableAfterSettings = true; showSettings = false }).environment(appState) }
    #endif
}
