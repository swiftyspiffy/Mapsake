import SwiftUI
import MapKit
import Charts
import OSLog

struct MovementDashboardView: View {
    let data: MovementDashboardData
    let preferences: MovementDashboardPreferences
    let accent: Color
    let status: String
    let lastObservation: Date?
    let activity: MovementMode?
    let loading: Bool
    let captureAvailable: Bool
    let recording: Bool
    var recordingPaused: Bool = false
    let displayName: (MovementLeg) -> String
    let onRecording: () -> Void
    let onCustomize: () -> Void
    let onTimeline: () -> Void
    let onMap: () -> Void
    let onInsights: () -> Void
    var summary: MovementDashboardDay? = nil
    var periodTitle: String = String(localized: "Today")
    var periodCaption: String? = nil
    var scopeDays: Int = 1
    private var currentSummary: MovementDashboardDay { summary ?? data.today }
    // A multi-day total cannot be compared to the user's daily target.
    private var showsGoal: Bool { preferences.showsGoal && scopeDays == 1 }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                header
                if captureAvailable { MovementPauseControls() }
                hero
                if loading { ProgressView("Reading saved history").frame(maxWidth: .infinity) }
                ForEach(preferences.sections.filter { !preferences.hiddenSections.contains($0) }) { section in
                    sectionView(section)
                }
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").accessibilityHidden(true)
                    Text("Only recorded observations. Gaps and excluded periods stay out of your totals.")
                }.font(.caption).foregroundStyle(.secondary)
            }
            .padding(20).frame(maxWidth: 960).frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .accessibilityIdentifier("movement.dashboard")
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text(periodTitle).font(.title.bold())
                Text(periodCaption ?? Date.now.formatted(.dateTime.weekday(.wide).month().day()))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onCustomize) {
                Image(systemName: "slider.horizontal.3").font(.headline)
                    .frame(width: 44, height: 44)
                    .background(Theme.surface, in: Circle())
                    .overlay(Circle().stroke(Theme.hairline))
            }.buttonStyle(.plain).accessibilityLabel("Customize dashboard")
                .accessibilityIdentifier("movement.customize")
        }
    }

    private var hero: some View {
        VStack(spacing: 20) {
            HStack(spacing: 7) {
                Circle().fill(recording ? accent : Color.secondary).frame(width: 7, height: 7)
                Text(status).font(.subheadline.weight(.medium))
                if let activity { Image(systemName: activity.icon).accessibilityLabel(activity.title) }
                Spacer()
                if captureAvailable {
                    Button(action: onRecording) {
                        Image(systemName: recording ? "pause.fill" : "play.fill")
                            .frame(width: 44, height: 44).background(accent.opacity(0.12), in: Circle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(recording ? String(localized: "Turn off recording") : recordingPaused ? String(localized: "Resume now") : String(localized: "Enable recording"))
                        .accessibilityIdentifier("movement.enable")
                }
            }
            if preferences.compactHero || typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    metricValue
                    if showsGoal { ProgressView(value: progress).tint(accent) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ZStack {
                    Circle().stroke(accent.opacity(0.12), lineWidth: 15)
                    Circle().trim(from: 0, to: showsGoal ? progress : 1)
                        .stroke(accent.gradient, style: StrokeStyle(lineWidth: 15, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: progress)
                    metricValue.padding(28)
                }.frame(width: 244, height: 244).padding(.vertical, 4)
            }
            if let date = lastObservation {
                HStack {
                    Image(systemName: "location.fill").foregroundStyle(accent)
                    Text("Last observation")
                    Text(date, style: .time)
                }.font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Your next recorded movement will appear here.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 28).fill(Theme.surface)
                .overlay(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 28)
                        .fill(LinearGradient(colors: [accent.opacity(0.14), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
        }
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(accent.opacity(0.16)))
    }

    private var metricValue: some View {
        VStack(spacing: 5) {
            Text(preferences.metric.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            Text(valueText).font(.system(size: 43, weight: .bold, design: .rounded))
                .monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                .accessibilityIdentifier("movement.dashboard.primaryValue")
            if preferences.metric == .steps && currentSummary.steps == nil {
                Text("No step data yet").font(.caption).foregroundStyle(.secondary)
            } else if showsGoal {
                Text("Target: \(formatted(preferences.goal))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }.multilineTextAlignment(.center).accessibilityElement(children: .combine)
    }

    private var valueText: String {
        preferences.metric.value(currentSummary).map(formatted) ?? "–"
    }
    private var progress: Double {
        guard let value = preferences.metric.value(currentSummary) else { return 0 }
        return min(1, max(0, value / preferences.goal))
    }
    private func formatted(_ value: Double) -> String {
        switch preferences.metric {
        case .steps: Int(value).formatted()
        case .activeTime: Duration.seconds(value * 60).formatted(.time(pattern: .hourMinute))
        case .distance: Measurement(value: value, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
        }
    }

    @ViewBuilder private func sectionView(_ section: MovementDashboardSection) -> some View {
        switch section {
        case .metrics: metrics
        case .week: week
        case .route: route
        case .stops: stops
        case .transport: transport
        }
    }
    private var metrics: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145))], spacing: 12) {
            metricCard("Observed distance", value: Measurement(value: currentSummary.meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)), icon: "point.topleft.down.to.point.bottomright.curvepath")
            metricCard("Active time", value: Duration.seconds(currentSummary.activeSeconds).formatted(.time(pattern: .hourMinute)), icon: "figure.walk")
            metricCard("Recorded steps", value: currentSummary.steps?.formatted() ?? "–", icon: "shoeprints.fill")
            metricCard("Meaningful stops", value: currentSummary.stops.formatted(), icon: "mappin.and.ellipse")
        }
    }
    private func metricCard(_ title: LocalizedStringKey, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: icon).font(.headline).foregroundStyle(accent)
            Text(value).font(.title2.bold()).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20))
            .accessibilityElement(children: .combine)
    }
    private var week: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeading("Last seven days", action: onInsights)
            Chart(data.days) { day in
                BarMark(x: .value(String(localized: "Day"), day.date, unit: .day),
                        y: .value(preferences.metric.title, preferences.metric.value(day) ?? 0))
                    .foregroundStyle(accent.opacity(Calendar.current.isDateInToday(day.date) ? 1 : 0.42))
                    .cornerRadius(5)
            }.frame(height: 140)
                .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
            Text("Active time counts observed walking, running, and cycling. Steps are shown only when recorded.")
                .font(.caption).foregroundStyle(.secondary)
        }.dashboardCard()
    }
    private var route: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeading("Recent route", action: onMap)
            if let leg = data.recentRoute {
                Map {
                    MapPolyline(coordinates: leg.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                        .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    if let point = leg.points.last {
                        Annotation(leg.mode.title, coordinate: CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)) {
                            Image(systemName: leg.mode.icon).font(.caption.bold()).padding(9)
                                .background(Theme.surface, in: Circle()).overlay(Circle().stroke(accent, lineWidth: 2))
                        }
                    }
                }.mapStyle(.standard(elevation: .flat)).frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 16)).allowsHitTesting(false)
                    .accessibilityIdentifier("movement.dashboard.route")
                Label(leg.mode.title, systemImage: leg.mode.icon).font(.subheadline)
            } else {
                emptyCard("Your recorded routes will appear here.", icon: "map")
            }
        }.dashboardCard()
    }
    private var stops: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeading("Recent stops", action: onTimeline)
            if data.recentStops.isEmpty { emptyCard("Meaningful stops will appear here.", icon: "mappin.and.ellipse") }
            ForEach(data.recentStops) { stop in
                HStack(spacing: 12) {
                    Image(systemName: "mappin.circle.fill").font(.title2).foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayName(stop)).font(.subheadline.weight(.semibold))
                        Text(stop.start, style: .time).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(Duration.seconds(stop.seconds).formatted(.time(pattern: .hourMinute))).font(.caption.monospacedDigit())
                }
            }
        }.dashboardCard()
    }
    private var transport: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeading("Transport", action: onInsights)
            let modes = MovementMode.allCases.filter { (currentSummary.transportMeters[$0] ?? 0) > 0 }
            if modes.isEmpty { emptyCard("Your observed transport will appear here.", icon: "figure.walk") }
            ForEach(modes) { mode in
                HStack {
                    Label(mode.title, systemImage: mode.icon)
                    Spacer()
                    Text(Measurement(value: currentSummary.transportMeters[mode] ?? 0, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }.dashboardCard()
    }
    private func sectionHeading(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.headline).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption.bold()).foregroundStyle(accent)
            }
        }.buttonStyle(.plain)
    }
    private func emptyCard(_ message: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(accent.opacity(0.7))
            Text(message).font(.subheadline).foregroundStyle(.secondary)
        }.padding(.vertical, 12)
    }
}

