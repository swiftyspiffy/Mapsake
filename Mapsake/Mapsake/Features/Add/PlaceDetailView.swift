//
//  PlaceDetailView.swift
//  Mapsake
//
//  A single place: mini-map, the three lens toggles, and editable dates + notes
//  for each lens it's marked in. Reached from search, browse, and the Record list.
//

import SwiftUI
import MapKit
import OSLog

/// Navigation intent for a gazetteer place: drill into children, or open its detail.
enum PlaceNav: Hashable {
    case browse(GazetteerPlace)
    case detail(GazetteerPlace)
    case savedMark(GazetteerPlace, id: UUID, status: TravelStatus)
}

struct PlaceDetailView: View {
    let place: GazetteerPlace
    private let preferredMarkID: UUID?
    private let preferredStatus: TravelStatus?
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @State private var userData = PhotoLibraryUserStore.shared
    @State private var editingLocationNote = false
    @State private var showRating = false

    init(place: GazetteerPlace, preferredMarkID: UUID? = nil,
         preferredStatus: TravelStatus? = nil) {
        self.place = place
        self.preferredMarkID = preferredMarkID
        self.preferredStatus = preferredStatus
    }

    private var markedStatuses: [TravelStatus] {
        marks.statuses(for: place).filter { status in
            status != preferredStatus || resolvedMark(for: status) != nil
        }
    }
    private var locationContext: PhotoLocationContext { PhotoLocationContext(place: place) }
    private var legacyNote: String? {
        markedStatuses.compactMap { resolvedMark(for: $0)?.note }.first
    }
    private var displayName: String {
        guard let preferredStatus,
              let mark = resolvedMark(for: preferredStatus) else { return place.localizedName }
        return mark.localizedName
    }

    var body: some View {
        List {
            if let lat = place.latitude, let lon = place.longitude {
                Section {
                    Map(initialPosition: .region(MKCoordinateRegion(
                        center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                        span: MKCoordinateSpan(latitudeDelta: 6, longitudeDelta: 6)
                    ))) {
                        Marker(displayName, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
                    }
                    .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
                    .frame(height: 200)
                    .listRowInsets(EdgeInsets())
                    .allowsHitTesting(false)
                }
            }

            Section {
                if !place.localizedSubtitle.isEmpty {
                    LabeledContent(place.kind.title, value: place.localizedSubtitle)
                } else {
                    Text(place.kind.title).foregroundStyle(.secondary)
                }
            }

            Section("Location note") {
                Button { editingLocationNote = true } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "note.text").foregroundStyle(appState.accent).frame(width: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            if let note = userData.locationNote(for: locationContext) ?? legacyNote {
                                Text(note).foregroundStyle(.primary).lineLimit(4)
                                Text("Tap to edit").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Add a note about \(place.localizedName)").foregroundStyle(.primary)
                                Text("Private and searchable in Photo Explorer")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }

            Section("Mark as") {
                ForEach(TravelStatus.allCases) { status in
                    statusToggle(status)
                }
            }

            ForEach(markedStatuses) { status in
                if let mark = resolvedMark(for: status) {
                    Section(detailsTitle(status)) {
                        MarkDetailEditor(mark: mark).id(mark.id)
                    }
                }
            }
        }
        .onAppear { RecentDestinationStore.shared.remember(place) }
        .navigationTitle(displayName)
        .navigationBarTitleDisplayMode(.inline)
        .recordFlowDoneToolbar()
        .toolbar {
            if [.airport, .city, .region, .country].contains(place.kind) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showRating = true } label: { Image(systemName: "star.bubble") }
                        .accessibilityLabel("Rate this place").accessibilityIdentifier("place.rating")
                }
            }
        }
        .sheet(isPresented: $showRating) {
            PlaceRatingView(name: displayName, kind: place.kind, placeID: place.rawID)
                .environment(appState).environment(marks)
        }
        .sheet(isPresented: $editingLocationNote) {
            LocationNoteEditor(location: locationContext, fallbackNote: legacyNote)
        }
    }

    /// Per-lens section header ("Visited details") so each language reads grammatically.
    private func detailsTitle(_ status: TravelStatus) -> LocalizedStringKey {
        switch status {
        case .visited: "Visited details"
        case .lived: "Lived details"
        case .next: "Next details"
        }
    }

    private func statusToggle(_ status: TravelStatus) -> some View {
        let selectedOccurrence = status == preferredStatus ? resolvedMark(for: status) : nil
        let on = status == preferredStatus ? selectedOccurrence != nil : marks.isMarked(place, status)
        let accent = appState.accent(for: status)
        return Button {
            withAnimation(.snappy) {
                if status == preferredStatus {
                    if let selectedOccurrence { marks.delete(selectedOccurrence) }
                } else {
                    marks.toggle(place, status)
                }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: status.systemImage)
                    .foregroundStyle(on ? accent : .secondary)
                    .frame(width: 24)
                Text(status.localizedTitle)
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? accent : Color.secondary.opacity(0.4))
                    .contentTransition(.symbolEffect(.replace))
                    .scaleEffect(on ? 1.08 : 1)
                    .animation(.spring(response: 0.3, dampingFraction: 0.55), value: on)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(status == preferredStatus && selectedOccurrence == nil)
        .mapsakeSensoryFeedback(.impact(weight: .light), trigger: on) { _, now in now }
    }

    private func resolvedMark(for status: TravelStatus) -> PlaceMark? {
        marks.mark(
            for: place,
            status: status,
            preferredID: status == preferredStatus ? preferredMarkID : nil
        )
    }
}

