import SwiftUI

struct TravelToolPage<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                #if os(tvOS)
                Text(title).font(.system(size: 54, weight: .bold, design: .rounded))
                    .padding(.bottom, 16)
                #endif
                content
            }
                #if os(tvOS)
                .frame(maxWidth: 1400, alignment: .leading)
                .padding(TVDesign.margin)
                .focusSection()
                #else
                .frame(maxWidth: 1100, alignment: .leading)
                .padding(24)
                #endif
                .frame(maxWidth: .infinity)
        }
        #if os(tvOS)
        .background(TVBackdrop())
        .pickerStyle(.menu)
        #else
        .navigationTitle(title)
        .background(.background)
        .scrollDismissesKeyboard(.interactively)
        #endif
    }
}

struct TravelToolCard<Content: View>: View {
    var focusable = false
    @FocusState private var focused: Bool
    @ViewBuilder let content: Content
    var body: some View {
        #if os(tvOS)
        if focusable {
            card.focusable()
                .focused($focused)
                .overlay { RoundedRectangle(cornerRadius: 24).stroke(focused ? Color.accentColor : .clear, lineWidth: 4) }
        } else {
            // Do not apply focusable(false) to a container of native controls.
            // That wrapper can suppress its descendants in the TV focus engine.
            card
        }
        #else
        card
        #endif
    }
    private var card: some View {
        VStack(alignment: .leading, spacing: 16) { content }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
    }
}

struct TravelToolCityPicker: View {
    var selectedIDs: Set<String> = []
    let onSelect: (TravelToolCity) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var cities: [TravelToolCity] = []
    var body: some View {
        NavigationStack {
            List {
                if cities.isEmpty { Text("No matching cities") }
                ForEach(cities) { city in
                    Button {
                        guard !selectedIDs.contains(city.id) else { return }
                        onSelect(city)
                    } label: {
                        HStack {
                            Text(verbatim: countryFlag(city.country))
                            VStack(alignment: .leading) {
                                Text(verbatim: city.name).font(.headline)
                                Text(verbatim: city.timeZone.identifier).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selectedIDs.contains(city.id) { Image(systemName: "checkmark") }
                        }
                    }
                        #if os(tvOS)
                        // Keep selected rows in the focus chain so a full screen of them
                        // cannot strand the remote above the remaining search results.
                        .accessibilityAddTraits(selectedIDs.contains(city.id) ? .isSelected : [])
                        #else
                        .disabled(selectedIDs.contains(city.id))
                        #endif
                        .accessibilityIdentifier("tools.city.\(city.id)")
                }
            }
            .navigationTitle("Choose city")
            #if os(tvOS)
            .searchable(text: $query, prompt: "Search cities or countries")
            #else
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search cities or countries")
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: query) {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                let rows = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? GazetteerService.shared.clockCities(limit: 40)
                    : GazetteerService.shared.searchClockCities(query, limit: 60)
                cities = rows.compactMap { TravelToolCity(row: $0) }
            }
        }
        #if os(tvOS)
        .background(TVBackdrop())
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tools.cityPicker")
    }
}

extension View {
    func travelCityPicker(isPresented: Binding<Bool>, selectedIDs: Set<String> = [],
                          onSelect: @escaping (TravelToolCity) -> Void) -> some View {
        modifier(TravelCityPickerPresentation(isPresented: isPresented, selectedIDs: selectedIDs, onSelect: onSelect))
    }
}

private struct TravelCityPickerPresentation: ViewModifier {
    @Binding var isPresented: Bool
    let selectedIDs: Set<String>
    let onSelect: (TravelToolCity) -> Void
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        #if os(tvOS)
        // TV's narrow sheet clips the native search keyboard and city results.
        content.fullScreenCover(isPresented: $isPresented) {
            TravelToolCityPicker(selectedIDs: selectedIDs, onSelect: onSelect).preferredColorScheme(colorScheme)
        }
        #else
        content.sheet(isPresented: $isPresented) {
            TravelToolCityPicker(selectedIDs: selectedIDs, onSelect: onSelect).preferredColorScheme(colorScheme)
        }
        #endif
    }
}

