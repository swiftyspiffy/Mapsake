#if !os(tvOS) && !APPCLIP
import SwiftUI
import SwiftData
import OSLog

struct CalendarNextView: View {
    private let initialSource: CalendarNextSource?
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @State private var options = CalendarNextOptions.current
    @State private var google = GoogleCalendarAuth.shared
    @State private var calendars: [CalendarNextCalendar] = []
    @State private var preview: CalendarNextCoordinator.Preview?
    @State private var choices: [String: GazetteerPlace] = [:]
    @State private var unchecked = Set<String>()
    @State private var dismissed = Set<String>()
    @State private var searchTarget: CalendarNextSuggestion?
    @State private var enableAutomatic = CalendarNextOptions.current.automatic
    @State private var busy = false
    @State private var error: String?
    @State private var saved = false
    @State private var work: Task<Void, Never>?

    init(startWithAutomation: Bool = false, initialSource: CalendarNextSource? = nil) {
        self.initialSource = initialSource
        _enableAutomatic = State(initialValue: startWithAutomation || CalendarNextOptions.current.automatic)
    }

    var body: some View {
        List {
            Section {
                Text("Find upcoming destinations in selected calendars and add them to Next. Your calendar events are never changed.")
                if CalendarNextOptions.current.automatic {
                    Button("Pause automatic additions") {
                        var saved = CalendarNextOptions.current; saved.automatic = false
                        CalendarNextOptions.current = saved; options.automatic = false; enableAutomatic = false
                        Log.feature("calendarNext.automation", "paused")
                    }
                }
            }
            if initialSource == .google {
                connection(.google, title: "Google Calendar")
                connection(.device, title: "Apple Calendar")
            } else {
                connection(.device, title: "Apple Calendar")
                connection(.google, title: "Google Calendar")
            }
            Section {
                Picker("Look ahead", selection: $options.months) {
                    Text("1 month").tag(1)
                    Text("3 months").tag(3)
                    Text("6 months").tag(6)
                    Text("12 months").tag(12)
                }
                Toggle("Ignore places near home", isOn: $options.ignoreHome)
                Toggle("Include recurring events", isOn: $options.includeRecurring)
                Toggle("Include departure airports", isOn: $options.includeDepartures)
                Button("Preview destinations") { run { await loadPreview() } }
                    .disabled(!options.hasCalendars || busy)
                    .accessibilityIdentifier("calendars.preview")
            } header: { Text("Upcoming places") }
              footer: { Text("Clear locations and airport routes can be added automatically. Ambiguous locations need your choice. Place detection runs on this device.") }

            if let preview {
                Section {
                    if preview.suggestions.isEmpty { Text("No new destinations found.").foregroundStyle(.secondary) }
                    ForEach(preview.suggestions.filter { !dismissed.contains($0.id) }) { suggestion in
                        suggestionRow(suggestion)
                    }
                } header: { Text("Review") }
                Section {
                    Toggle("Automatically add clear matches", isOn: $enableAutomatic)
                    Button("Add selected to Next") { run { await approve(preview) } }
                        .disabled(busy || (choices.keys.allSatisfy { unchecked.contains($0) } && dismissed.isEmpty && !enableAutomatic))
                        .accessibilityIdentifier("calendars.approve")
                } footer: {
                    Text("Added places use your existing Next sharing settings. Calendar titles, event text and attendees are never shared. Edited or removed places are protected. Cancelled or past events never become Visited automatically.")
                    Text("Automatic updates run when Mapsake opens and when background time is available. Disconnecting keeps saved places. Location changes and cancelled plans need manual review in Next.")
                }
            }
            if busy { ProgressView().accessibilityLabel("Loading") }
            if saved { Text("Places added to Next.").foregroundStyle(.secondary) }
        }
        .disabled(busy)
        .frame(maxWidth: 760).frame(maxWidth: .infinity)
        .navigationTitle("Calendar destinations")
        .navigationBarTitleDisplayMode(.inline)
        .task { google.restoreConnectionIfAvailable(); loadDeviceCalendarsIfAllowed() }
        .onChange(of: options) { _, _ in preview = nil; choices = [:]; unchecked = []; dismissed = []; saved = false }
        .onDisappear { work?.cancel(); google.cancel() }
        .alert("Calendar destinations", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .sheet(item: $searchTarget) { suggestion in
            CalendarPlaceChooser(suggestion: suggestion) { place in
                choices[suggestion.id] = place; unchecked.remove(suggestion.id)
            }
        }
        .accessibilityIdentifier("calendars.view")
    }

    private func connection(_ source: CalendarNextSource, title: LocalizedStringKey) -> some View {
        Section {
            Button(source == .device ? String(localized: "Choose Device calendars") : String(localized: "Connect Google Calendar")) {
                run {
                    do {
                        let values: [CalendarNextCalendar]
                        if source == .device {
                            if !DeviceCalendarReader.shared.authorized { try await DeviceCalendarReader.shared.requestAccess() }
                            values = try DeviceCalendarReader.shared.calendars()
                        } else {
                            if !google.connected { try await google.signIn() }
                            values = try await GoogleCalendarReader().calendars()
                        }
                        try Task.checkCancellation()
                        calendars.removeAll { $0.source == source }; calendars += values
                    } catch { show(error) }
                }
            }
            .disabled(source == .google && !google.connected && !GoogleCalendarConfig.allowsNewConnections)
            .accessibilityIdentifier(source == .device ? "calendars.device.connect" : "calendars.google.connect")
            ForEach(calendars.filter { $0.source == source }) { calendar in
                Toggle(isOn: Binding(get: { selected(calendar) }, set: { setSelected(calendar, $0) })) {
                    VStack(alignment: .leading) {
                        Text(verbatim: calendar.title)
                        Text(verbatim: calendar.account).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if source == .google && (google.connected || !options.googleCalendarIDs.isEmpty) {
                Button("Disconnect Google Calendar") {
                    defer {
                        options.googleCalendarIDs = []; enableAutomatic = false
                        calendars.removeAll { $0.source == .google }
                    }
                    do {
                        try google.signOut()
                    } catch { show(error) }
                }
            }
            if source == .device && !options.deviceCalendarIDs.isEmpty {
                Button("Stop using Device calendars") {
                    options.deviceCalendarIDs = []
                    var saved = CalendarNextOptions.current; saved.deviceCalendarIDs = []; saved.automatic = false
                    CalendarNextOptions.current = saved; enableAutomatic = false
                }
            }
        } header: { Text(title) }
          footer: {
            if source == .device {
                Text("Apple requires Full Access to read events. Mapsake only reads them. Includes Google calendars already synced with Apple Calendar.")
            } else if !google.connected && !GoogleCalendarConfig.allowsNewConnections {
                Text("New Google Calendar connections are paused pending Google's review. Existing connections and saved places are kept.")
                    .accessibilityIdentifier("calendars.google.pendingReview")
            } else {
                Text("Connect directly with read-only Google permissions, even if Google Calendar is not synced with Apple Calendar. Select calendars after connecting.")
            }
        }
    }
    private func selected(_ calendar: CalendarNextCalendar) -> Bool {
        (calendar.source == .device ? options.deviceCalendarIDs : options.googleCalendarIDs).contains(calendar.id)
    }
    private func setSelected(_ calendar: CalendarNextCalendar, _ value: Bool) {
        if calendar.source == .device {
            if value { options.deviceCalendarIDs.insert(calendar.id) } else { options.deviceCalendarIDs.remove(calendar.id) }
        } else {
            if value { options.googleCalendarIDs.insert(calendar.id) } else { options.googleCalendarIDs.remove(calendar.id) }
        }
    }
    private func suggestionRow(_ suggestion: CalendarNextSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: suggestion.event.title).font(.headline)
            Text(suggestion.startDate, format: .dateTime.day().month().year()).font(.caption).foregroundStyle(.secondary)
            if let choice = choices[suggestion.id] {
                Toggle(isOn: Binding(get: { !unchecked.contains(suggestion.id) }, set: {
                    if $0 { unchecked.remove(suggestion.id) } else { unchecked.insert(suggestion.id) }
                })) {
                    Text(verbatim: "\(choice.localizedName) · \(choice.localizedSubtitle)")
                }
            } else if let hint = suggestion.places.first {
                Text(verbatim: "\(hint.localizedName) · \(hint.localizedSubtitle)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Button(choices[suggestion.id] == nil ? String(localized: "Choose a place") : String(localized: "Change place")) { searchTarget = suggestion }
            Button("Ignore this event") { choices[suggestion.id] = nil; dismissed.insert(suggestion.id) }
                .font(.caption)
        }.padding(.vertical, 4)
    }
    private func run(_ action: @escaping @MainActor () async -> Void) {
        work?.cancel(); busy = true; saved = false
        work = Task { @MainActor in
            defer { busy = false; work = nil }
            await action()
        }
    }
    private func loadDeviceCalendarsIfAllowed() {
        guard DeviceCalendarReader.shared.authorized else { return }
        do { calendars = try DeviceCalendarReader.shared.calendars() }
        catch { show(error) }
    }
    private func loadPreview() async {
        guard let profileID = marks.profile?.id else { show(CalendarNextError.changed); return }
        do {
            let value = try await CalendarNextCoordinator.shared.preview(options: options, container: context.container, profileID: profileID)
            try Task.checkCancellation()
            preview = value; dismissed = []; unchecked = []
            choices = Dictionary(uniqueKeysWithValues: value.suggestions.filter { $0.certain && $0.places.count == 1 }.map { ($0.id, $0.places[0]) })
            Log.feature("calendarNext.preview", "succeeded", count: value.suggestions.count)
        } catch { show(error) }
    }
    private func approve(_ value: CalendarNextCoordinator.Preview) async {
        do {
            guard value.options == options else { throw CalendarNextError.changed }
            _ = try await CalendarNextCoordinator.shared.approve(value, choices: choices.filter { !unchecked.contains($0.key) }, dismissing: Array(dismissed), container: context.container)
            var updated = options; updated.automatic = enableAutomatic
            CalendarNextOptions.current = updated
            BackgroundSyncService.shared.schedule()
            options = updated; preview = nil; choices = [:]; saved = true
            marks.reload()
        } catch { show(error) }
    }
    private func show(_ value: Error) {
        if value is CancellationError || (value as? CalendarNextError) == .cancelled { return }
        error = (value as? CalendarNextError)?.errorDescription ?? CalendarNextError.response.errorDescription
        Log.feature("calendarNext.connectionUI", "failed")
    }
}

private struct CalendarPlaceChooser: View {
    let suggestion: CalendarNextSuggestion
    let onChoose: (GazetteerPlace) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var matches: [GazetteerPlace] = []
    @State private var suggested: [GazetteerPlace] = []
    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    Section {
                        Text(verbatim: suggestion.event.title).font(.headline)
                        if !suggestion.event.location.isEmpty {
                            Text(verbatim: suggestion.event.location).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    ForEach(query.isEmpty ? suggested : matches) { place in
                        Button { onChoose(place); dismiss() } label: {
                            VStack(alignment: .leading) {
                                Text(verbatim: place.localizedName)
                                Text(verbatim: place.localizedSubtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if query.isEmpty && suggested.isEmpty { Text("Search places").foregroundStyle(.secondary) }
                } header: {
                    if query.isEmpty { Text("Suggested places") }
                } footer: {
                    if query.isEmpty { Text("Suggestions use this event's title and location. Apple Intelligence helps on supported devices. Review the place before adding it.") }
                }
            }
            .searchable(text: $query, prompt: "Search places")
            .navigationTitle("Choose a place")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                suggested = suggestion.places
                let event = suggestion.event
                let local = await CancellableImportWork.run { CalendarEventPlaceSuggestions.places(for: event) }
                guard !Task.isCancelled else { return }
                var seen = Set<String>()
                suggested = (suggestion.places + local).filter { seen.insert($0.id).inserted }
                let inferred = await CalendarEventPlaceIntelligence.suggestions(for: suggestion.event)
                guard !Task.isCancelled else { return }
                seen = []
                suggested = (suggested + inferred).filter { seen.insert($0.id).inserted }
                Log.feature("calendarNext.placeSuggestions", "succeeded", count: suggested.count)
            }
            .task(id: query) {
                do { try await Task.sleep(for: .milliseconds(200)); try Task.checkCancellation() }
                catch { return }
                let search = query
                let values = await CancellableImportWork.run {
                    GazetteerService.shared.search(search).filter { [.airport, .city, .region, .country].contains($0.kind) }
                }
                guard !Task.isCancelled else { return }
                matches = values
            }
        }
    }
}
#endif
