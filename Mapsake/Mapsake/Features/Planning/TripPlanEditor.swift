#if !os(tvOS) && !APPCLIP
import SwiftUI
import SwiftData
import MapKit
import OSLog

struct TripPlanEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.tripPlan.") })
    private var records: [SyncedConfigurationRecord]
    @State private var plan: TripPlan
    @State private var revision: PersonalizationRevision
    @State private var recovery = PersonalDraftController()
    @State private var error: String?
    /// What saving did to Next; the editor closes once it has been read.
    @State private var savedMessage: String?
    /// A new plan, or one whose Next switch was off, reports even when Next did not change.
    private let reportsUnchangedNext: Bool
    @State private var removingDay: UUID?
    @State private var trips = SavedTripStore.shared
    init(plan: TripPlan, revision: PersonalizationRevision) {
        _plan = State(initialValue: plan); _revision = State(initialValue: revision)
        reportsUnchangedNext = revision.id == nil || plan.showsInNext != true
    }
    private var liveRevision: PersonalizationRevision {
        PersonalizationRevision(TravelPersonalization.winners(records)[TripPlanStore.key(plan.id)])
    }
    /// Travel History keeps its own copy once a plan hands off its visits; plan edits never change it.
    private var inTravelHistory: Bool { trips.trips.contains { $0.id == plan.id } }
    /// Looks a day up by id, so a day editor that is closing after its day was removed never
    /// reads a stale array index.
    private func dayBinding(_ id: UUID) -> Binding<TripPlanDay> {
        Binding(get: { plan.days.first { $0.id == id } ?? TripPlanDay(id: id) }, set: { value in
            if let index = plan.days.firstIndex(where: { $0.id == id }) { plan.days[index] = value }
        })
    }
    private func removeDay(_ id: UUID) {
        guard plan.days.count > 1, let index = plan.days.firstIndex(where: { $0.id == id }) else { return }
        plan.removeDay(id)
        Log.app.info("Removed itinerary day \(index + 1, privacy: .public) and kept its stops")
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Trip") {
                    TextField("Trip name", text: $plan.title).accessibilityIdentifier("tripPlans.name")
                    Toggle("Set travel dates", isOn: Binding(get: { plan.firstDay != nil }, set: {
                        plan.firstDay = $0 ? TripPlanDate(.now) : nil
                    })).accessibilityIdentifier("tripPlans.dated")
                    if plan.firstDay != nil {
                        DatePicker("Start date", selection: Binding(get: { plan.firstDay?.date() ?? .now },
                            set: { plan.firstDay = TripPlanDate($0) }), displayedComponents: .date)
                    }
                    TextField("Notes", text: $plan.notes, axis: .vertical).lineLimit(3...8)
                        .accessibilityIdentifier("tripPlans.notes")
                }
                Section {
                    ForEach(plan.days) { day in
                        let index = plan.days.firstIndex(where: { $0.id == day.id }) ?? 0
                        NavigationLink {
                            TripPlanDayEditor(day: dayBinding(day.id), dayNumber: index + 1, date: plan.date(for: day.id),
                                inTravelHistory: inTravelHistory,
                                onRemove: plan.days.count > 1 ? { removeDay(day.id) } : nil)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: day.title.isEmpty ? String(localized: "Day \(index + 1)") : day.title)
                                Text("Stops: \(day.stops.count), routes: \(day.routeIDs.count)").font(.caption).foregroundStyle(.secondary)
                            }
                        }.accessibilityIdentifier("tripPlans.editDay.\(index)")
                        .contextMenu {
                            if plan.days.count > 1 {
                                Button("Remove day and keep stops", role: .destructive) { removingDay = day.id }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            if plan.days.count > 1 {
                                Button { removingDay = day.id } label: { Label("Remove day", systemImage: "trash") }
                                    .tint(.red).accessibilityIdentifier("tripPlans.removeDay.\(index)")
                            }
                        }
                    }
                    .onMove { plan.days.move(fromOffsets: $0, toOffset: $1) }
                    Button { plan.days.append(TripPlanDay()) } label: { Label("Add day", systemImage: "plus") }
                        .disabled(plan.days.count >= 366).accessibilityIdentifier("tripPlans.addDay")
                } header: { Text("Daily itinerary") } footer: {
                    Text("Reorder days and stops to shape your itinerary. To remove a day, swipe it or open it. Its stops, notes and routes move to a neighboring day.")
                }
                if plan.days.count > 1 {
                    Section("Move a stop") {
                        ForEach(plan.stops) { stop in
                            Menu {
                                ForEach(Array(plan.days.enumerated()), id: \.element.id) { index, day in
                                    Button(String(localized: "Day \(index + 1)")) { plan.moveStop(stop.id, to: day.id) }
                                }
                            } label: { Label(stop.title, systemImage: "arrow.turn.down.right") }
                        }
                    }
                }
                if !plan.totals.isEmpty {
                    Section("Estimated cost") {
                        ForEach(plan.totals, id: \.currency) { total in
                            LabeledContent(total.currency, value: total.formatted)
                        }
                        Text("Amounts in different currencies are kept separate. Estimates are not converted or charged.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Toggle("Show destinations in Next", isOn: Binding(get: { plan.showsInNext == true },
                        set: { plan.showsInNext = $0 })).accessibilityIdentifier("tripPlans.showsInNext")
                } footer: {
                    Text("Places linked to stops are added to your Next map when you save. After the last day, completed visits are saved to Trips and the plan is archived.")
                }
                if inTravelHistory {
                    Section {
                        NavigationLink { TimelineView(initialTripID: plan.id) } label: {
                            Label("Open Travel History", systemImage: "calendar")
                        }.accessibilityIdentifier("tripPlans.openHistory")
                    } header: { Text("Travel History") } footer: {
                        Text("This trip's visits are already in Travel History, which keeps its own copy. Editing the plan does not change it, so remove days or places there too.")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: 900).frame(maxWidth: .infinity)
            .navigationTitle("Plan a trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!plan.isValid || !recovery.canSave)
                        .accessibilityIdentifier("tripPlans.save")
                }
            }
            .editorDraft($plan, key: "editor.tripPlan.\(revision.id == nil ? "new" : plan.id.uuidString)",
                source: EditorDraftSource.data(liveRevision), controller: recovery, save: save) {
                [$0.title, String(localized: "Days: \($0.days.count), stops: \($0.stops.count)"), $0.notes]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
            }
            .confirmationDialog("Remove this day?", isPresented: Binding(get: { removingDay != nil },
                set: { if !$0 { removingDay = nil } }), titleVisibility: .visible) {
                Button("Remove day", role: .destructive) {
                    if let id = removingDay { removeDay(id) }
                    removingDay = nil
                }.accessibilityIdentifier("tripPlans.confirmRemoveDay")
            } message: {
                Text(inTravelHistory
                    ? String(localized: "Its stops, notes and routes move to a neighboring day. Travel History is not changed, so edit this trip there too.")
                    : String(localized: "Its stops, notes and routes move to a neighboring day."))
            }
            .alert("Could not save trip plan", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
            .accessibilityIdentifier("tripPlans.editor")
        }
        .alert("Trip plan saved", isPresented: Binding(get: { savedMessage != nil }, set: { if !$0 { savedMessage = nil } })) {
            Button("OK") { dismiss() }
        } message: { Text(savedMessage ?? "") }
    }
    private func save() {
        guard recovery.canSave, savedMessage == nil else { return }
        do {
            try TripPlanStore.save(plan, container: context.container, expected: revision)
            recovery.complete()
        } catch { Log.app.error("Itinerary save failed: \(error.localizedDescription)"); self.error = error.localizedDescription; return }
        // The plan is already saved. A failed Next update is retried by the next save or by the
        // plan's "Add destinations to Next" action, so it never blocks closing the editor.
        if plan.showsInNext == true, !plan.hasEnded() {
            do {
                switch try TripPlanLifecycle.addToNextAfterSave(plan, marks: marks) {
                case .added(let count)?:
                    savedMessage = String(localized: "Destinations added to Next: \(count)")
                case .unchanged? where reportsUnchangedNext:
                    savedMessage = String(localized: "No new destinations were added. This plan's places are already in Next or were visited on this trip.")
                case .nothingLinked?:
                    savedMessage = String(localized: "None of this plan's stops are linked to a place, so nothing was added to Next. To link a stop, edit it and choose a place from the search results.")
                default: break
                }
            } catch { Log.app.error("Saved itinerary, but its destinations could not be added to Next: \(error.localizedDescription, privacy: .public)") }
        }
        if savedMessage == nil { dismiss() } else { Log.app.info("Saved itinerary and reported its Next result") }
    }
}

