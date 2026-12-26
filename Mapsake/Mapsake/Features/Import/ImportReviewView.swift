//
//  ImportReviewView.swift
//  Mapsake
//
//  Stage 2: "Here's what we found." A country timeline with flags + date ranges,
//  each editable (Stage 3 date sheet) or removable, then "Reveal my map."
//

import SwiftUI
import SwiftData

struct ImportReviewView: View {
    @Bindable var model: ImportModel
    var onReveal: () -> Void
    var onClose: () -> Void

    @Environment(\.modelContext) private var context
    @State private var editIndex: Int?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            RadialGradient(colors: [Color.orange.opacity(0.22), .clear],
                           center: .top, startRadius: 5, endRadius: 380)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                            .frame(width: 40, height: 40).background(.white.opacity(0.12), in: Circle())
                    }.accessibilityIdentifier("import.review.cancel")
                }
                Text(model.routesOnlyBackupReview ? "Imported Routes" : "Here's what we found.\nEdit or add your countries")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .allowsTightening(true)
                    .padding(.top, 4)
                Group {
                    if !model.tripItGroups.isEmpty {
                        Text("TripIt itineraries")
                    } else if model.routesOnlyBackupReview {
                        Text("Restore routes from this backup without adding places.")
                    } else {
                        Text("\(model.countryVisits.count) countries logged on your map")
                    }
                }.font(.subheadline).foregroundStyle(.orange).padding(.top, 8)

                if let summary = model.airbnbSummary {
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }

                if model.resolvedImportLocations > 0 {
                    Label("Coordinates found for \(model.resolvedImportLocations) places", systemImage: "location.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.top, 10)
                }
                if model.unresolvedImportLocations > 0 {
                    Label("\(model.unresolvedImportLocations) place names could not be matched to a map pin", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.yellow)
                        .padding(.top, 6)
                }

                if let summary = model.backupMergeSummary {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Safe restore preview", systemImage: "checkmark.shield.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(.green)
                        Text("\(summary.inserted) new • \(summary.additiveUpdates) additive • \(summary.recoveredConflicts) recovered conflicts • \(summary.unchanged) unchanged")
                            .font(.caption2).foregroundStyle(.secondary)
                        Text("Existing non-empty values will not be overwritten.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(.top, 8)
                    .accessibilityIdentifier("backup.safeMergePreview")
                }

                ScrollView {
                    VStack(spacing: 0) {
                        if !model.tripItGroups.isEmpty {
                            TripItReview(groups: model.reviewedTripItGroups, skipped: model.tripItSkipped)
                        }
                        if let log = model.flightLog, !log.stops.isEmpty {
                            FlightStopReview(log: log, model: model)
                        }
                        ForEach(Array(model.countryVisits.enumerated()), id: \.element.id) { index, visit in
                            CountryReviewRow(
                                visit: visit,
                                isLast: index == model.countryVisits.count - 1,
                                onEdit: model.tripItGroups.isEmpty ? { editIndex = index } : nil,
                                onDelete: { model.countryVisits.removeAll { $0.id == visit.id } }
                            )
                        }
                    }
                    .padding(.top, 18)
                    .padding(.bottom, 110)
                }
                .mapsakeSensoryFeedback(.impact(weight: .light), trigger: model.countryVisits.count)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            Button(action: onReveal) {
                Label(model.reviewActionTitle, systemImage: "map")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(.orange, in: Capsule())
                    .foregroundStyle(.black)
            }
            .disabled(model.updatingFlights || (!model.tripItGroups.isEmpty && model.countryVisits.isEmpty))
            .accessibilityIdentifier("import.review.confirm")
            .buttonStyle(.pressableSoft)
            .mapsakeSensoryFeedback(.impact(weight: .medium), trigger: model.phase)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .task { await model.restoreFlights(in: context) }
        .sheet(isPresented: Binding(get: { editIndex != nil }, set: { if !$0 { editIndex = nil } })) {
            if let i = editIndex, i < model.countryVisits.count {
                EditDatesSheet(visit: $model.countryVisits[i])
                    .presentationDetents([.medium])
                    // Sheets don't inherit the cover's forced dark scheme; without this the white
                    // pill text sits on a white system sheet.
                    .preferredColorScheme(.dark)
            }
        }
    }
}