enum PlaceDateRangeEditing {
    /// A fresh End picker should open on the Start date the user just chose. Once the user has
    /// deliberately edited End, preserve it unless moving Start beyond it would make the range invalid.
    nonisolated static func endAfterStartChange(
        currentEnd: Date, newStart: Date, userEditedEnd: Bool
    ) -> Date {
        !userEditedEnd || currentEnd < newStart ? newStart : currentEnd
    }
}

/// Inline editor for one mark's optional dates + note. Drafts stay local until Save succeeds, so
/// autosave or a CloudKit export can never observe a half-edited place.
struct MarkDetailEditor: View {
    let mark: PlaceMark
    let onSaved: (() -> Void)?
    @Environment(MarkController.self) private var marks
    @State private var hasDates: Bool
    @State private var draftStart: Date
    @State private var draftEnd: Date
    @State private var endDateWasEdited: Bool
    @State private var draftName: String
    @State private var draftNote: String
    @FocusState private var editingDays: Bool
    @State private var overrideText: String
    @State private var useVisitDates: Bool
    @State private var saveError: String?
    @State private var didSave = false
    @State private var showAddVisit = false
    @State private var draftRecovery = PersonalDraftController()
    private var sourceData: Data? {
        EditorDraftSource.data(PlaceDetailsSource(name: mark.name, note: mark.note, start: mark.startDate,
            end: mark.endDate, days: mark.dayCountOverride, updatedAt: mark.updatedAt))
    }
    private var draftValue: Binding<PlaceDetailsDraft> {
        Binding(get: { PlaceDetailsDraft(name: draftName, note: draftNote, start: draftStart, end: draftEnd,
            hasDates: hasDates, days: manualCount ?? automaticCount, usesOverride: !overrideText.isEmpty,
            useVisitDates: useVisitDates, overrideText: overrideText) },
            set: { draftName = $0.name; draftNote = $0.note; draftStart = $0.start; draftEnd = $0.end
                hasDates = $0.hasDates
                overrideText = $0.overrideText ?? ($0.usesOverride ? String($0.days) : "")
                useVisitDates = $0.useVisitDates ?? ($0.hasDates && ($0.start != mark.startDate || mark.hasVisitRange))
                didSave = false })
    }