private extension View {
    func dashboardCard() -> some View {
        padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.hairline))
    }
}

struct MovementDashboardCustomization: View {
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @AppStorage(MovementDashboardPreferences.defaultsKey) private var data = MovementDashboardPreferences.defaultData
    private var preferences: MovementDashboardPreferences { .decode(data) }
    private let colors = ["", "00B8D9FF", "22C55EFF", "F59E0BFF", "F97316FF", "EF476FFF", "A855F7FF", "3B82F6FF"]
    @ViewBuilder var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }
    private var content: some View {
            Form {
                Section("Progress") {
                    Picker("Main metric", selection: binding(\.metric)) {
                        ForEach(MovementDashboardMetric.allCases) { Text($0.title).tag($0) }
                    }.accessibilityIdentifier("movement.customize.metric")
                    Toggle("Show daily target", isOn: binding(\.showsGoal))
                    if preferences.showsGoal {
                        switch preferences.metric {
                        case .steps:
                            Stepper("Step target: \(preferences.stepsGoal.formatted())", value: binding(\.stepsGoal), in: 500...100_000, step: 500)
                        case .activeTime:
                            Stepper("Active minutes: \(preferences.activeMinutesGoal.formatted())", value: binding(\.activeMinutesGoal), in: 5...600, step: 5)
                        case .distance:
                            Stepper(value: binding(\.distanceGoalMeters), in: 500...100_000, step: 500) {
                                LabeledContent("Distance target", value: Measurement(value: Double(preferences.distanceGoalMeters), unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)))
                            }
                        }
                    }
                    Toggle("Compact progress card", isOn: binding(\.compactHero))
                }
                Section("Appearance") {
                    Picker("Appearance", selection: binding(\.appearance)) {
                        Text("Use app appearance").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))], spacing: 12) {
                        ForEach(colors, id: \.self) { hex in
                            Button { change { $0.colorHex = hex } } label: {
                                Circle().fill(hex.isEmpty ? appState.accent : Color(hexRGBA: hex) ?? appState.accent)
                                    .frame(width: 34, height: 34)
                                    .overlay { if preferences.colorHex == hex { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white).padding(3).background(.black.opacity(0.7), in: Circle()) } }
                                    .padding(4).overlay(Circle().stroke(Theme.hairline))
                            }.buttonStyle(.plain).accessibilityLabel(colorName(hex))
                                .accessibilityAddTraits(preferences.colorHex == hex ? .isSelected : [])
                                .accessibilityIdentifier("movement.customize.color.\(hex.isEmpty ? "app" : hex)")
                        }
                    }
                    ColorPicker("Custom accent", selection: Binding(get: {
                        Color(hexRGBA: preferences.colorHex) ?? appState.accent
                    }, set: { color in change { $0.colorHex = color.hexRGBA } }), supportsOpacity: false)
                    Button("Use Mapsake accent") { change { $0.colorHex = "" } }
                }
                Section {
                    ForEach(preferences.sections) { section in
                        Toggle(section.title, isOn: Binding(get: { !preferences.hiddenSections.contains(section) }, set: { enabled in
                            change { if enabled { $0.hiddenSections.remove(section) } else { $0.hiddenSections.insert(section) } }
                        }))
                    }.onMove { source, destination in change { $0.sections.move(fromOffsets: source, toOffset: destination) } }
                } header: { Text("Dashboard cards") } footer: { Text("Choose which cards to show. Use Edit to change their order.") }
                Section {
                    Button("Reset dashboard appearance") {
                        data = MovementDashboardPreferences.defaultData
                        Log.movement.info("Reset Movement dashboard appearance")
                    }
                    Text("These choices change this device's dashboard. They never enable recording or change saved history.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.navigationTitle("Customize dashboard")
                .toolbar {
                    if !embedded { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
                    ToolbarItem(placement: .primaryAction) { EditButton() }
                }
        .accessibilityIdentifier("movement.customization")
    }
    private func binding<T>(_ key: WritableKeyPath<MovementDashboardPreferences, T>) -> Binding<T> {
        Binding(get: { preferences[keyPath: key] }, set: { value in change { $0[keyPath: key] = value } })
    }
    private func change(_ edit: (inout MovementDashboardPreferences) -> Void) {
        var value = preferences; edit(&value)
        guard value.valid, let encoded = try? JSONEncoder().encode(value) else { return }
        data = encoded
        Log.movement.info("Changed Movement dashboard appearance")
    }
    private func colorName(_ hex: String) -> String {
        switch hex {
        case "": String(localized: "Mapsake accent")
        case "00B8D9FF": String(localized: "Ocean")
        case "22C55EFF": String(localized: "Green")
        case "F59E0BFF": String(localized: "Amber")
        case "F97316FF": String(localized: "Orange")
        case "EF476FFF": String(localized: "Pink")
        case "A855F7FF": String(localized: "Purple")
        default: String(localized: "Blue")
        }
    }
}
