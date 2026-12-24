import SwiftUI
import OSLog
import Combine

struct TravelMeetingPlannerView: View {
    @State private var cities: [TravelToolCity]
    @Environment(\.colorScheme) private var colorScheme
    @State private var date = Date()
    @State private var hours: [String: TravelMeetingPlanner.Availability] = [:]
    @State private var choosingCity = false
    @State private var editingCity: TravelToolCity?
    init(cities: [TravelToolCity]? = nil, date: Date = .now) {
        _cities = State(initialValue: Array((cities ?? TravelToolCity.initial()).prefix(12)))
        _date = State(initialValue: date)
    }
    private var interval: DateInterval { Calendar.current.dateInterval(of: .day, for: date)! }
    private var common: [DateInterval] {
        TravelMeetingPlanner.windows(TravelMeetingPlanner.slots(in: interval, zones: cities.map(\.timeZone),
            hours: cities.map { hours[$0.id] ?? .init() }), end: interval.end)
    }
    var body: some View {
        TravelToolPage(title: "Meeting Planner") {
            TravelToolCard {
                TravelToolDateControl(date: $date, includesTime: false)
                Text("Timeline uses your device's time zone. Each row shows the same moment in that city's local time.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Label("Available", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Label("Outside hours", systemImage: "moon.fill").foregroundStyle(.secondary)
                }.font(.caption)
            }
            if !cities.isEmpty {
                TravelToolCard {
                    Text("Shared availability").font(.headline)
                    .accessibilityIdentifier("tools.meeting.shared")
                    if common.isEmpty {
                        Text("No shared time window on this date. Adjust availability or try another day.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(common, id: \.start) { window in
                        Button { date = window.start } label: {
                            Label(TravelToolFormat.interval(window, zone: .current), systemImage: "checkmark.circle")
                        }.accessibilityIdentifier("tools.meeting.window")
                    }
                }
                ForEach(cities) { city in cityRow(city) }
            } else {
                Text("Add cities to find a time that works for everyone.").foregroundStyle(.secondary)
            }
            Button { choosingCity = true } label: { Label("Add city", systemImage: "plus.circle.fill") }
                .disabled(cities.count >= 12).accessibilityIdentifier("tools.meeting.addCity")
                #if os(tvOS)
                .frame(maxWidth: .infinity, alignment: .leading).focusSection()
                #endif
            Text("Up to 12 cities. Availability is shown in 15-minute steps; each city's hours can be adjusted.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .safeAreaInset(edge: TravelTimeScrubber.insetEdge) { TravelTimeScrubber(date: $date) }
        .travelCityPicker(isPresented: $choosingCity, selectedIDs: Set(cities.map(\.id))) {
            if cities.count < 12 { cities.append($0) }
            choosingCity = false
        }
        #if os(tvOS)
        .fullScreenCover(item: $editingCity, content: availabilityEditor)
        #else
        .sheet(item: $editingCity, content: availabilityEditor)
        #endif
        .onAppear { Log.feature("tools.meetingPlanner", "opened") }
    }
    private func availabilityEditor(_ city: TravelToolCity) -> some View {
        NavigationStack {
            TravelToolPage(title: "Availability") {
                Text(verbatim: city.name).font(.title2)
                HStack {
                    #if os(tvOS)
                    Text("Starts").frame(width: 140, alignment: .leading)
                    #endif
                    Picker("Starts", selection: hourBinding(city, start: true)) {
                        ForEach(0..<24, id: \.self) { Text(verbatim: String(format: "%02d:00", $0)).tag($0) }
                    }
                    .accessibilityLabel("Starts")
                    .accessibilityValue(String(format: "%02d:00", hourBinding(city, start: true).wrappedValue))
                    .accessibilityIdentifier("tools.meeting.availability.start")
                    #if os(tvOS)
                    Spacer()
                    #endif
                }
                HStack {
                    #if os(tvOS)
                    Text("Ends").frame(width: 140, alignment: .leading)
                    #endif
                    Picker("Ends", selection: hourBinding(city, start: false)) {
                        ForEach(0...24, id: \.self) { Text(verbatim: String(format: "%02d:00", $0)).tag($0) }
                    }
                    .accessibilityLabel("Ends")
                    .accessibilityValue(String(format: "%02d:00", hourBinding(city, start: false).wrappedValue))
                    .accessibilityIdentifier("tools.meeting.availability.end")
                    #if os(tvOS)
                    Spacer()
                    #endif
                }
                Text("Hours are local to this city. An end earlier than the start continues into the next day.")
                VStack(alignment: .leading, spacing: 24) {
                    Button("Done") { editingCity = nil }.accessibilityIdentifier("tools.meeting.availability.done")
                    Button(role: .destructive) {
                        cities.removeAll { $0.id == city.id }; editingCity = nil
                    } label: {
                        Text("Remove city")
                            #if os(tvOS)
                            .foregroundStyle(.white)
                            #endif
                    }.accessibilityIdentifier("tools.meeting.availability.remove")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                #if os(tvOS)
                .focusSection()
                #endif
            }
        }.preferredColorScheme(colorScheme)
    }
    private func cityRow(_ city: TravelToolCity) -> some View {
        let available = TravelMeetingPlanner.available(at: date, in: city.timeZone, hours: hours[city.id] ?? .init())
        return TravelToolCard {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: city.name).font(.headline)
                    Text(verbatim: TravelToolFormat.date(date, zone: city.timeZone, time: true)).monospacedDigit()
                    Label(available ? "Available" : "Outside hours", systemImage: available ? "checkmark.circle.fill" : "moon.fill")
                        .font(.caption).foregroundStyle(available ? Color.green : Color.secondary)
                }
                Spacer()
                Button { editingCity = city } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Edit availability for \(city.name)")
                    .accessibilityIdentifier("tools.meeting.editAvailability.\(city.id)")
            }
            MeetingAvailabilityBand(city: city, hours: hours[city.id] ?? .init(), interval: interval, date: $date)
            HStack {
                Text(verbatim: TravelToolFormat.time(interval.start, zone: .current))
                Spacer()
                Text(verbatim: TravelToolFormat.time(interval.start.addingTimeInterval(interval.duration / 2), zone: .current))
                Spacer()
                Text(verbatim: TravelToolFormat.time(interval.end, zone: .current))
            }.font(.caption).foregroundStyle(.secondary)
            NavigationLink("Time zone") {
                TravelToolPage(title: "Time zone") {
                    TravelToolCard(focusable: true) {
                        Text(verbatim: city.name).font(.title2.bold())
                        TravelTimeZoneDetails(zone: city.timeZone, date: date)
                    }
                }
            }
        }
    }
    private func hourBinding(_ city: TravelToolCity, start: Bool) -> Binding<Int> {
        Binding(get: { let value = hours[city.id] ?? .init(); return start ? value.startHour : value.endHour }, set: {
            var value = hours[city.id] ?? .init()
            if start { value.startHour = $0 } else { value.endHour = $0 }
            hours[city.id] = value
        })
    }
}

private struct MeetingAvailabilityBand: View {
    let city: TravelToolCity
    let hours: TravelMeetingPlanner.Availability
    let interval: DateInterval
    @Binding var date: Date
    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let slots = TravelMeetingPlanner.slots(in: interval, zones: [city.timeZone], hours: [hours])
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.secondary.opacity(0.18)))
                for window in TravelMeetingPlanner.windows(slots, end: interval.end) {
                    let x = window.start.timeIntervalSince(interval.start) / interval.duration * size.width
                    let width = window.duration / interval.duration * size.width
                    context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(.green.opacity(0.75)))
                }
                let x = date.timeIntervalSince(interval.start) / interval.duration * size.width
                context.fill(Path(CGRect(x: x - 2, y: 0, width: 4, height: size.height)), with: .color(.primary))
            }.clipShape(RoundedRectangle(cornerRadius: 10))
                #if !os(tvOS)
                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    let fraction = min(1, max(0, value.location.x / max(1, geometry.size.width)))
                    let offset = min(interval.duration - 1, (fraction * interval.duration / 900).rounded() * 900)
                    date = interval.start.addingTimeInterval(offset)
                })
                #endif
        }.frame(height: 44).accessibilityHidden(true)
    }
}