    init(mark: PlaceMark, onSaved: (() -> Void)? = nil) {
        self.mark = mark
        self.onSaved = onSaved
        let start = mark.startDate ?? .now
        _hasDates = State(initialValue: mark.startDate != nil)
        _draftStart = State(initialValue: start)
        _draftEnd = State(initialValue: max(start, mark.endDate ?? start))
        _endDateWasEdited = State(initialValue: mark.endDate != nil)
        _draftName = State(initialValue: mark.name)
        _draftNote = State(initialValue: mark.note ?? "")
        _overrideText = State(initialValue: mark.dayCountOverride.map(String.init) ?? "")
        _useVisitDates = State(initialValue: mark.hasVisitRange)
    }

    private var manualCount: Int? { Int(overrideText) }
    private var evidence: [Date] {
        mark.generatedVisitDays == nil ? mark.presenceDays : []
    }
    private var automaticCount: Int {
        hasDates && useVisitDates
            ? VisitDuration.count(from: draftStart, through: draftEnd)
            : VisitDuration.distinctDays(evidence)
    }
    private func selectDates() {
        editingDays = false
        useVisitDates = hasDates
        overrideText = ""
        didSave = false
    }

    private var datesChanged: Bool {
        hasDates != (mark.startDate != nil) || (hasDates &&
            (draftStart != mark.startDate || draftEnd != (mark.endDate ?? mark.startDate)
                || useVisitDates != mark.hasVisitRange))
    }

    private var changed: Bool {
        let normalizedName = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNote = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalizedName != mark.name
            || datesChanged
            || normalizedNote != (mark.note ?? "")
            || manualCount != mark.dayCountOverride
    }

    private var detectedVisits: [RecordVisitWindow] {
        RecordVisitProjection.windows(for: mark)
    }

