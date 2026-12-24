//
//  StampReviewView.swift
//  Mapsake
//
//  After OCR, the user confirms which country a stamp belongs to. We show the raw image, the ranked
//  candidate countries (tap to pick), a manual country search as a fallback, the lens, and the parsed
//  date. Confirming marks the country (MarkController) and creates the PassportStamp referencing the
//  source image, then pushes the detail screen for optional metadata.
//

import SwiftUI
import SwiftData
import OSLog

struct StampReviewView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context

    @State private var review: PendingReview
    /// Called with the created stamp so the flow can push its detail editor.
    var onConfirmed: (PassportStamp) -> Void
    /// Dismisses the whole scan flow.
    var onFinish: () -> Void

    @State private var selectedISO2: String?
    /// A manually chosen place (country / region / city / airport). When it is finer than a country we
    /// deduce the rest of the chain at confirm time (mark it + its ancestors, set the point of entry,
    /// and infer plane for an airport).
    @State private var manualPlace: GazetteerPlace?
    @State private var lens: TravelStatus = .visited
    @State private var date: Date
    @State private var hasDate: Bool
    @State private var showSearch = false
    /// Whether this stamp is a departure (exit) rather than an arrival (entry); drives the date label and
    /// the stamp's type.
    @State private var departing = false
    /// How the traveler crossed the border, editable; seeded from the match (plane via an airport) and
    /// reset when the country/place selection changes.
    @State private var method: EntryMethod?
    /// The country -> region -> city -> airport chain implied by the current selection, recomputed when it
    /// changes. Drives the "entry point" breakdown and the places marked on confirm.
    @State private var chain = EntryChain()
    @State private var draftRecovery = PersonalDraftController()
    @State private var imageData: Data
    @State private var restoringDraft = false
    @State private var saveFailed = false
    private var editorValue: Binding<StampReviewDraft> {
        Binding(get: { StampReviewDraft(image: imageData,
            match: review.match, source: review.source, localID: review.assetLocalID, cloudID: review.assetCloudID,
            iso: selectedISO2, place: manualPlace, lens: lens, date: date, hasDate: hasDate, departing: departing, method: method) },
            set: {
                restoringDraft = true
                if let image = UIImage(data: $0.image) {
                    imageData = $0.image
                    review = PendingReview(image: image, match: $0.match, source: $0.source,
                        assetLocalID: $0.localID, assetCloudID: $0.cloudID)
                }
                selectedISO2 = $0.iso; manualPlace = $0.place; lens = $0.lens; date = $0.date
                hasDate = $0.hasDate; departing = $0.departing; method = $0.method; rebuildChain()
                Task { await Task.yield(); restoringDraft = false }
            })
    }

    private var accent: Color { appState.accent }
    private let gaz = GazetteerService.shared

    init(review: PendingReview, onConfirmed: @escaping (PassportStamp) -> Void, onFinish: @escaping () -> Void) {
        _review = State(initialValue: review)
        _imageData = State(initialValue: review.image.jpegData(compressionQuality: 0.9) ?? Data())
        self.onConfirmed = onConfirmed
        self.onFinish = onFinish
        let automaticISO2 = StampMatcher.automaticCountryISO2(in: review.match)
        _selectedISO2 = State(initialValue: automaticISO2)
        _date = State(initialValue: review.match.date ?? Date())
        _hasDate = State(initialValue: review.match.date != nil)
        let automatic = automaticISO2.flatMap { iso in
            review.match.candidates.first { $0.countryISO2 == iso }
        }
        _method = State(initialValue: automatic?.pointOfEntry?.kind == .airport
            ? .plane : automatic?.method)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                stampImage
                countrySection
                entryPointSection
                directionSection
                methodSection
                lensSection
                dateSection
            }
            .padding()
            .frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle("Confirm stamp")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { confirmBar }
        .sheet(isPresented: $showSearch) {
            StampCountrySearchView { place in
                let iso = place.kind == .country ? place.rawID : (place.countryISO2 ?? "")
                guard !iso.isEmpty else { return }
                selectedISO2 = normalizedISO2(iso)
                manualPlace = place
                showSearch = false
            }
        }
        .alert("Could not save", isPresented: $saveFailed) { Button("OK") {} }
        .editorDraft(editorValue, key: "editor.stamp.review", controller: draftRecovery, save: confirm) {
            ($0.iso ?? "") + " · " + $0.date.formatted(date: .abbreviated, time: .omitted)
        }
        .task { selectionChanged() }
        .onChange(of: selectedISO2) { if !restoringDraft { selectionChanged() } }
        .onChange(of: manualPlace) { if !restoringDraft { selectionChanged() } }
        .onChange(of: method) { rebuildChain() }
    }

    /// The matched candidate for the chosen country, if any.
    private var currentCandidate: StampCandidate? {
        selectedISO2.flatMap { iso in review.match.candidates.first { $0.countryISO2 == iso } }
    }

    /// The most specific place the user settled on: a manual region/city/airport pick, else the matched
    /// candidate's point of entry. nil when only a country is known.
    private var granularPlace: GazetteerPlace? {
        if let mp = manualPlace, mp.kind != .country { return mp }
        return currentCandidate?.pointOfEntry
    }

    /// Re-seed the method from the new selection, then rebuild the place chain.
    private func selectionChanged() {
        if let mp = manualPlace, mp.kind != .country {
            method = mp.kind == .airport ? .plane : nil
        } else {
            method = currentCandidate?.pointOfEntry?.kind == .airport ? .plane : currentCandidate?.method
        }
        rebuildChain()
    }

    private func rebuildChain() {
        chain = StampMatcher.resolveChain(iso2: selectedISO2 ?? "", poe: granularPlace, byPlane: method == .plane)
    }

    private var stampImage: some View {
        Image(uiImage: review.image)
            .resizable().scaledToFit()
            .frame(maxHeight: 240)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.hairline))
    }

    @ViewBuilder
    private var countrySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Which country?").font(.headline)
            if review.match.candidates.isEmpty {
                Text("We couldn't read the country. Choose it below.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if selectedISO2 == nil {
                Text("The scan was uncertain. Choose a suggestion or search so an unclear stamp never adds the wrong country.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            // Candidate chips + a manually chosen country (if not already a candidate).
            let extras: [String] = {
                guard let sel = selectedISO2,
                      !review.match.candidates.contains(where: { $0.countryISO2 == sel }) else { return [] }
                return [sel]
            }()
            FlowChips(candidates: review.match.candidates, extraISO2: extras,
                      selected: selectedISO2, accent: accent) { iso in
                selectedISO2 = iso
                manualPlace = nil
            }
            Button { showSearch = true } label: {
                Label("Choose a country, region, city, or airport", systemImage: "magnifyingglass")
                    .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The deduced region / city / airport for the chosen country (the country itself is the chip above).
    /// Only shown when at least one finer level is known.
    @ViewBuilder
    private var entryPointSection: some View {
        let levels: [GazetteerPlace] = [chain.region, chain.city, chain.airport].compactMap { $0 }
        if !levels.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Point of entry/departure").font(.headline)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(levels) { place in
                        Label {
                            Text(place.localizedName)
                        } icon: {
                            Image(systemName: place.kind.systemImage).foregroundStyle(accent)
                        }
                        .font(.subheadline)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var directionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Arriving or departing").font(.headline)
            Picker("Arriving or departing", selection: $departing) {
                Text("Arriving").tag(false)
                Text("Departing").tag(true)
            }
            .pickerStyle(.segmented)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var methodSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                (departing ? Text("How you departed") : Text("How you arrived")).font(.headline)
                Spacer()
                Picker(departing ? "How you departed" : "How you arrived", selection: $method) {
                    Text("Not set").tag(EntryMethod?.none)
                    ForEach(EntryMethod.allCases) { m in
                        Label(m.title, systemImage: m.symbol).tag(Optional(m))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(Theme.controlTint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lensSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add to").font(.headline)
            Picker("Add to", selection: $lens) {
                ForEach(TravelStatus.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $hasDate) {
                (departing ? Text("Date of departure") : Text("Date of entry")).font(.headline)
            }
            if hasDate {
                DatePicker(departing ? "Date of departure" : "Date of entry",
                           selection: $date, in: ...Date(), displayedComponents: .date)
                    .labelsHidden()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var confirmBar: some View {
        Button { confirm() } label: {
            Text("Add stamp")
                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(selectedISO2 == nil ? Color.gray.opacity(0.4) : accent,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundStyle(.white)
        }
        .buttonStyle(.pressable)
        .disabled(selectedISO2 == nil)
        .padding(.horizontal).padding(.bottom, 10)
        .frame(maxWidth: 520).frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
    }

    private func confirm() {
        draftRecovery.capture(editorValue.wrappedValue)
        guard draftRecovery.canSave, let iso = selectedISO2, let country = gaz.country(iso2: iso) else { return }

        // Mark the whole deduced chain (airport / city / region / country); ensureMarked(all:) dedupes and
        // cascades each up to its parents, so picking an airport records its region + country too.
        marks.ensureMarked(all: chain.places + [country], lens, visitDate: hasDate ? date : nil)
        let finest = chain.finest ?? country
        let markID = marks.mark(for: finest, status: lens)?.id

        // The point of entry names the finest physical crossing: the airport if known, else the city.
        let poe = chain.airport ?? chain.city
        let entryDate = hasDate ? date : nil
        let bookID = StampStore.suggestedBook(for: entryDate, in: context)?.id

        let stamp = StampStore.create(
            countryISO2: iso,
            gazetteerID: finest.rawID,
            placeMarkID: markID,
            source: review.source,
            assetLocalID: review.assetLocalID,
            assetCloudID: review.assetCloudID,
            pointOfEntryName: poe?.name,
            pointOfEntryGazetteerID: poe?.rawID,
            method: method,
            type: departing ? .exit : .entry,
            entryDate: entryDate,
            note: nil,
            bookID: bookID,
            ocrText: review.match.rawText,
            in: context,
            thumbnail: review.image)
        Log.stamps.info("Confirmed stamp for \(iso, privacy: .public) (poe \(poe?.name ?? "none", privacy: .public), method \(method?.rawValue ?? "none", privacy: .public)) in \(self.lens.rawValue, privacy: .public)")
        do { try context.save() } catch {
            context.delete(stamp)
            StampThumbnailCache.remove(stamp.id)
            saveFailed = true
            Log.stamps.error("Stamp could not be saved; keeping the review draft")
            return
        }
        draftRecovery.complete()
        onConfirmed(stamp)
    }
}

// MARK: - Candidate chips

private struct FlowChips: View {
    let candidates: [StampCandidate]
    let extraISO2: [String]
    let selected: String?
    let accent: Color
    let onTap: (String) -> Void

    private var rows: [(iso: String, name: String)] {
        var out = candidates.map { (iso: $0.countryISO2, name: $0.countryName) }
        let gaz = GazetteerService.shared
        for iso in extraISO2 where !out.contains(where: { $0.iso == iso }) {
            out.append((iso: iso, name: PlaceNameLocalization.countryName(iso2: iso)))
        }
        return out
    }

    var body: some View {
        WrapHStack(spacing: 8) {
            ForEach(rows, id: \.iso) { row in
                Button { onTap(row.iso) } label: {
                    HStack(spacing: 6) {
                        Text(countryFlag(row.iso))
                        Text(row.name).lineLimit(1)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(selected == row.iso ? accent : Color.secondary.opacity(0.15),
                                in: Capsule())
                    .foregroundStyle(selected == row.iso ? .white : Theme.text)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A minimal wrapping HStack (chips flow to new lines). Kept local to the stamp UI.
private struct WrapHStack: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            sub.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Manual country search (fallback)

private struct StampCountrySearchView: View {
    /// The chosen place at whatever level the user picked (country / region / city / airport); the
    /// caller deduces the rest of the chain (country, point of entry, method) from its kind.
    let onPick: (GazetteerPlace) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private let gaz = GazetteerService.shared

    private var results: [GazetteerPlace] {
        guard query.count >= 2 else { return [] }
        return gaz.search(query, limit: 30).filter { $0.countryISO2 != nil || $0.kind == .country }
    }

    var body: some View {
        NavigationStack {
            List(results) { place in
                Button { onPick(place) } label: {
                    HStack {
                        Text(countryFlag(place.kind == .country ? place.rawID : (place.countryISO2 ?? "")))
                        VStack(alignment: .leading) {
                            Text(place.localizedName)
                            if !place.localizedSubtitle.isEmpty {
                                Text(place.localizedSubtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: place.kind.systemImage).font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }
            .searchable(text: $query, prompt: "Country, region, city, or airport")
            .navigationTitle("Choose a place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } } }
        }
    }
}

struct StampReviewDraft: Codable, Equatable {
    var image: Data
    var match: StampMatch
    var source: StampSource
    var localID: String?
    var cloudID: String?
    var iso: String?
    var place: GazetteerPlace?
    var lens: TravelStatus
    var date: Date
    var hasDate: Bool
    var departing: Bool
    var method: EntryMethod?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.image == rhs.image && lhs.match.rawText == rhs.match.rawText && lhs.source == rhs.source
            && lhs.localID == rhs.localID && lhs.cloudID == rhs.cloudID && lhs.iso == rhs.iso
            && lhs.place == rhs.place && lhs.lens == rhs.lens && lhs.date == rhs.date
            && lhs.hasDate == rhs.hasDate && lhs.departing == rhs.departing && lhs.method == rhs.method
    }
}