private struct StopEditorTarget: Identifiable {
    var stop: TripPlanStop
    var isNew = false
    var id: UUID { stop.id }
}

private struct TripPlanStopDraft: Codable, Equatable {
    var stop: TripPlanStop
    var amount: String
    var currency: String
    var latitude: String
    var longitude: String
}

private struct TripPlanDayEditor: View {
    @Binding var day: TripPlanDay
    let dayNumber: Int
    let date: TripPlanDate?
    let inTravelHistory: Bool
    /// Nil for the plan's only day, which cannot be removed.
    let onRemove: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var routes = ImportedRouteStore.shared
    @State private var editing: StopEditorTarget?
    @State private var confirmingRemoval = false
    var body: some View {
        Form {
            Section {
                TextField("Day name", text: $day.title)
                if let date = date?.date() { Text(date, style: .date).foregroundStyle(.secondary) }
                TextField("Notes", text: $day.notes, axis: .vertical).lineLimit(2...8)
            }
            Section {
                ForEach(day.stops) { stop in
                    Button { editing = StopEditorTarget(stop: stop) } label: { TripPlanStopRow(stop: stop) }
                        .buttonStyle(.plain).accessibilityIdentifier("tripPlans.editStop.\(stop.id)")
                }
                .onMove { day.stops.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { day.stops.remove(atOffsets: $0) }
                Button { editing = StopEditorTarget(stop: TripPlanStop(), isNew: true) } label: { Label("Add stop", systemImage: "plus") }
                    .accessibilityIdentifier("tripPlans.addStop")
            } header: { Text("Stops") } footer: {
                Text("Add a destination, a sightseeing highlight or your own waypoint. Times are local to the destination.")
            }
            Section {
                ForEach(routes.routes) { loaded in
                    Toggle(isOn: Binding(get: { day.routeIDs.contains(loaded.id) }, set: { selected in
                        if selected { if !day.routeIDs.contains(loaded.id) { day.routeIDs.append(loaded.id) } }
                        else { day.routeIDs.removeAll { $0 == loaded.id } }
                    })) {
                        VStack(alignment: .leading) {
                            Text(verbatim: loaded.route.name)
                            Text(Measurement(value: loaded.route.distanceMeters, unit: UnitLength.meters).formatted())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.accessibilityIdentifier("tripPlans.route.\(loaded.id)")
                }
                ForEach(day.routeIDs.filter { id in !routes.routes.contains { $0.id == id } }, id: \.self) { id in
                    Label("Route unavailable or still syncing", systemImage: "icloud.and.arrow.down")
                    Button("Unlink route") { day.routeIDs.removeAll { $0 == id } }
                }
                NavigationLink { GPXRouteImportView() } label: { Label("Import GPX route", systemImage: "square.and.arrow.down") }
            } header: { Text("GPX Routes") } footer: {
                Text("Link routes already in your library, including Komoot exports. Unlinking a route keeps the original in Imported Routes.")
            }
            if onRemove != nil {
                Section {
                    Button("Remove day", role: .destructive) { confirmingRemoval = true }
                        .accessibilityIdentifier("tripPlans.removeThisDay")
                        // Anchored to the button, so the popover points at what was tapped.
                        .confirmationDialog("Remove this day?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                            Button("Remove day", role: .destructive) {
                                // Close first: the plan editor's id-based binding keeps this closing view safe.
                                dismiss(); onRemove?()
                            }.accessibilityIdentifier("tripPlans.confirmRemoveDay")
                        } message: {
                            Text(inTravelHistory
                                ? String(localized: "Its stops, notes and routes move to a neighboring day. Travel History is not changed, so edit this trip there too.")
                                : String(localized: "Its stops, notes and routes move to a neighboring day."))
                        }
                } footer: {
                    Text("Its stops, notes and routes move to a neighboring day.")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: 900).frame(maxWidth: .infinity)
        .navigationTitle(String(localized: "Day \(dayNumber)"))
        .toolbar { ToolbarItem(placement: .primaryAction) { EditButton() } }
        .sheet(item: $editing) { target in
            TripPlanStopEditor(stop: target.stop, draftKey: target.isNew ? "editor.tripPlanStop.new" : "editor.tripPlanStop.\(target.id)") { stop in
                if let index = day.stops.firstIndex(where: { $0.id == stop.id }) { day.stops[index] = stop }
                else { day.stops.append(stop) }
            }
        }
        .background { ImportedRouteObserver() }
    }
}

private struct TripPlanStopEditor: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    @State private var stop: TripPlanStop
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var results: [GazetteerPlace] = []
    @State private var highlights: [FeaturedDestination] = []
    @State private var amount: String
    @State private var currency: String
    @State private var latitude: String
    @State private var longitude: String
    @State private var recovery = PersonalDraftController()
    /// The destination a map waypoint belongs to, offered while the stop has no linked place.
    @State private var waypointPlace: GazetteerPlace?
    let draftKey: String
    let onSave: (TripPlanStop) -> Void
    init(stop: TripPlanStop, draftKey: String, onSave: @escaping (TripPlanStop) -> Void) {
        _stop = State(initialValue: stop); self.onSave = onSave; self.draftKey = draftKey
        _amount = State(initialValue: stop.cost.map { $0.amount.formatted(.number.grouping(.never)) } ?? "")
        _currency = State(initialValue: stop.cost?.currency ?? Locale.current.currency?.identifier ?? "USD")
        _latitude = State(initialValue: stop.latitude.map { String($0) } ?? "")
        _longitude = State(initialValue: stop.longitude.map { String($0) } ?? "")
    }
    private var draft: Binding<TripPlanStopDraft> {
        Binding(get: { TripPlanStopDraft(stop: stop, amount: amount, currency: currency, latitude: latitude, longitude: longitude) },
            set: { stop = $0.stop; amount = $0.amount; currency = $0.currency; latitude = $0.latitude; longitude = $0.longitude })
    }
    private var titleSelection: Binding<String> {
        Binding(get: { stop.title }, set: { title in
            stop.title = title
            if let place = stop.place { stop.followsPlaceVisit = title == place.name || title == place.localizedName }
        })
    }
    private var validInput: Bool {
        stop.isValid && (amount.isEmpty || TripPlanCost.parse(amount, currency: currency) != nil)
            && ((latitude.isEmpty && longitude.isEmpty) || (Double(latitude) != nil && Double(longitude) != nil && stop.coordinate != nil))
    }
    private var timeSelection: Binding<Date> {
        Binding(get: { Date(timeIntervalSince1970: Double(stop.minuteOfDay ?? 0) * 60) }, set: {
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            stop.minuteOfDay = calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0)
        })
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Stop") {
                    TextField("Stop name", text: titleSelection).accessibilityIdentifier("tripPlans.stopName")
                    Picker("Type", selection: $stop.kind) {
                        ForEach(TripPlanStopKind.allCases) { kind in Label(kind.title, systemImage: kind.icon).tag(kind) }
                    }
                    Toggle("Set a time", isOn: Binding(get: { stop.minuteOfDay != nil }, set: { stop.minuteOfDay = $0 ? 9 * 60 : nil }))
                    if stop.minuteOfDay != nil {
                        DatePicker("Time", selection: timeSelection, displayedComponents: .hourAndMinute)
                            .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
                    }
                    TextField("Notes", text: $stop.notes, axis: .vertical).lineLimit(3...8)
                        .accessibilityIdentifier("tripPlans.stopNotes")
                    TextField("Website or booking link", text: $stop.link).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("tripPlans.stopLink")
                }
                Section {
                    if let place = stop.place {
                        Label(place.localizedName, systemImage: "mappin.circle.fill")
                        Text(verbatim: place.localizedSubtitle).font(.caption).foregroundStyle(.secondary)
                        Button("Clear place") { stop.place = nil; stop.completedAt = nil; stop.followsPlaceVisit = false }
                    } else if let suggestion = waypointPlace {
                        TripPlanWaypointLinkButton(place: suggestion) { choose(suggestion) }
                    }
                    TextField("Search destinations and highlights", text: $query).autocorrectionDisabled()
                        .focused($searching).submitLabel(.search).onSubmit { searching = false }
                        .accessibilityIdentifier("tripPlans.placeSearch")
                    if query.isEmpty {
                        ForEach(Array(marks.marks.filter { $0.status == .next }.prefix(12))) { mark in
                            if let place = CanonicalPlaceResolver.place(for: mark) {
                                Button { choose(place) } label: { Label(place.localizedName, systemImage: "sparkles") }
                            }
                        }
                    }
                    ForEach(results) { place in
                        Button { choose(place) } label: {
                            VStack(alignment: .leading) {
                                Text(verbatim: place.localizedName)
                                Text(verbatim: place.localizedSubtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }.accessibilityIdentifier("tripPlans.searchResult.\(place.id)")
                    }
                    ForEach(highlights) { highlight in
                        Button {
                            choose(highlight.place)
                            if stop.link.isEmpty { stop.link = highlight.websiteURL?.absoluteString ?? "" }
                        } label: { Label(highlight.name, systemImage: highlight.kind.icon) }
                    }
                } header: { Text("Place") } footer: {
                    if stop.place == nil {
                        Text("Link a place so this stop can be added to Next and saved to Travel History. A waypoint alone is not linked.")
                    }
                }
                Section {
                    TextField("Latitude", text: $latitude).keyboardType(.numbersAndPunctuation)
                        .accessibilityIdentifier("tripPlans.latitude")
                    TextField("Longitude", text: $longitude).keyboardType(.numbersAndPunctuation)
                        .accessibilityIdentifier("tripPlans.longitude")
                    NavigationLink {
                        TripPlanWaypointPicker(stop: $stop, latitude: $latitude, longitude: $longitude,
                            suggestion: waypointPlace) { choose($0) }
                    } label: {
                        Label("Choose on map", systemImage: "map")
                    }
                } header: { Text("Waypoint") } footer: {
                    Text("Optional coordinates pinpoint a sight, hotel or meeting point. Choosing a waypoint does not change its linked destination.")
                }
                Section {
                    TextField("Amount", text: $amount).keyboardType(.decimalPad).accessibilityIdentifier("tripPlans.cost")
                    Picker("Currency", selection: $currency) {
                        ForEach(Locale.commonISOCurrencyCodes.sorted(), id: \.self) { code in Text(verbatim: code).tag(code) }
                    }
                    if !amount.isEmpty, TripPlanCost.parse(amount, currency: currency) == nil {
                        Text("Enter a nonnegative amount without thousands separators.").foregroundStyle(.orange)
                    }
                } header: { Text("Estimated cost") }
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: 900).frame(maxWidth: .infinity)
            .navigationTitle("Plan a stop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(!validInput || !recovery.canSave).accessibilityIdentifier("tripPlans.saveStop")
            } }
            .editorDraft(draft, key: draftKey, controller: recovery, save: save) { $0.stop.title }
            .onChange(of: latitude) { _, _ in updateCoordinate() }
            .onChange(of: longitude) { _, _ in updateCoordinate() }
            .onChange(of: amount) { _, _ in updateCost() }
            .onChange(of: currency) { _, _ in updateCost() }
            .task(id: waypointKey) { await suggestWaypointPlace() }
            .task(id: query) {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
                results = needle.isEmpty ? [] : GazetteerService.shared.search(needle, limit: 12)
                highlights = needle.isEmpty ? [] : Array(FeaturedDestinationCatalog.destinations.filter {
                    $0.name.localizedStandardContains(needle)
                }.prefix(12))
            }
        }
    }
    private func choose(_ place: GazetteerPlace) {
        let replaceTitle = stop.title.isEmpty || stop.followsPlaceVisit == true
            || stop.place.map { stop.title == $0.name || stop.title == $0.localizedName } == true
        if stop.place?.id != place.id { stop.completedAt = nil }
        stop.place = place
        if replaceTitle { stop.title = place.localizedName }
        stop.followsPlaceVisit = stop.title == place.name || stop.title == place.localizedName
        if amount.isEmpty, let iso = place.kind == .country ? place.rawID : place.countryISO2,
           let code = GazetteerService.shared.countryTravelFacts(iso2: iso)?.currencyCode,
           TripPlanCost.supportedCurrencies.contains(code) { currency = code }
        query = ""; results = []; highlights = []; searching = false
    }
    private func updateCost() { stop.cost = amount.isEmpty ? nil : TripPlanCost.parse(amount, currency: currency) }
    private var waypointKey: String {
        stop.place == nil ? stop.coordinate.map { "\($0.latitude),\($0.longitude)" } ?? "" : "linked"
    }
    /// Resolves off the main thread; a stop that already has a place needs no suggestion.
    private func suggestWaypointPlace() async {
        guard stop.place == nil, let coordinate = stop.coordinate else { waypointPlace = nil; return }
        let latitude = coordinate.latitude, longitude = coordinate.longitude
        let place = await Task.detached(priority: .userInitiated) {
            TripPlanStopLinking.suggestedPlace(latitude: latitude, longitude: longitude)
        }.value
        guard !Task.isCancelled else { return }
        waypointPlace = place
        Log.app.debug("Waypoint place suggestion \(place == nil ? "unavailable" : "ready", privacy: .public)")
    }
    private func updateCoordinate() {
        let lat = latitude.isEmpty ? nil : Double(latitude), lon = longitude.isEmpty ? nil : Double(longitude)
        if lat != stop.latitude || lon != stop.longitude { stop.completedAt = nil }
        stop.latitude = lat; stop.longitude = lon
    }
    private func save() {
        guard validInput, recovery.canSave else { return }
        onSave(stop); recovery.complete(); dismiss()
    }
}

