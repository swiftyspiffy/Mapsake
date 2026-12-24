#if !os(tvOS) && !APPCLIP
import SwiftUI
import SwiftData

struct BulkStampEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PassportStamp.createdAt, order: .reverse) private var stamps: [PassportStamp]
    @Query private var books: [PassportBook]
    @State private var selected = Set<UUID>()
    @State private var query = ""
    @State private var country: String?
    @State private var bookMode = 0
    @State private var bookID: UUID?
    @State private var dateMode = 0
    @State private var date = Date.now
    @State private var review: BulkStampEdit.Plan?
    @State private var error: String?
    private var filtered: [PassportStamp] {
        stamps.filter { query.isEmpty || PlaceNameLocalization.countryName(iso2: $0.countryISO2).localizedStandardContains(query)
            || ($0.pointOfEntryName?.localizedStandardContains(query) ?? false)
            || ($0.entryDate?.formatted(date: .abbreviated, time: .omitted).localizedStandardContains(query) ?? false) }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Country", selection: $country) {
                        Text("Keep current country").tag(nil as String?)
                        ForEach(GazetteerService.shared.countries().sorted { $0.localizedName < $1.localizedName }) { place in
                            Text(place.localizedName).tag(Optional(place.rawID))
                        }
                    }
                    Picker("Passport book", selection: $bookMode) {
                        Text("Keep current assignment").tag(0)
                        Text("Assign a book").tag(1)
                        Text("Remove book assignment").tag(2)
                    }
                    if bookMode == 1 {
                        Picker("Assign a book", selection: $bookID) {
                            Text("Choose a book").tag(nil as UUID?)
                            ForEach(books) { book in Text(book.name).tag(Optional(book.id)) }
                        }
                    }
                    Picker("Stamp date", selection: $dateMode) {
                        Text("Keep current date").tag(0)
                        Text("Set a date").tag(1)
                        Text("Clear date").tag(2)
                    }
                    if dateMode == 1 { DatePicker("Stamp date", selection: $date, displayedComponents: .date) }
                } header: { Text("Changes") } footer: {
                    Text("Country changes clear the stamp's old location links. Your map, source photos, crop, notes, OCR and passport book details stay unchanged.")
                }
                Section {
                    TextField("Find stamps by country, place or date", text: $query)
                    Button(filtered.count > 1000 ? String(localized: "Select first 1,000 matches") : String(localized: "Select matching stamps")) {
                        selected.formUnion(filtered.filter { !selected.contains($0.id) }.prefix(max(0, 1000 - selected.count)).map(\.id))
                    }
                    Button("Clear selection") { selected.removeAll() }.disabled(selected.isEmpty)
                    ForEach(filtered) { stamp in
                        Button {
                            if selected.contains(stamp.id) { selected.remove(stamp.id) }
                            else if selected.count < 1000 { selected.insert(stamp.id) }
                        } label: {
                            HStack(spacing: 12) {
                                StampThumb(stamp: stamp, size: 52).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(PlaceNameLocalization.countryName(iso2: stamp.countryISO2)).foregroundStyle(.primary)
                                    if let name = stamp.pointOfEntryName { Text(name).font(.caption).foregroundStyle(.secondary) }
                                    if let date = stamp.entryDate { Text(date, style: .date).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                Image(systemName: selected.contains(stamp.id) ? "checkmark.circle.fill" : "circle")
                            }.frame(minHeight: 52).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                          .accessibilityAddTraits(selected.contains(stamp.id) ? .isSelected : [])
                          .accessibilityIdentifier("stamps.bulk.select.\(stamp.id.uuidString)")
                    }
                } header: { Text("Selected stamps: \(selected.count)") }
                  footer: { Text("Select up to 1,000 stamps. Selection stays selected when you change the search. Review every affected stamp before saving.") }
            }
            .navigationTitle("Edit stamp metadata")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Review changes") {
                        do {
                            review = try BulkStampEdit.plan(ids: selected, stamps: stamps, books: books,
                                changes: .init(countryISO2: country, replacesBook: bookMode != 0,
                                    bookID: bookMode == 1 ? bookID : nil, replacesDate: dateMode != 0,
                                    entryDate: dateMode == 1 ? date : nil))
                        } catch { self.error = error.localizedDescription }
                    }.disabled(selected.isEmpty || bookMode == 1 && bookID == nil)
                     .accessibilityIdentifier("stamps.bulk.review")
                }
            }
            .sheet(item: $review) { plan in
                BulkStampReviewView(plan: plan, books: books) { dismiss() }
            }
            .alert("Couldn't save changes", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
    }
}

private struct BulkStampReviewView: View {
    let plan: BulkStampEdit.Plan
    let books: [PassportBook]
    let onSaved: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var saved = false
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Selected stamps: \(plan.before.count)")
                    Text("Stamps that will change: \(plan.changedCount)")
                } footer: { Text("Only these metadata changes will be saved. You can undo this edit from Change History.") }
                ForEach(plan.before.indices, id: \.self) { index in
                    let before = plan.before[index], after = plan.after[index]
                    Section {
                        LabeledContent("Before", value: summary(before))
                        LabeledContent("After", value: summary(after))
                    }
                }
            }
            .navigationTitle("Review stamp changes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Back") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save changes") {
                        do { try BulkStampEdit.commit(plan, container: context.container); saved = true; onSaved() }
                        catch { self.error = error.localizedDescription }
                    }.disabled(saved).accessibilityIdentifier("stamps.bulk.save")
                }
            }
            .alert("Couldn't save changes", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
    }
    private func summary(_ value: StampMetadataRevision) -> String {
        let book = value.bookID.map { id in books.first { $0.id == id }?.name ?? String(localized: "Unavailable book") }
            ?? String(localized: "Unfiled")
        let date = value.entryDate?.formatted(date: .abbreviated, time: .omitted) ?? String(localized: "No date")
        let location = value.pointOfEntryName ?? String(localized: "No matched location")
        return [PlaceNameLocalization.countryName(iso2: value.countryISO2), book, date, location].joined(separator: " · ")
    }
}
#endif
