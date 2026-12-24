//
//  StampDetailView.swift
//  Mapsake
//
//  The raw stamp image (loaded on demand from the source library) plus its editable metadata: point
//  of entry, method, type, date, note, page, favorite, and which passport book it belongs to. Used
//  right after a scan (isNew, "Done" closes the flow) and when tapping a stamp on the wall / a
//  country story.
//

import SwiftUI
import SwiftData
import OSLog

struct StampDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let stamp: PassportStamp
    var isNew: Bool = false
    /// Provided by the scan flow to dismiss the whole sheet; nil when viewed standalone.
    var onFinish: (() -> Void)?

    @State private var image: ThumbnailImage?
    @State private var loadingImage = true
    @State private var showZoom = false
    @State private var pendingEdit: ThumbnailImage?   // image handed from the viewer's Edit button
    @State private var editItem: EditImageItem?       // drives the crop/rotate editor
    @State private var saveChoice: EditImageItem?     // drives the "how to save the edit" prompt
    @State private var pendingSave: ThumbnailImage?   // edit awaiting the save decision once the editor closes
    @State private var pointOfEntry: String

    struct EditImageItem: Identifiable { let id = UUID(); let image: ThumbnailImage }
    @State private var method: EntryMethod?
    @State private var type: StampType?
    @State private var hasDate: Bool
    @State private var date: Date
    @State private var note: String
    @State private var pageText: String
    @State private var favorite: Bool
    @State private var bookID: UUID?
    @State private var books: [PassportBook] = []
    @State private var showDeleteConfirm = false
    @State private var showBooks = false

    private var accent: Color { appState.accent }
    private let gaz = GazetteerService.shared

    init(stamp: PassportStamp, isNew: Bool = false, onFinish: (() -> Void)? = nil) {
        self.stamp = stamp
        self.isNew = isNew
        self.onFinish = onFinish
        _pointOfEntry = State(initialValue: stamp.pointOfEntryName ?? "")
        _method = State(initialValue: stamp.method)
        _type = State(initialValue: stamp.type)
        _hasDate = State(initialValue: stamp.entryDate != nil)
        _date = State(initialValue: stamp.entryDate ?? Date())
        _note = State(initialValue: stamp.note ?? "")
        // A new stamp prefills the page from the last one filed (back-to-back stamps share a page).
        _pageText = State(initialValue: stamp.pageNumber.map(String.init)
                          ?? (isNew ? (StampStore.lastUsedPage.map(String.init) ?? "") : ""))
        _favorite = State(initialValue: stamp.isFavorite)
        _bookID = State(initialValue: stamp.bookID)
    }

    private var countryName: String {
        PlaceNameLocalization.countryName(iso2: stamp.countryISO2)
    }

    var body: some View {
        Form {
            Section {
                imageView
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section("Country") {
                HStack {
                    Text(countryFlag(stamp.countryISO2))
                    Text(countryName)
                    Spacer()
                }
                .font(.headline)
            }
            Section("Details") {
                TextField("Point of entry", text: $pointOfEntry)
                Picker("Method", selection: $method) {
                    Text("Not set").tag(EntryMethod?.none)
                    ForEach(EntryMethod.allCases) { m in
                        Label(m.title, systemImage: m.symbol).tag(Optional(m))
                    }
                }
                Picker("Type", selection: $type) {
                    Text("Not set").tag(StampType?.none)
                    ForEach(StampType.allCases) { t in
                        Label(t.title, systemImage: t.symbol).tag(Optional(t))
                    }
                }
                Toggle(isOn: $hasDate) { type == .exit ? Text("Date of departure") : Text("Date of entry") }
                if hasDate {
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                }
                TextField("Note", text: $note, axis: .vertical)
                HStack {
                    Text("Page")
                    Spacer()
                    TextField("Page", text: $pageText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                }
                Toggle("Favorite", isOn: $favorite)
            }
            Section("Passport book") {
                Picker("Book", selection: $bookID) {
                    Text("None").tag(UUID?.none)
                    ForEach(books) { b in Text(b.name.isEmpty ? String(localized: "Untitled book") : b.name).tag(Optional(b.id)) }
                }
                Button { showBooks = true } label: {
                    Label("Manage books", systemImage: "books.vertical")
                }
            }
            Section {
                Button(role: .destructive) { showDeleteConfirm = true } label: {
                    Label("Delete stamp", systemImage: "trash")
                }
            } footer: {
                Text("Deleting the stamp here does not delete the photo from your library.")
            }
        }
        .navigationTitle(isNew ? Text("Stamp added") : Text("Stamp"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "Done" : "Save") { save(); finish() }
            }
        }
        .task {
            books = StampStore.books(in: context)
            await loadImage()
        }
        .confirmationDialog("Delete this stamp?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete stamp", role: .destructive) {
                StampStore.delete(stamp, in: context)
                finish()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your photo stays in your library.")
        }
        .fullScreenCover(isPresented: $showZoom, onDismiss: {
            if let img = pendingEdit { pendingEdit = nil; editItem = EditImageItem(image: img) }
        }) {
            SourcePhotoViewer(source: stamp.source, assetLocalID: stamp.assetLocalID,
                              assetCloudID: stamp.assetCloudID, cacheID: stamp.id,
                              onEdit: { img in pendingEdit = img; showZoom = false })
        }
        .fullScreenCover(item: $editItem, onDismiss: {
            // Decide AFTER the editor has fully dismissed: setting saveChoice in the same tick that
            // dismisses the cover silently fails (SwiftUI can't present a sheet mid-dismiss), so the
            // prompt never appeared and the edit was dropped.
            guard let edited = pendingSave else { return }
            pendingSave = nil
            if let def = StampEditSettings.defaultAction {   // honor a remembered choice
                Task { await applyEdit(edited, mode: def) }
            } else {
                saveChoice = EditImageItem(image: edited)    // else ask how to save
            }
        }) { item in
            ImageEditView(image: item.image, onCancel: { editItem = nil }) { edited in
                pendingSave = edited
                editItem = nil
            }
            .environment(appState)
        }
        .sheet(item: $saveChoice) { item in
            StampEditSaveOptionsView { mode, remember in
                saveChoice = nil
                if remember { StampEditSettings.defaultAction = mode }
                Task { await applyEdit(item.image, mode: mode) }
            }
            .environment(appState)
        }
        .sheet(isPresented: $showBooks, onDismiss: { books = StampStore.books(in: context) }) {
            ManagePassportBooksView().environment(appState)
        }
    }

    /// Persist a cropped / rotated / censored edit per the chosen action.
    private func applyEdit(_ edited: ThumbnailImage, mode: StampEditAction) async {
        #if !os(tvOS) && !APPCLIP && canImport(Photos)
        switch mode {
        case .overwrite:
            // Edit the original photo in place; fall back to a new copy if it can't be modified.
            if stamp.source == .photos, let lid = stamp.assetLocalID,
               await StampPhotoSaver.overwrite(localID: lid, with: edited) {
                StampEditStore.remove(stamp.id)
            } else {
                await saveNewCopy(edited)
            }
        case .newCopy:
            await saveNewCopy(edited)
        case .inAppOnly:
            StampEditStore.write(edited, for: stamp.id)   // local-only full-res overlay; original untouched
        }
        #else
        StampEditStore.write(edited, for: stamp.id)
        #endif
        StampThumbnailCache.write(edited, for: stamp.id)
        image = edited
        StampStore.save(stamp, in: context)
        NotificationCenter.default.post(name: .stampDidChange, object: stamp.id)   // refresh previews live
        Log.stamps.info("Edited stamp image \(stamp.id.uuidString, privacy: .public) (\(mode.rawValue, privacy: .public))")
    }

    #if !os(tvOS) && !APPCLIP && canImport(Photos)
    /// Save the edit as a new asset in the Mapsake Stamps album and repoint the stamp at it (original kept).
    private func saveNewCopy(_ edited: ThumbnailImage) async {
        if let newLocalID = await StampPhotoSaver.save(edited) {
            stamp.source = .photos
            stamp.assetLocalID = newLocalID
            stamp.assetCloudID = StampStore.cloudIdentifier(forLocalID: newLocalID)
        }
        StampEditStore.remove(stamp.id)   // a fresh saved copy supersedes any prior on-device-only edit
    }
    #endif

    @ViewBuilder
    private var imageView: some View {
        ZStack {
            Rectangle().fill(Color.black.opacity(0.04)).frame(height: 260)
            if let image {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 260)
                    .onTapGesture { showZoom = true }
            } else if loadingImage {
                ProgressView()
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo.badge.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Photo not available on this device.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func loadImage() async {
        loadingImage = true
        defer { loadingImage = false }
        if let full = await StampImageLoader.fullImage(for: stamp) {
            image = full
        } else {
            image = StampThumbnailCache.image(for: stamp.id)   // fall back to the cached thumbnail
        }
    }

    private func save() {
        stamp.pointOfEntryName = pointOfEntry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : pointOfEntry
        stamp.method = method
        stamp.type = type
        stamp.entryDate = hasDate ? date : nil
        stamp.note = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : note
        stamp.pageNumber = Int(pageText.trimmingCharacters(in: .whitespaces))
        if let page = stamp.pageNumber { StampStore.lastUsedPage = page }   // remember for the next stamp
        stamp.isFavorite = favorite
        stamp.bookID = bookID
        StampStore.save(stamp, in: context)
    }

    private func finish() {
        if let onFinish { onFinish() } else { dismiss() }
    }
}
