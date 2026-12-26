import SwiftUI
import SwiftData
import MapKit
import OSLog

struct TripPlansView: View {
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.tripPlan.") })
    private var records: [SyncedConfigurationRecord]
    @State private var search = ""
    @State private var showArchived = false
    #if !os(tvOS)
    @State private var creating = false
    #endif
    private var plans: [TripPlan] { TripPlanStore.plans(records) }
    var body: some View {
        let allPlans = plans
        let knownKeys = Set(allPlans.map { TripPlanStore.key($0.id) })
        let shown = allPlans.filter { $0.archived == showArchived && (search.isEmpty || $0.title.localizedStandardContains(search)
            || $0.notes.localizedStandardContains(search) || $0.stops.contains { $0.title.localizedStandardContains(search) }) }
        List {
            #if os(iOS) && !APPCLIP
            NavigationLink { DestinationLists() } label: {
                Label("Destination lists", systemImage: "list.bullet")
            }
            #endif
            Section {
                Toggle("Archived plans", isOn: $showArchived)
                if shown.isEmpty {
                    ContentUnavailableView("No trip plans", systemImage: "calendar.badge.plus",
                        description: Text("Organize the places, routes and useful details for your next trip."))
                }
                ForEach(shown) { plan in
                    NavigationLink { TripPlanDetailView(planID: plan.id) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: plan.title).font(.headline)
                            Text("Days: \(plan.days.count), stops: \(plan.stops.count)").foregroundStyle(.secondary)
                            if let date = plan.firstDay?.date() { Text(date, style: .date).font(.caption) }
                            ForEach(plan.totals, id: \.currency) { total in
                                Text(verbatim: total.formatted).font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 4)
                    }.accessibilityIdentifier("tripPlans.plan.\(plan.id)")
                }
            }
            let unreadable = TravelPersonalization.winners(records).values.filter { record in
                !record.isTombstone && !knownKeys.contains(record.key)
            }
            if !unreadable.isEmpty {
                Text("Some plans could not be read. They have been kept unchanged. Update Mapsake on your devices and try again.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 900).frame(maxWidth: .infinity)
        .navigationTitle("Next trips")
        .searchable(text: $search, prompt: "Search plans")
        #if !os(tvOS)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { creating = true } label: { Label("Plan a trip", systemImage: "plus") }
                    .accessibilityIdentifier("tripPlans.create")
            }
        }
        .sheet(isPresented: $creating) {
            TripPlanEditor(plan: { var plan = TripPlan(); plan.showsInNext = true; return plan }(), revision: PersonalizationRevision(nil))
        }
        #endif
        .accessibilityIdentifier("tripPlans.library")
        .onAppear { Log.feature("tripPlans", "opened") }
    }
}