    var body: some View {
        // Keep the form and draft controller together. A List can otherwise create separate
        // hosts for the rows, including the one that prepares the draft and the Save button.
        VStack(alignment: .leading, spacing: 16) {
            TextField("Display name", text: $draftName)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .onChange(of: draftName) { _, _ in didSave = false }
                .accessibilityIdentifier("placeDetails.displayName")

            if mark.photoCount > 0 {
                NavigationLink {
                    PlacePhotosGridView(mark: mark)
                } label: {
                    LabeledContent("Photos", value: "\(mark.photoCount)")
                }
            }

            if detectedVisits.count > 1 {
                DisclosureGroup {
                    ForEach(Array(detectedVisits.enumerated()), id: \.offset) { _, visit in
                        LabeledContent {
                            Text(visitDateText(visit))
                        } label: {
                            Image(systemName: "calendar")
                        }
                    }
                    Text("Mapsake found separate visits from your photo dates. Travel History shows them separately without changing your saved place.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } label: {
                    Label("\(detectedVisits.count) detected visits", systemImage: "calendar.badge.clock")
                }
            }

            Divider()
            Toggle("Add dates", isOn: Binding(get: { hasDates }, set: {
                hasDates = $0
                selectDates()
            }))
            .accessibilityIdentifier("placeDetails.hasDates")
            if hasDates {
                DatePicker("Start", selection: Binding(get: { draftStart }, set: { value in
                    draftStart = value
                    draftEnd = PlaceDateRangeEditing.endAfterStartChange(
                        currentEnd: draftEnd, newStart: value, userEditedEnd: endDateWasEdited)
                    selectDates()
                }), displayedComponents: .date)
                    .accessibilityIdentifier("placeDetails.startDate")
                DatePicker("End", selection: Binding(get: { draftEnd }, set: {
                    draftEnd = $0
                    endDateWasEdited = true
                    selectDates()
                }), in: draftStart..., displayedComponents: .date)
                    .accessibilityIdentifier("placeDetails.endDate")
            }
            durationEditor
            if mark.status != .next {
                Button {
                    showAddVisit = true
                } label: {
                    Label("Add another visit", systemImage: "calendar.badge.plus")
                }
                .accessibilityIdentifier("placeDetails.addVisit")
                .sheet(isPresented: $showAddVisit) {
                    AddVisitSheet(mark: mark)
                }
            }
            Divider()
            TextField("Notes", text: $draftNote, axis: .vertical)
                .lineLimit(1...4)
                .onChange(of: draftNote) { _, _ in didSave = false }

            Button {
                save()
            } label: {
                Label(didSave ? "Saved" : "Save details",
                      systemImage: didSave ? "checkmark.circle.fill" : "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Theme.controlForeground)
            .disabled(!changed || !draftRecovery.canSave || draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("placeDetails.save")
            .alert("Couldn’t save this place", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) {
                Button("OK") { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
        }
        .padding(.vertical, 6)
        .buttonStyle(.borderless)
        .editorDraft(draftValue, key: "editor.place.\(mark.id)", source: sourceData,
                     controller: draftRecovery, inlineRecovery: true) { draft in
            [draft.name, draft.note, draft.hasDates ? PlacesDateRange.string(draft.start, draft.end) ?? "" : "",
             String(localized: "\(draft.days) days")]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    @ViewBuilder private var durationEditor: some View {
        LabeledContent("Days spent") {
            TextField("Days spent", text: Binding(get: { overrideText }, set: { input in
                guard input.allSatisfy({ $0.wholeNumberValue != nil }) else { return }
                let digits = input.compactMap(\.wholeNumberValue).map(String.init).joined()
                guard digits.isEmpty || (Int(digits).map { (0...365_000).contains($0) } ?? false) else { return }
                overrideText = digits
                didSave = false
            }), prompt: Text("\(automaticCount)"))
            .keyboardType(.numberPad)
            .focused($editingDays)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 126)
            .accessibilityIdentifier("placeDetails.days")
        }
        .contentShape(Rectangle())
        .onTapGesture { editingDays = true }
        if manualCount != nil {
            Label("Manual", systemImage: "pencil").font(.footnote).foregroundStyle(.secondary)
        } else if hasDates && useVisitDates {
            VisitDurationPreview(start: draftStart, end: draftEnd)
        } else if !evidence.isEmpty {
            Label("Days from imports", systemImage: "calendar").font(.footnote).foregroundStyle(.secondary)
        }
        if hasDates && (!useVisitDates || manualCount != nil) {
            Button("Use visit dates") { selectDates() }
                .accessibilityIdentifier("placeDetails.useDates")
        }
        if !evidence.isEmpty, useVisitDates || manualCount != nil {
            Button("Reset to \(VisitDuration.distinctDays(evidence)) from imports") {
                editingDays = false
                if let start = evidence.min(), let end = evidence.max() {
                    draftStart = start
                    draftEnd = end
                    hasDates = true
                    endDateWasEdited = true
                }
                useVisitDates = false
                overrideText = ""
                didSave = false
            }
            .font(.footnote)
            .accessibilityIdentifier("placeDetails.useEvidence")
        }
    }

    private func visitDateText(_ visit: RecordVisitWindow) -> String {
        if Calendar.current.isDate(visit.start, inSameDayAs: visit.end) {
            return visit.start.formatted(date: .abbreviated, time: .omitted)
        }
        return "\(visit.start.formatted(date: .abbreviated, time: .omitted)) – \(visit.end.formatted(date: .abbreviated, time: .omitted))"
    }

    private func save() {
        editingDays = false
        draftRecovery.capture(draftValue.wrappedValue)
        guard draftRecovery.matchesSource(sourceData) else { return }
        let note = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try marks.updateDetails(
                markID: mark.id,
                startDate: hasDates ? draftStart : nil,
                endDate: hasDates ? draftEnd : nil,
                note: note,
                dayCountOverride: manualCount,
                displayName: draftName,
                useVisitDates: datesChanged ? hasDates && useVisitDates : nil
            )
            endDateWasEdited = hasDates
            didSave = true
            draftRecovery.acceptSource(sourceData)
            draftRecovery.checkpoint(draftValue.wrappedValue)
            onSaved?()
            Log.marks.info("Saved manual details for \(mark.name, privacy: .public)")
        } catch {
            saveError = error.localizedDescription
            Log.marks.error("Could not save manual details: \(error.localizedDescription, privacy: .public)")
        }
    }
}

struct VisitDurationPreview: View {
    let start: Date
    let end: Date

    var body: some View {
        let days = VisitDuration.count(from: start, through: end)
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: start)
        let components = calendar.dateComponents([.month, .day], from: first,
            to: calendar.date(byAdding: .day, value: days, to: first) ?? end)
        HStack {
            Image(systemName: "calendar")
            if (components.month ?? 0) > 0, let duration = formatted(components) {
                Text(verbatim: duration + " · " + String(localized: "\(days) days"))
            } else {
                Text("\(days) days")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("placeDetails.duration")
    }

    private func formatted(_ components: DateComponents) -> String? {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.month, .day]
        formatter.unitsStyle = .full
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: components)
    }
}

private struct AddVisitSheet: View {
    let mark: PlaceMark
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    @State private var startDate = Date.now
    @State private var endDate = Date.now
    @State private var editedEnd = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Start", selection: $startDate, displayedComponents: .date)
                        .onChange(of: startDate) { _, value in
                            endDate = PlaceDateRangeEditing.endAfterStartChange(
                                currentEnd: endDate, newStart: value, userEditedEnd: editedEnd)
                        }
                    DatePicker("End", selection: Binding(get: { endDate }, set: {
                        endDate = $0
                        editedEnd = true
                    }), in: startDate..., displayedComponents: .date)
                    VisitDurationPreview(start: startDate, end: endDate)
                } footer: {
                    Text("This creates a separate visit in Travel History. Your existing dates, notes, photos, and place record are not changed.")
                }
            }
            .navigationTitle("Another visit to \(mark.localizedName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { addVisit() }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("placeDetails.addVisit.confirm")
                }
            }
            .alert("Couldn’t add visit", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func addVisit() {
        do {
            try marks.addVisit(to: mark.id, startDate: startDate, endDate: endDate)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// The actual photos that put a place on your map, as a grid. Loads the same contributors the place
/// inspector uses, so it works for both local Photos and Immich (thumbnails fetched over the network).
struct PlacePhotosGridView: View {
    let mark: PlaceMark
    @State private var forensics: LocaleForensicsResult?
    @State private var loading = true

    var body: some View {
        ScrollView {
            if loading {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            } else if let f = forensics, !f.photos.isEmpty {
                let shown = Array(f.photos.prefix(300))
                PhotoGrid(assetIDs: shown.map(\.assetID),
                          metas: Dictionary(uniqueKeysWithValues: shown.map { ($0.assetID, $0.meta) }),
                          placeName: mark.name,
                          locationContext: PhotoLocationContext(mark: mark),
                          thumbSize: 110)
                    .padding(12)
                if f.photos.count > 300 {
                    Text("Showing the 300 most recent of \(f.photos.count).")
                        .font(.caption).foregroundStyle(.secondary).padding(.bottom)
                }
            } else {
                ContentUnavailableView("No photos to show", systemImage: "photo.on.rectangle.angled",
                                       description: Text(mark.source == .manual
                                                         ? "You added this place by hand. Import your photos to see what you captured here."
                                                         : "We couldn't find cached photos for this place."))
                    .padding(.top, 40)
            }
        }
        .navigationTitle("Photos")
        .navigationBarTitleDisplayMode(.inline)
        .background(Theme.background)
        .animation(.easeInOut(duration: 0.25), value: loading)
        .task {
            loading = true
            await Task.yield()
            forensics = await LocaleForensics.contributors(to: mark)
            loading = false
            Log.imports.info("Place photos grid: \(mark.name, privacy: .public) -> \(forensics?.photos.count ?? 0) photos")
        }
    }
}

private struct PlaceDetailsDraft: Codable, Equatable {
    var name: String
    var note: String
    var start: Date
    var end: Date
    var hasDates: Bool
    var days: Int
    var usesOverride: Bool
    var useVisitDates: Bool?
    var overrideText: String?
}

private struct PlaceDetailsSource: Codable {
    var name: String
    var note: String?
    var start: Date?
    var end: Date?
    var days: Int?
    var updatedAt: Date
}