private struct TripItReview: View {
    let groups: [SavedTrip]
    let skipped: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if skipped > 0 {
                Label("Skipped or unlocated items: \(skipped)", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.yellow)
            }
            DisclosureGroup {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: group.title).font(.headline)
                            if let start = group.startDate, let end = group.endDate {
                                HStack {
                                    Text(start, style: .date)
                                    if end > start {
                                        Image(systemName: "arrow.right").accessibilityHidden(true)
                                        Text(end, style: .date)
                                    }
                                    if start > Date.now { Text("Next").foregroundStyle(.orange) }
                                }.font(.caption)
                            }
                            if !group.notes.isEmpty {
                                Text(verbatim: group.notes).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }.padding(.top, 8)
            } label: {
                Label("Review trips (\(groups.count))", systemImage: "suitcase")
            }
            .accessibilityIdentifier("import.tripit.itineraries")
            Text("Import your TripIt history on this device. Future stops go to Next.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.bottom, 14)
    }
}

private struct CountryReviewRow: View {
    let visit: CountryVisit
    let isLast: Bool
    var onEdit: (() -> Void)?
    var onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Dashed timeline rail with a pin.
            VStack(spacing: 0) {
                Image(systemName: "mappin.circle.fill")
                    .font(.body)
                    .foregroundStyle(.orange)
                if !isLast {
                    Rectangle()
                        .fill(.orange.opacity(0.4))
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 22)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(visit.flag).font(.system(size: 26))
                    Text(visit.name).font(.headline).foregroundStyle(.white)
                    Spacer()
                }
                .padding(10)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))

                HStack(spacing: 10) {
                    Image(systemName: "calendar").font(.caption).foregroundStyle(.secondary)
                    Text(visit.dateText).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(action: onDelete) { Image(systemName: "trash").foregroundStyle(.red) }
                        .accessibilityLabel(Text("Remove"))
                    if let onEdit {
                        Button(action: onEdit) { Image(systemName: "pencil").foregroundStyle(.orange) }
                            .accessibilityLabel(Text("Edit"))
                    }
                }
                .padding(.bottom, 14)
            }
        }
    }
}

/// Stage 3: edit a country's FROM / TO dates.
private struct EditDatesSheet: View {
    @Binding var visit: CountryVisit
    @Environment(\.dismiss) private var dismiss
    @State private var editingEnd = false

    private var from: Binding<Date> {
        Binding(get: { visit.startDate ?? .now }, set: { visit.startDate = $0 })
    }
    private var to: Binding<Date> {
        Binding(get: { visit.endDate ?? visit.startDate ?? .now }, set: { visit.endDate = $0 })
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Text(visit.flag).font(.title)
                Text(visit.name).font(.title3.weight(.semibold))
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(.bordered).tint(.gray)
            }

            HStack(spacing: 10) {
                datePill(label: from.wrappedValue.formatted(.dateTime.month(.abbreviated).day().year()),
                         selected: !editingEnd) { editingEnd = false }
                Text("to").foregroundStyle(.secondary)
                datePill(label: to.wrappedValue.formatted(.dateTime.month(.abbreviated).day().year()),
                         selected: editingEnd) { editingEnd = true }
            }

            DatePicker("", selection: editingEnd ? to : from, displayedComponents: .date)
                .datePickerStyle(.wheel)
                .labelsHidden()

            Button { dismiss() } label: {
                Text("Done").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
                    .background(.orange, in: RoundedRectangle(cornerRadius: 12)).foregroundStyle(.black)
            }
        }
        .padding()
        .onAppear { if visit.startDate == nil { visit.startDate = .now; visit.endDate = .now } }
    }

    private func datePill(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(selected ? Color.clear : Color.white.opacity(0.08), in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? .orange : .clear, lineWidth: 1.5))
                .foregroundStyle(.white)
        }
    }
}

private struct FlightStopReview: View {
    let log: FlightLog
    let model: ImportModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Flight connections", systemImage: "airplane").font(.headline)
            Text("Connections add only the airport. Choose Visit if you left the airport.")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(log.stops) { stop in
                Divider()
                HStack {
                    VStack(alignment: .leading) {
                        Text(stop.route).font(.headline)
                        if let date = stop.inbound.arrival {
                            Text(date, style: .date)
                            if let times = stop.times { Text(times) }
                        }
                    }.font(.caption)
                    Spacer()
                    Picker("Stop", selection: Binding(get: { stop.choice }, set: { choice in
                        var changed = log
                        guard let i = changed.stops.firstIndex(where: { $0.id == stop.id }) else { return }
                        changed.stops[i].choice = choice
                        Task { await model.updateFlights(changed) }
                    })) {
                        ForEach(FlightLog.Choice.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.labelsHidden().tint(.orange)
                }
            }
        }
        .padding().background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .disabled(model.updatingFlights)
    }
}