struct TripPlanDetailView: View {
    let planID: UUID
    @Environment(MarkController.self) private var marks
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.tripPlan.") })
    private var records: [SyncedConfigurationRecord]
    #if !os(tvOS)
    @State private var editing: TripPlan?
    #endif
    private var record: SyncedConfigurationRecord? { TravelPersonalization.winners(records)[TripPlanStore.key(planID)] }
    init(planID: UUID) {
        self.planID = planID
    }
    var body: some View {
        let source = record
        Group {
            if let source, let plan = TripPlanStore.plan(source) {
                let completed = TripPlanVisitProjection.completions(for: plan, marks: marks.marks)
                List {
                    Section {
                        Text(verbatim: plan.title).font(.title2.bold())
                        if let date = plan.firstDay?.date() { Text(date, style: .date).foregroundStyle(.secondary) }
                        if !plan.notes.isEmpty {
                            Text(verbatim: plan.notes)
                            #if !os(tvOS)
                                .textSelection(.enabled)
                            #endif
                        }
                        if !plan.totals.isEmpty {
                            LabeledContent("Estimated cost") {
                                VStack(alignment: .trailing) {
                                    ForEach(plan.totals, id: \.currency) { cost in Text(verbatim: cost.formatted) }
                                }
                            }
                        }
                        Text("Completed stops: \(completed.count)/\(plan.stops.count)")
                            .font(.caption).foregroundStyle(.secondary)
                        // Only linked places become Trips visits; a free-text plan has nothing to hand off.
                        if plan.hasEnded(), !plan.archived, !plan.places.isEmpty {
                            Text("This trip has ended. When a stop is completed, the trip is saved to Trips and this plan is archived.")
                                .font(.caption).foregroundStyle(.secondary)
                                .accessibilityIdentifier("tripPlans.ended")
                        }
                    }
                    ForEach(Array(plan.days.enumerated()), id: \.element.id) { index, day in
                        Section {
                            NavigationLink { TripPlanDayView(record: source, dayID: day.id) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(verbatim: day.title.isEmpty ? String(localized: "Day \(index + 1)") : day.title).font(.headline)
                                    if let date = plan.date(for: day.id)?.date() { Text(date, style: .date).font(.caption) }
                                    Text("Stops: \(day.stops.count), routes: \(day.routeIDs.count)").font(.caption).foregroundStyle(.secondary)
                                }
                            }.accessibilityIdentifier("tripPlans.day.\(index)")
                            ForEach(day.stops.prefix(3)) { stop in
                                TripPlanStopRow(stop: {
                                    var value = stop; value.completedAt = completed[stop.id]; return value
                                }())
                            }
                        }
                    }
                    #if !os(tvOS)
                    if !plan.places.isEmpty {
                        Section { ContextualTravelTools(places: plan.places, date: plan.firstDay?.date() ?? .now) }
                    }
                    if !plan.countryCodes.isEmpty {
                        Section("Travel essentials") {
                            ForEach(plan.countryCodes, id: \.self) { iso in
                                NavigationLink {
                                    ScrollView { CountryTravelFactsPanel(countryISO2: iso, accent: .accentColor).padding() }
                                        .frame(maxWidth: 900).frame(maxWidth: .infinity)
                                        .navigationTitle(GazetteerService.shared.countryName(forISO2: iso) ?? iso)
                                } label: { Text(verbatim: GazetteerService.shared.countryName(forISO2: iso) ?? iso) }
                            }
                        }
                    }
                    TripPlanActions(plan: plan, revision: PersonalizationRevision(source))
                    #endif
                }
                .frame(maxWidth: 900).frame(maxWidth: .infinity)
                #if !os(tvOS)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Edit") { editing = plan }.accessibilityIdentifier("tripPlans.edit")
                    }
                }
                #endif
            } else {
                ContentUnavailableView("Plan unavailable", systemImage: "icloud",
                    description: Text("This plan may have changed on another device. Return to Next trips to refresh it."))
            }
        }
        .navigationTitle("Trip plan")
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { plan in TripPlanEditor(plan: plan, revision: PersonalizationRevision(record)) }
        #endif
        .accessibilityIdentifier("tripPlans.detail")
    }
}