struct TravelToolDateControl: View {
    @Binding var date: Date
    var timeZone: TimeZone = .current
    var includesTime = true
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .autoupdatingCurrent
        calendar.timeZone = timeZone
        return calendar
    }
    var body: some View {
        VStack(spacing: 12) {
            #if !os(tvOS)
            DatePicker("Date", selection: $date, in: supportedDates,
                       displayedComponents: includesTime ? [.date, .hourAndMinute] : [.date])
                .environment(\.timeZone, timeZone)
                .accessibilityIdentifier("tools.date")
            #else
            Text(verbatim: TravelToolFormat.date(date, zone: timeZone, time: includesTime))
                .font(.title3).monospacedDigit()
            HStack {
                Picker("Month", selection: componentBinding(.month)) {
                    ForEach(1...12, id: \.self) { month in
                        Text(verbatim: calendar.monthSymbols[month - 1]).tag(month)
                    }
                }
                Picker("Day", selection: componentBinding(.day)) {
                    ForEach(calendar.range(of: .day, in: .month, for: date) ?? 1..<29, id: \.self) {
                        Text(verbatim: String($0)).tag($0)
                    }
                }
                Picker("Year", selection: componentBinding(.year)) {
                    ForEach(2000...2099, id: \.self) { Text(verbatim: String($0)).tag($0) }
                }
            }
            #endif
            HStack {
                Button { shift(.day, -1) } label: { Label("Previous day", systemImage: "chevron.left") }
                    .accessibilityIdentifier("tools.previousDay")
                Spacer()
                Button("Today") { date = .now }.accessibilityIdentifier("tools.today")
                Spacer()
                Button { shift(.day, 1) } label: { Label("Next day", systemImage: "chevron.right") }
                    .accessibilityIdentifier("tools.nextDay")
            }.font(.callout)
            #if os(tvOS)
            if includesTime {
                HStack {
                    Button("15 minutes earlier") { shift(.minute, -15) }
                        .accessibilityIdentifier("tools.earlier")
                    Spacer()
                    Button("15 minutes later") { shift(.minute, 15) }
                        .accessibilityIdentifier("tools.later")
                }
            }
            #endif
        }
    }
    private var supportedDates: ClosedRange<Date> {
        Date(timeIntervalSince1970: 946684800)...Date(timeIntervalSince1970: 4102358399)
    }
    private func shift(_ component: Calendar.Component, _ amount: Int) {
        if let value = calendar.date(byAdding: component, value: amount, to: date), supportedDates.contains(value) { date = value }
    }
    private func componentBinding(_ component: Calendar.Component) -> Binding<Int> {
        Binding(get: { calendar.component(component, from: date) }, set: { value in
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let previousDay = parts.day ?? 1
            parts.setValue(value, for: component)
            if component != .day {
                parts.day = 1
                if let first = calendar.date(from: parts), let days = calendar.range(of: .day, in: .month, for: first) {
                    parts.day = min(previousDay, days.count)
                }
            }
            if let selected = calendar.date(from: parts), supportedDates.contains(selected) { date = selected }
        })
    }
}

enum TravelToolFormat {
    static func time(_ date: Date, zone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute(); style.timeZone = zone
        return date.formatted(style)
    }
    static func date(_ date: Date, zone: TimeZone, time: Bool = false) -> String {
        let formatter = DateFormatter(); formatter.locale = .autoupdatingCurrent; formatter.timeZone = zone
        formatter.dateStyle = .medium; formatter.timeStyle = time ? .short : .none
        return formatter.string(from: date)
    }
    static func interval(_ interval: DateInterval, zone: TimeZone) -> String {
        "\(time(interval.start, zone: zone)) – \(time(interval.end, zone: zone))"
    }
}

struct TravelTimeZoneDetails: View {
    let zone: TimeZone
    let date: Date
    @Environment(\.locale) private var locale
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: zone.localizedName(for: zone.isDaylightSavingTime(for: date) ? .daylightSaving : .standard,
                                              locale: locale) ?? zone.identifier).font(.headline)
            Text(verbatim: "\(zone.abbreviation(for: date) ?? zone.identifier) · \(offset)")
                .foregroundStyle(.secondary)
            if let next = zone.nextDaylightSavingTimeTransition(after: date), next.timeIntervalSince(date) < 370 * 86400 {
                let delta = zone.secondsFromGMT(for: next.addingTimeInterval(1)) - zone.secondsFromGMT(for: next.addingTimeInterval(-1))
                Text("Next clock change").font(.caption).foregroundStyle(.secondary)
                Text(verbatim: TravelToolFormat.date(next, zone: zone, time: true))
                if delta > 0 { Text("Clocks move forward by \(delta / 60) minutes") }
                else { Text("Clocks move back by \(-delta / 60) minutes") }
            } else {
                Text("No clock change in the next year").font(.caption).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
    private var offset: String {
        let minutes = zone.secondsFromGMT(for: date) / 60
        return String(format: "UTC%@%02d:%02d", minutes < 0 ? "−" : "+", abs(minutes) / 60, abs(minutes) % 60)
    }
}

/// Screen-reader labels accompany every colored band; this is decorative, not a focus target.
struct TravelDaylightBand: View {
    let samples: [TravelAstronomy.Sample]
    let interval: DateInterval
    let date: Date
    var body: some View {
        Canvas { context, size in
            var bands = [Path(), Path(), Path(), Path()]
            let colors: [Color] = [.cyan, .orange, .blue, .indigo]
            for pair in zip(samples, samples.dropFirst()) {
                let x = pair.0.date.timeIntervalSince(interval.start) / interval.duration * size.width
                let width = pair.1.date.timeIntervalSince(pair.0.date) / interval.duration * size.width + 1
                let elevation = pair.0.elevation
                let band = elevation >= 6 ? 0 : elevation >= -4 ? 1 : elevation >= -6 ? 2 : 3
                bands[band].addRect(CGRect(x: x, y: 0, width: width, height: size.height))
            }
            for index in bands.indices {
                context.fill(bands[index], with: .color(colors[index].opacity(0.8)))
            }
            let x = max(0, min(size.width, date.timeIntervalSince(interval.start) / interval.duration * size.width))
            context.fill(Path(CGRect(x: x - 2, y: 0, width: 4, height: size.height)), with: .color(.primary))
        }.frame(height: 38).clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
    }
}
