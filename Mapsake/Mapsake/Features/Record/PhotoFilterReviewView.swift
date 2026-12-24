import SwiftUI

struct PhotoFilterReview: Identifiable {
    let id = UUID()
    let fingerprint: Int
    let marksRevision: UInt
    let additions: [String]
    let removals: [String]
    let cloudSafe: Bool

    static func build(derivation: ImportEngine.PhotoMarkDerivation, settings: PhotoFilterConfiguration,
                      marks: [PlaceMark], preservesSharedEvidence: Bool,
                      fingerprint: Int, marksRevision: UInt) -> Self {
        let remaining = Set(derivation.filtered.map { "\($0.kind.rawValue):\($0.gazetteerID)" })
        let known = Set(marks.filter { $0.status == .visited }.map { "\($0.kindRaw):\($0.gazetteerID ?? "")" })
        let additions = derivation.filtered.filter { !known.contains("\($0.kind.rawValue):\($0.gazetteerID)") }
            .map { $0.name + " · " + $0.kind.title }
        var removals: [String] = []
        for mark in marks where mark.source != .manual {
            let key = "\(mark.kindRaw):\(mark.gazetteerID ?? "")"
            let iso = mark.countryISO2.map(normalizedISO2(_:))
            let continent = mark.continentCode ?? iso.flatMap { GazetteerService.shared.continentByISO2[$0] }
            let exact = settings.blacklist[key] != nil
            let byCountry = iso.map { settings.blacklist["country:\($0)"] != nil } ?? false
            let byContinent = continent.map { settings.blacklist["continent:\($0)"] != nil } ?? false
            let prunedPhoto = !preservesSharedEvidence && mark.source == .photo && !remaining.contains(key)
            if exact || byCountry || byContinent || prunedPhoto {
                var label = mark.localizedName + " · " + mark.kind.title + " · " + mark.status.title
                if let dates = PlacesDateRange.string(mark.startDate, mark.endDate) { label += " · " + dates }
                removals.append(label)
            }
        }
        return Self(fingerprint: fingerprint, marksRevision: marksRevision,
                    additions: additions.sorted(), removals: removals.sorted(), cloudSafe: preservesSharedEvidence)
    }
}

struct PhotoFilterReviewView: View {
    let review: PhotoFilterReview
    let apply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Added places", value: review.additions.count.formatted())
                    LabeledContent("Removed places", value: review.removals.count.formatted())
                    Text("Manual places are kept. Photo totals and detected dates may also change.")
                        .font(.callout).foregroundStyle(.secondary)
                    if review.cloudSafe {
                        Text("Places supported by photos on other iCloud devices are kept unless explicitly excluded.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Section("Added places") {
                    ForEach(Array(review.additions.enumerated()), id: \.offset) { _, name in Text(verbatim: name) }
                }
                Section("Removed places") {
                    ForEach(Array(review.removals.enumerated()), id: \.offset) { _, name in Text(verbatim: name) }
                }
            }
            .navigationTitle("Preview changes")
                .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply", action: apply).accessibilityIdentifier("photoFilters.apply")
                }
            }
        }
    }
}
