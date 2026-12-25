#if !os(tvOS) && !APPCLIP
import SwiftUI
import SwiftData
import OSLog

struct TripPlanActions: View {
    let plan: TripPlan
    let revision: PersonalizationRevision
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var success: String?
    @State private var deleting = false
    @State private var historyID: UUID?
    @State private var trips = SavedTripStore.shared
    var body: some View {
        let completed = TripPlanVisitProjection.completions(for: plan, marks: marks.marks)
        let savedTripID = historyID ?? (trips.trips.contains { $0.id == plan.id } ? plan.id : nil)
        Section {
            Button("Add destinations to Next") { addToNext() }
                .disabled(plan.places.isEmpty || plan.archived).accessibilityIdentifier("tripPlans.addToNext")
            Button("Save completed visits to Travel History") { saveHistory() }
                .disabled(!plan.stops.contains { $0.place != nil && completed[$0.id] != nil })
                .accessibilityIdentifier("tripPlans.saveHistory")
            if let historyID = savedTripID {
                NavigationLink { TimelineView(initialTripID: historyID) } label: { Label("Open Travel History", systemImage: "calendar") }
            }
            Button(plan.archived ? String(localized: "Restore plan") : String(localized: "Archive plan")) {
                var updated = plan; updated.archived.toggle()
                do { try TripPlanStore.save(updated, container: context.container, expected: revision) }
                catch { self.error = error.localizedDescription }
            }
            Button("Delete plan", role: .destructive) { deleting = true }
            if let success { Text(success).font(.caption).foregroundStyle(.secondary) }
        } footer: {
            Text("Only recorded visits enter Travel History. Archiving or deleting a plan keeps your places, visits and imported routes.")
        }
        .confirmationDialog("Delete this trip plan?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete plan", role: .destructive) {
                do { try TripPlanStore.delete(plan.id, container: context.container, expected: revision); dismiss() }
                catch { self.error = error.localizedDescription }
            }
        }
        .alert("Trip plan", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }
    private func addToNext() {
        do {
            try TripPlanLifecycle.addToNext(plan, expected: revision, marks: marks, includeReached: true)
            success = String(localized: "Destinations added to Next.")
        } catch { Log.app.error("Could not add itinerary destinations to Next"); self.error = error.localizedDescription }
    }
    private func saveHistory() {
        do {
            guard let visits = TripPlanLifecycle.completedVisits(for: plan, marks: marks) else { return }
            let saved = try SavedTripStore.shared.recordItineraryVisits(id: plan.id, stopIDs: visits.markIDs, title: plan.title,
                notes: plan.notes, startDate: visits.start, endDate: visits.end)
            historyID = saved.id; success = String(localized: "Completed visits saved to Travel History.")
            Log.app.info("Saved \(visits.markIDs.count, privacy: .public) completed itinerary visit(s) to Travel History")
        } catch { Log.app.error("Could not save itinerary visits to Travel History"); self.error = error.localizedDescription }
    }
}

struct TripPlanRecordVisit: View {
    let plan: TripPlan
    let revision: PersonalizationRevision
    let stop: TripPlanStop
    let completionDate: Date?
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @State private var date = Date.now
    @State private var confirming = false
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let date = completionDate {
                LabeledContent("Completed", value: date.formatted(date: .abbreviated, time: .omitted))
                Button("Reopen stop") { reopen() }
                    .accessibilityHint("Previously recorded visits stay on your map.")
            } else {
                Button(stop.place == nil ? String(localized: "Mark stop complete") : String(localized: "Record visit")) { confirming = true }
                    .accessibilityIdentifier("tripPlans.recordVisit.\(stop.id)")
            }
        }
            .sheet(isPresented: $confirming) {
                NavigationStack {
                    Form {
                        Text(verbatim: stop.title).font(.headline)
                        DatePicker("Visit date", selection: $date, in: ...Date.now, displayedComponents: .date)
                        if stop.place != nil {
                            Text("This records a visit to the linked destination and completes matching Next places. Existing visit dates are kept.")
                        }
                    }
                    .navigationTitle("Record visit")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { confirming = false } }
                        ToolbarItem(placement: .confirmationAction) { Button("Save") { recordVisit() }.accessibilityIdentifier("tripPlans.confirmVisit") }
                    }
                }
            }
            .alert("Could not record visit", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
    }
    private func recordVisit() {
        var updated = plan
        guard let day = updated.days.firstIndex(where: { $0.stops.contains { $0.id == stop.id } }),
              let index = updated.days[day].stops.firstIndex(where: { $0.id == stop.id }), date <= .now else { return }
        do {
            updated.days[day].stops[index].completedAt = date
            if let place = updated.days[day].stops[index].place {
                try marks.ensureMarkedAtomically(all: [place], .visited,
                    dateRange: MarkDateRange(start: date, end: date), completionDate: date,
                    tripPlanUpdate: TripPlanVisitUpdate(plan: updated, expected: revision))
            } else {
                try TripPlanStore.save(updated, container: context.container, expected: revision)
            }
            confirming = false
            Log.app.info("Recorded an itinerary stop without replacing prior visit dates")
        } catch {
            Log.app.error("Itinerary visit recording failed")
            self.error = error.localizedDescription
            confirming = false
        }
    }
    private func reopen() {
        var updated = plan
        guard let day = updated.days.firstIndex(where: { $0.stops.contains { $0.id == stop.id } }),
              let index = updated.days[day].stops.firstIndex(where: { $0.id == stop.id }) else { return }
        updated.days[day].stops[index].completedAt = nil
        updated.days[day].stops[index].followsPlaceVisit = false
        do { try TripPlanStore.save(updated, container: context.container, expected: revision) }
        catch { self.error = error.localizedDescription }
    }
}
#endif
