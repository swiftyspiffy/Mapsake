//
//  ManagePassportBooksView.swift
//  Mapsake
//
//  Create and edit the user's passport books (nickname, the scanned identity-page details + photo,
//  issuing country, validity dates, current flag, cover color). Stamps are filed under a book; the wall
//  groups by book. iOS / iPad / Mac only.
//

import SwiftUI
import SwiftData
import UIKit
import OSLog

struct ManagePassportBooksView: View {
    /// When true, opens straight into a new-book editor on appear (the gallery's "Add Passport Book").
    var startInNewEditor = false

    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var books: [PassportBook] = []
    @State private var editing: BookEdit?
    @State private var didAutoOpen = false
    @State private var pendingDelete: PassportBook?

    var body: some View {
        NavigationStack {
            List {
                if books.isEmpty {
                    ContentUnavailableView {
                        Label("No passport books", systemImage: "book.closed")
                    } description: {
                        Text("Add a passport book to file your stamps. Many travelers keep more than one over the years.")
                    } actions: {
                        Button("Add a passport book") { editing = BookEdit(book: nil) }
                    }
                    .listRowBackground(Color.clear)
                }
                ForEach(books) { book in
                    Button { editing = BookEdit(book: book) } label: { bookRow(book) }
                        .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    guard let i = offsets.first else { return }
                    pendingDelete = books[i]
                }
            }
            .confirmationDialog(
                "Delete this passport book?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { book in
                Button("Delete book", role: .destructive) {
                    StampStore.deleteBook(book, in: context)
                    reload()
                }
                Button("Cancel", role: .cancel) {
                    Log.stamps.debug("Cancelled deleting passport book \(book.id.uuidString, privacy: .public)")
                }
            } message: { _ in
                Text("Your stamps stay on the wall, unfiled. The scanned passport details are removed.")
            }
            .navigationTitle("Passport books")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editing = BookEdit(book: nil) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add a passport book")
                }
            }
            .sheet(item: $editing, onDismiss: reload) { edit in
                BookEditorView(book: edit.book)
            }
            .task {
                reload()
                if startInNewEditor && !didAutoOpen { didAutoOpen = true; editing = BookEdit(book: nil) }
            }
        }
    }

    private func bookRow(_ book: PassportBook) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(hexRGBA: book.cover.hex + "FF") ?? .gray)
                .frame(width: 34, height: 46)
                .overlay(Image(systemName: "globe").font(.caption2).foregroundStyle(.white.opacity(0.7)))
            VStack(alignment: .leading, spacing: 2) {
                Text(book.name.isEmpty ? String(localized: "Untitled book") : book.name).font(.headline)
                if let holder = book.holderName { Text(holder).font(.caption).foregroundStyle(.secondary) }
                if let v = validityText(book) { Text(v).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                if book.isCurrent {
                    Text("Current").font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(appState.accent.opacity(0.2), in: Capsule())
                        .foregroundStyle(appState.accent)
                }
                if book.isExpired {
                    Text("Expired").font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.red.opacity(0.15), in: Capsule())
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func validityText(_ book: PassportBook) -> String? {
        let df = Date.FormatStyle.dateTime.year()
        switch (book.validFrom, book.validTo) {
        case let (f?, t?): return "\(f.formatted(df)) – \(t.formatted(df))"
        case let (f?, nil): return String(localized: "From \(f.formatted(df))")
        case let (nil, t?): return String(localized: "Until \(t.formatted(df))")
        default: return nil
        }
    }

    private func reload() { books = StampStore.books(in: context) }

    struct BookEdit: Identifiable { let id = UUID(); let book: PassportBook? }
}

// MARK: - Editor

private struct BookEditorView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let book: PassportBook?

    @State private var bookID: UUID
    @State private var name: String
    @State private var issuingISO2: String?
    @State private var hasFrom: Bool
    @State private var fromDate: Date
    @State private var hasTo: Bool
    @State private var toDate: Date
    @State private var isCurrent: Bool
    @State private var cover: BookCover

    // Scanned identity-page fields.
    @State private var docType: String
    @State private var passportNumber: String
    @State private var surname: String
    @State private var givenNames: String
    @State private var nationalityISO2: String?
    @State private var hasDOB: Bool
    @State private var dob: Date
    @State private var placeOfBirth: String

    // Identity-page photo reference.
    @State private var photoSource: StampSource?
    @State private var photoLocalID: String?
    @State private var photoCloudID: String?
    @State private var photoImage: UIImage?

    @State private var pickerTarget: CountryTarget?
    @State private var showScan = false
    @State private var showPhoto = false

    private let gaz = GazetteerService.shared

    enum CountryTarget: Identifiable { case issuing, nationality; var id: Int { hashValue } }

    init(book: PassportBook?) {
        self.book = book
        _bookID = State(initialValue: book?.id ?? UUID())
        _name = State(initialValue: book?.name ?? "")
        _issuingISO2 = State(initialValue: book?.issuingCountryISO2)
        _hasFrom = State(initialValue: book?.validFrom != nil)
        _fromDate = State(initialValue: book?.validFrom ?? Date())
        _hasTo = State(initialValue: book?.validTo != nil)
        _toDate = State(initialValue: book?.validTo ?? Date())
        _isCurrent = State(initialValue: book?.isCurrent ?? false)
        _cover = State(initialValue: book?.cover ?? .navy)
        _docType = State(initialValue: book?.docType ?? "")
        _passportNumber = State(initialValue: book?.passportNumber ?? "")
        _surname = State(initialValue: book?.surname ?? "")
        _givenNames = State(initialValue: book?.givenNames ?? "")
        _nationalityISO2 = State(initialValue: book?.nationalityISO2)
        _hasDOB = State(initialValue: book?.dateOfBirth != nil)
        _dob = State(initialValue: book?.dateOfBirth ?? Date())
        _placeOfBirth = State(initialValue: book?.placeOfBirth ?? "")
        _photoSource = State(initialValue: book?.photoSource)
        _photoLocalID = State(initialValue: book?.photoAssetLocalID)
        _photoCloudID = State(initialValue: book?.photoAssetCloudID)
    }

    var body: some View {
        NavigationStack {
            Form {
                photoSection
                Section { TextField("Nickname (e.g. First passport)", text: $name) } header: { Text("Nickname") }
                identitySection
                countrySection
                validitySection
                Section { Toggle("Current passport", isOn: $isCurrent) }
                coverSection
            }
            .navigationTitle(book == nil ? Text("New book") : Text("Edit book"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .sheet(item: $pickerTarget) { target in
                BookCountryPicker { iso in
                    switch target {
                    case .issuing: issuingISO2 = iso
                    case .nationality: nationalityISO2 = iso
                    }
                    pickerTarget = nil
                }
            }
            .sheet(isPresented: $showScan) {
                PassportScanView { result, source, localID, cloudID, image in
                    applyScan(result, source: source, localID: localID, cloudID: cloudID, image: image)
                }
                .environment(appState)
            }
            .fullScreenCover(isPresented: $showPhoto) {
                SourcePhotoViewer(source: photoSource ?? .photos, assetLocalID: photoLocalID,
                                  assetCloudID: photoCloudID, cacheID: bookID)
            }
            .task {
                if photoImage == nil, let src = photoSource {
                    photoImage = await StampImageLoader.thumbnail(id: bookID, source: src,
                                                                  assetLocalID: photoLocalID, assetCloudID: photoCloudID)
                }
            }
        }
    }

    @ViewBuilder
    private var photoSection: some View {
        Section {
            if let photoImage {
                Button { showPhoto = true } label: {
                    Image(uiImage: photoImage).resizable().scaledToFit().frame(maxHeight: 200)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right.circle.fill")
                                .font(.title3).foregroundStyle(.white, .black.opacity(0.45)).padding(8)
                        }
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                .accessibilityLabel("View full photo")
            }
            Button { showScan = true } label: {
                Label(photoImage == nil ? "Scan passport page" : "Rescan passport page",
                      systemImage: "person.text.rectangle")
            }
        } footer: {
            Text("We read the details from the photo and keep only a reference to it in your library.")
        }
    }

    @ViewBuilder
    private var identitySection: some View {
        Section("Passport details") {
            TextField("Type", text: $docType)
            TextField("Passport number", text: $passportNumber)
            TextField("Surname", text: $surname)
            TextField("Given names", text: $givenNames)
            Toggle("Date of birth", isOn: $hasDOB)
            if hasDOB { DatePicker("Date of birth", selection: $dob, displayedComponents: .date).labelsHidden() }
            TextField("Place of birth", text: $placeOfBirth)
        }
    }

    @ViewBuilder
    private var countrySection: some View {
        Section("Country") {
            countryRow(title: String(localized: "Issuing country"), iso: issuingISO2) { pickerTarget = .issuing }
            if issuingISO2 != nil { Button("Clear", role: .destructive) { issuingISO2 = nil } }
            countryRow(title: String(localized: "Nationality"), iso: nationalityISO2) { pickerTarget = .nationality }
            if nationalityISO2 != nil { Button("Clear", role: .destructive) { nationalityISO2 = nil } }
        }
    }

    private func countryRow(title: String, iso: String?, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if let iso {
                    Text(countryFlag(iso)); Text(PlaceNameLocalization.countryName(iso2: iso)).foregroundStyle(.secondary)
                } else {
                    Text("None").foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder
    private var validitySection: some View {
        Section("Validity") {
            Toggle("Issued date", isOn: $hasFrom)
            if hasFrom { DatePicker("Issued", selection: $fromDate, displayedComponents: .date) }
            Toggle("Expires", isOn: $hasTo)
            if hasTo {
                DatePicker("Expires", selection: $toDate, displayedComponents: .date)
                HStack {
                    Text("Status")
                    Spacer()
                    let expired = toDate < .now
                    Label(expired ? "Expired" : "Valid", systemImage: expired ? "xmark.seal.fill" : "checkmark.seal.fill")
                        .foregroundStyle(expired ? .red : .green).font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    @ViewBuilder
    private var coverSection: some View {
        Section("Cover") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(BookCover.allCases) { c in
                        Button { cover = c } label: {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color(hexRGBA: c.hex + "FF") ?? .gray)
                                .frame(width: 44, height: 58)
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(appState.accent, lineWidth: cover == c ? 3 : 0))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    /// Fill the editor from a scan, only overwriting a field when the scan actually found it.
    private func applyScan(_ r: PassportScanResult, source: StampSource, localID: String?, cloudID: String?, image: UIImage) {
        if let v = r.docType { docType = v }
        if let v = r.passportNumber { passportNumber = v }
        if let v = r.surname { surname = v }
        if let v = r.givenNames { givenNames = v }
        if let v = r.issuingISO2 { issuingISO2 = v }
        if let v = r.nationalityISO2 { nationalityISO2 = v }
        if let v = r.dateOfBirth { hasDOB = true; dob = v }
        if let v = r.placeOfBirth { placeOfBirth = v }
        if let v = r.dateOfIssue { hasFrom = true; fromDate = v }
        if let v = r.dateOfExpiration { hasTo = true; toDate = v }
        photoSource = source; photoLocalID = localID; photoCloudID = cloudID
        StampThumbnailCache.write(image, for: bookID)
        photoImage = image
        if name.trimmingCharacters(in: .whitespaces).isEmpty, let iso = issuingISO2,
           !iso.isEmpty {
            name = String(localized: "\(PlaceNameLocalization.countryName(iso2: iso)) passport")
        }
    }

    private func trimmed(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private func save() {
        if isCurrent { for b in StampStore.books(in: context) where b.id != bookID { b.isCurrent = false } }
        let target = book ?? {
            let b = PassportBook(id: bookID)
            context.insert(b)
            return b
        }()
        target.name = name
        target.issuingCountryISO2 = issuingISO2
        target.validFrom = hasFrom ? fromDate : nil
        target.validTo = hasTo ? toDate : nil
        target.isCurrent = isCurrent
        target.cover = cover
        target.docType = trimmed(docType)
        target.passportNumber = trimmed(passportNumber)
        target.surname = trimmed(surname)
        target.givenNames = trimmed(givenNames)
        target.nationalityISO2 = nationalityISO2
        target.dateOfBirth = hasDOB ? dob : nil
        target.placeOfBirth = trimmed(placeOfBirth)
        target.photoSource = photoSource
        target.photoAssetLocalID = photoLocalID
        target.photoAssetCloudID = photoCloudID
        target.updatedAt = .now
        context.saveLogging()
        Log.stamps.info("Saved passport book \(book == nil ? "(new)" : "(edit)", privacy: .public)")
        dismiss()
    }
}

/// A small country-only search picker for the issuing country.
private struct BookCountryPicker: View {
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private let gaz = GazetteerService.shared

    private var results: [GazetteerPlace] {
        guard query.count >= 1 else { return [] }
        return gaz.search(query, limit: 30).filter { $0.kind == .country }
    }

    var body: some View {
        NavigationStack {
            List(results) { place in
                Button { onPick(normalizedISO2(place.rawID)) } label: {
                    HStack { Text(countryFlag(place.rawID)); Text(place.localizedName) }
                }
            }
            .searchable(text: $query, prompt: "Country")
            .navigationTitle("Issuing country")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } } }
        }
    }
}