struct TripPlanDayView: View {
    // Observe the parent's existing SwiftData model instead of creating another
    // dynamic query in every destination and stop during navigation updates.
    let record: SyncedConfigurationRecord
    let dayID: UUID
    @Environment(MarkController.self) private var marks
    @State private var routes = ImportedRouteStore.shared
    var body: some View {
        let currentPlan = TripPlanStore.plan(record)
        let day = currentPlan?.days.first { $0.id == dayID }
        List {
            if let currentPlan, let day {
                let completed = TripPlanVisitProjection.completions(for: currentPlan, marks: marks.marks)
                if day.stops.contains(where: { $0.coordinate != nil }) || !day.routeIDs.isEmpty {
                    TripPlanMap(stops: day.stops, paths: routes.routes.filter { day.routeIDs.contains($0.id) }.flatMap(\.paths))
                        .listRowInsets(EdgeInsets())
                }
                if let date = currentPlan.date(for: dayID)?.date() { Text(date, style: .date).font(.headline) }
                if !day.notes.isEmpty {
                    Text(verbatim: day.notes)
                    #if !os(tvOS)
                        .textSelection(.enabled)
                    #endif
                }
                if day.stops.isEmpty { Text("No stops yet").foregroundStyle(.secondary) }
                ForEach(day.stops) { stop in
                    Section {
                        TripPlanStopRow(stop: {
                            var value = stop; value.completedAt = completed[stop.id]; return value
                        }())
                        if !stop.notes.isEmpty {
                            Text(verbatim: stop.notes)
                            #if !os(tvOS)
                                .textSelection(.enabled)
                            #endif
                        }
                        if let url = stop.safeURL { Link("Website or booking", destination: url) }
                        #if !os(tvOS)
                        if let coordinate = stop.coordinate {
                            Button("Open in Maps") {
                                let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(
                                    latitude: coordinate.latitude, longitude: coordinate.longitude)))
                                item.name = stop.title; item.openInMaps()
                            }
                        }
                        TripPlanRecordVisit(plan: currentPlan, revision: PersonalizationRevision(record),
                            stop: stop, completionDate: completed[stop.id])
                        #endif
                    }
                }
                if !day.routeIDs.isEmpty {
                    Section("GPX Routes") {
                        ForEach(day.routeIDs, id: \.self) { id in
                            if let loaded = routes.routes.first(where: { $0.id == id }) {
                                NavigationLink { ImportedRouteDetailView(routeID: id) } label: {
                                    Label(loaded.route.name, systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                                }
                            } else { Label("Route unavailable or still syncing", systemImage: "icloud.and.arrow.down") }
                        }
                    }
                }
            } else {
                ContentUnavailableView("Plan unavailable", systemImage: "icloud",
                    description: Text("This plan may have changed on another device. Return to Next trips to refresh it."))
            }
        }
        .frame(maxWidth: 900).frame(maxWidth: .infinity)
        .navigationTitle(day.flatMap { $0.title.isEmpty ? nil : $0.title } ?? String(localized: "Day plan"))
        .background { ImportedRouteObserver() }
        .accessibilityIdentifier("tripPlans.dayDetail")
    }
}

struct TripPlanStopRow: View {
    let stop: TripPlanStop
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: stop.completedAt == nil ? stop.kind.icon : "checkmark.circle.fill")
                .foregroundStyle(stop.completedAt == nil ? Color.accentColor : .green).frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: stop.title).font(.body.weight(.medium))
                if let place = stop.place { Text(verbatim: place.localizedSubtitle).font(.caption).foregroundStyle(.secondary) }
                HStack {
                    if let time = stop.timeText { Text(verbatim: time).monospacedDigit() }
                    if let cost = stop.cost { Text(verbatim: cost.formatted) }
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 3).accessibilityElement(children: .combine)
            .accessibilityValue(stop.completedAt == nil ? String(localized: "Next") : String(localized: "Completed"))
    }
}

struct TripPlanMap: View {
    let stops: [TripPlanStop]
    let paths: [ImportedRoutePath]
    var body: some View {
        Map(initialPosition: .automatic, interactionModes: [.pan, .zoom]) {
            ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                if let coordinate = stop.coordinate {
                    Annotation(stop.title, coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)) {
                        Text(verbatim: String(index + 1)).font(.caption.bold()).padding(8)
                            .foregroundStyle(.white).background(.blue, in: Circle())
                    }
                }
            }
            ForEach(paths) { path in
                MapPolyline(coordinates: path.levels[2].map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                    .stroke(.blue, lineWidth: 3)
            }
        }.frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityLabel("Day map").accessibilityIdentifier("tripPlans.map")
    }
}

struct TripPlanHistoryLink: View {
    let tripID: UUID
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.tripPlan.") })
    private var records: [SyncedConfigurationRecord]
    init(tripID: UUID) {
        self.tripID = tripID
    }
    var body: some View {
        if TripPlanStore.plans(records).contains(where: { $0.id == tripID }) {
            NavigationLink { TripPlanDetailView(planID: tripID) } label: { Label("Open trip plan", systemImage: "calendar") }
                .accessibilityIdentifier("trips.openPlan")
        }
    }
}