private struct TripPlanWaypointLinkButton: View {
    let place: GazetteerPlace
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Link to \(place.localizedName)")
                    if !place.localizedSubtitle.isEmpty {
                        Text(verbatim: place.localizedSubtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } icon: { Image(systemName: "link") }
        }.accessibilityIdentifier("tripPlans.linkWaypointPlace")
    }
}

private struct TripPlanWaypointPicker: View {
    @Binding var stop: TripPlanStop
    @Binding var latitude: String
    @Binding var longitude: String
    /// The editor resolves this from the waypoint; it updates after each tap on the map.
    let suggestion: GazetteerPlace?
    let onLink: (GazetteerPlace) -> Void
    var body: some View {
        VStack {
            Text("Tap the map to place a waypoint.").font(.callout).padding()
            if stop.place == nil, let suggestion {
                TripPlanWaypointLinkButton(place: suggestion) { onLink(suggestion) }
                    .buttonStyle(.bordered).padding(.horizontal)
            } else if let place = stop.place {
                Label(place.localizedName, systemImage: "mappin.circle.fill").font(.callout).padding(.horizontal)
            }
            MapReader { proxy in
                Map(initialPosition: stop.coordinate.map {
                    .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude),
                        span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)))
                } ?? .automatic) {
                    if let coordinate = stop.coordinate {
                        Marker(stop.title, coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude))
                    }
                }.onTapGesture { point in
                    if let coordinate = proxy.convert(point, from: .local) {
                        stop.completedAt = nil
                        latitude = String(coordinate.latitude); longitude = String(coordinate.longitude)
                        stop.latitude = coordinate.latitude; stop.longitude = coordinate.longitude
                    }
                }
            }
        }.navigationTitle("Choose waypoint")
    }
}
#endif