/// Kept outside scrolling content. TV uses discrete buttons, never a touch-only slider.
struct TravelTimeScrubber: View {
    // A bottom focus target can intercept Down before TV's city list scrolls.
    // Keeping time controls above the list leaves its downward path continuous.
    static var insetEdge: VerticalEdge {
        #if os(tvOS)
        .top
        #else
        .bottom
        #endif
    }
    @Binding var date: Date
    var onNow: (() -> Void)?
    var timeZone: TimeZone = .current
    var showsDaySlider = false
    @AppStorage("tools.timeControls.translucent") private var translucent = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var dayAnchor: Date?
    private var calendar: Calendar { var value = Calendar(identifier: .gregorian); value.timeZone = timeZone; return value }
    private var interval: DateInterval { calendar.dateInterval(of: .day, for: date)! }
    private var dayOffset: Int { calendar.dateComponents([.day], from: calendar.startOfDay(for: dayAnchor ?? date), to: calendar.startOfDay(for: date)).day ?? 0 }
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button { date = date.addingTimeInterval(-900) } label: {
                    Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                    .accessibilityLabel("15 minutes earlier").accessibilityIdentifier("tools.time.earlier")
                Spacer()
                Text(verbatim: TravelToolFormat.date(date, zone: timeZone, time: true))
                    .font(.callout.monospacedDigit()).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .accessibilityIdentifier("tools.time.selected")
                Spacer()
                Button { date = .now; onNow?() } label: {
                    Text("Now").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("tools.time.now")
                Button { date = date.addingTimeInterval(900) } label: {
                    Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                    .accessibilityLabel("15 minutes later").accessibilityIdentifier("tools.time.later")
                Menu {
                    Toggle("Translucent time controls", isOn: $translucent)
                } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Time controls")
            }
            #if !os(tvOS)
            Slider(value: Binding(get: { date.timeIntervalSince(interval.start) }, set: {
                date = interval.start.addingTimeInterval(min(interval.duration - 1, $0))
            }), in: 0...interval.duration, step: 900, onEditingChanged: { editing in if !editing { Log.feature("tools.timePreview", "changed") } })
                .accessibilityLabel("Preview time").accessibilityIdentifier("tools.time.slider")
            #endif
            if showsDaySlider {
                HStack {
                    Button { shiftDay(-1) } label: { Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Previous day").accessibilityIdentifier("tools.time.previousDay")
                    #if !os(tvOS)
                    Slider(value: Binding(get: { Double(dayOffset) }, set: { shiftDay(Int($0.rounded()) - dayOffset) }), in: -30...30, step: 1, onEditingChanged: { editing in if !editing { Log.feature("tools.dayPreview", "changed") } })
                        .accessibilityLabel("Preview day").accessibilityIdentifier("tools.time.daySlider")
                    #else
                    Text("Preview day")
                    #endif
                    Button { shiftDay(1) } label: { Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Next day").accessibilityIdentifier("tools.time.nextDay")
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        #if os(tvOS)
        .frame(maxWidth: 1400)
        .focusSection()
        #else
        .frame(maxWidth: 1100)
        #endif
        .frame(maxWidth: .infinity)
        .background(translucent && !reduceTransparency ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.regularMaterial))
        .onAppear { dayAnchor = date }
        .onChange(of: date) { _, _ in if abs(dayOffset) > 30 { dayAnchor = date } }
    }
    private func shiftDay(_ value: Int) {
        date = TravelToolDateNavigation.shiftDay(date, by: value, timeZone: timeZone)
    }
}

struct MultiCityClockToolView: View {
    @State private var cities = TravelToolCity.initial()
    @State private var date = Date()
    @State private var choosingCity = false
    @State private var live = true
    @AppStorage("tools.clock.showDial") private var showDial = false
    @AppStorage("tools.clock.namedDial") private var namedDial = true
    @AppStorage("tools.clock.showDetails") private var showDetails = false
    @State private var expanded: Set<String> = []
    @State private var removingCity: TravelToolCity?
    @State private var removeConfirmation = false
    var body: some View {
        TravelToolPage(title: "Multi-city Clock") {
            Toggle("Show clock dial", isOn: $showDial).accessibilityIdentifier("tools.clock.showDial")
            Toggle("Show city details", isOn: $showDetails).accessibilityIdentifier("tools.clock.showDetails")
            if showDial && !cities.isEmpty {
                Toggle("City names on dial", isOn: $namedDial).accessibilityIdentifier("tools.clock.namedDial")
                MultiCityClockDial(cities: Array(cities.prefix(8)), date: date, named: namedDial)
                    .frame(maxWidth: 520).frame(height: 360).frame(maxWidth: .infinity).padding(.vertical, 12)
                if cities.count > 8 { Text("The dial shows the first eight cities. All cities remain in the list.").font(.caption) }
            }
            ForEach(Array(cities.enumerated()), id: \.element.id) { index, city in
                TravelToolCard {
                    HStack {
                        Text(verbatim: namedDial ? city.name : "\(index + 1). \(city.name)").font(.title3.bold())
                        Spacer()
                        Button {
                            if !expanded.insert(city.id).inserted { expanded.remove(city.id) }
                        } label: { Image(systemName: expanded.contains(city.id) ? "chevron.up" : "chevron.down").frame(minWidth: 44, minHeight: 44) }
                            .accessibilityLabel("Toggle details for \(city.name)")
                            .accessibilityIdentifier("tools.clock.details.\(city.id)")
                        Menu {
                            Button("Remove city", role: .destructive) { removingCity = city; removeConfirmation = true }
                        } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                            .accessibilityLabel("City options for \(city.name)")
                            .accessibilityIdentifier("tools.clock.options.\(city.id)")
                    }
                    Text(verbatim: TravelToolFormat.time(date, zone: city.timeZone))
                        .font(.system(size: expanded.contains(city.id) ? 44 : 30, weight: .light, design: .rounded)).monospacedDigit()
                    if expanded.contains(city.id) {
                        Text(verbatim: TravelToolFormat.date(date, zone: city.timeZone)).foregroundStyle(.secondary)
                        TravelTimeZoneDetails(zone: city.timeZone, date: date)
                            .accessibilityIdentifier("tools.clock.expanded.\(city.id)")
                        NavigationLink { SunMoonToolView(city: city) } label: { Label("Sun & Moon", systemImage: "sun.horizon") }
                    }
                }
            }
            if cities.isEmpty { Text("Add cities to compare their local times.").foregroundStyle(.secondary) }
            Button { choosingCity = true } label: { Label("Add city", systemImage: "plus.circle.fill") }
                .disabled(cities.count >= 12).accessibilityIdentifier("tools.clock.addCity")
                #if os(tvOS)
                .frame(maxWidth: .infinity, alignment: .leading).focusSection()
                #endif
            NavigationLink { TravelMeetingPlannerView(cities: cities) } label: { Label("Meeting Planner", systemImage: "person.2.fill") }
                .disabled(cities.isEmpty)
        }
        .safeAreaInset(edge: TravelTimeScrubber.insetEdge) {
            TravelTimeScrubber(date: Binding(get: { date }, set: { date = $0; live = false }), onNow: { live = true })
        }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { if live { date = $0 } }
        .travelCityPicker(isPresented: $choosingCity, selectedIDs: Set(cities.map(\.id))) {
            if cities.count < 12 {
                cities.append($0)
                if showDetails { expanded.insert($0.id) }
            }
            choosingCity = false
        }
        .onChange(of: cities) { _, value in UserDefaults.standard.set(value.map(\.id), forKey: "tools.clock.cityIDs"); Log.feature("tools.clockCities", "changed", count: value.count) }
        .onChange(of: showDetails) { _, value in expanded = value ? Set(cities.map(\.id)) : []; Log.feature("tools.clockDetails", value ? "expanded" : "collapsed") }
        .onAppear { if showDetails { expanded = Set(cities.map(\.id)) }; Log.feature("tools.multiCityClock", "opened", count: cities.count) }
        .alert("Remove city?", isPresented: $removeConfirmation) {
            Button("Remove city", role: .destructive) {
                if let city = removingCity { cities.removeAll { $0.id == city.id }; expanded.remove(city.id) }
                removingCity = nil
            }
            Button("Cancel", role: .cancel) { removingCity = nil }
        }
    }
}

/// Concentric tracks and numbered markers keep cities with the same local hour distinguishable.
/// The full city/time list below is the accessible legend; the dial is an optional visualization.
private struct MultiCityClockDial: View {
    let cities: [TravelToolCity]
    let date: Date
    let named: Bool
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - (named ? 96 : 26)
            var labels: [(name: String, point: CGPoint, color: Color)] = []
            for hour in stride(from: 0, to: 24, by: 3) {
                let angle = Double(hour) / 24 * 2 * Double.pi - .pi / 2
                context.draw(Text(verbatim: String(hour)).font(.caption).foregroundStyle(.secondary),
                             at: CGPoint(x: center.x + cos(angle) * (radius + 20), y: center.y + sin(angle) * (radius + 20)))
            }
            for (index, city) in cities.enumerated() {
                let spacing = min(20, max(0, radius - 18) / Double(max(1, cities.count - 1)))
                let track = radius - Double(index) * spacing
                let rect = CGRect(x: center.x - track, y: center.y - track, width: track * 2, height: track * 2)
                context.stroke(Path(ellipseIn: rect), with: .color(.secondary.opacity(0.15)), lineWidth: 1)
                var calendar = Calendar(identifier: .gregorian); calendar.timeZone = city.timeZone
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                let fraction = (Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60) / 24
                let angle = fraction * 2 * .pi - .pi / 2
                let point = CGPoint(x: center.x + cos(angle) * track, y: center.y + sin(angle) * track)
                let color = Color(hue: Double(index) / Double(max(1, cities.count)), saturation: 0.7, brightness: 0.72)
                context.fill(Path(ellipseIn: CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18)), with: .color(color))
                if named {
                    labels.append((city.name, point, color))
                } else {
                    context.draw(Text(verbatim: String(index + 1)).font(.system(size: 11, weight: .bold)).foregroundStyle(.white), at: point)
                }
            }
            if named {
                // Cities sharing an offset must not print over each other. Stack names
                // beside the dial and connect each to its exact hour marker.
                for right in [false, true] {
                    let side = labels.filter { ($0.point.x >= center.x) == right }
                        .sorted { $0.point.y < $1.point.y }
                    for (index, label) in side.enumerated() {
                        let rect = CGRect(x: right ? size.width - 76 : 4,
                                          y: center.y - Double(side.count) * 16 + Double(index) * 32,
                                          width: 72, height: 28)
                        var leader = Path(); leader.move(to: label.point)
                        leader.addLine(to: CGPoint(x: right ? rect.minX - 4 : rect.maxX + 4, y: rect.midY))
                        context.stroke(leader, with: .color(label.color.opacity(0.65)), lineWidth: 1)
                        context.draw(Text(verbatim: label.name).font(.system(size: 11, weight: .semibold)), in: rect)
                    }
                }
            }
        }.accessibilityHidden(true)
    }
}
