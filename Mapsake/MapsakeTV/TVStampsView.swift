import SwiftUI
import SwiftData
import Photos

struct TVBooksView: View {
    @Query(sort: \PassportBook.validFrom, order: .reverse) private var books: [PassportBook]
    var body: some View {
        TVPage(title: "Passport books") {
            LazyVGrid(columns: TVDesign.columns, spacing: 40) {
                ForEach(books) { book in
                    NavigationLink { TVStampsView(bookID: book.id) } label: {
                        VStack(spacing: 26) {
                            Image(systemName: "globe.americas.fill").font(.system(size: 100, weight: .thin))
                            Text(verbatim: book.name).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                            if let country = book.issuingCountryISO2 { Text(verbatim: PlaceNameLocalization.countryName(iso2: country)).font(.title3) }
                            Text(verbatim: tvDateRange(book.validFrom, book.validTo)).font(.body)
                            if book.isCurrent { Text("Current passport").font(.headline) }
                        }
                        .foregroundStyle(Color(red: 0.93, green: 0.8, blue: 0.5))
                        .padding(36).frame(maxWidth: .infinity, minHeight: 420)
                        .background(Color(hexRGBA: book.cover.hex + "FF") ?? .indigo, in: RoundedRectangle(cornerRadius: 22))
                        .overlay { RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.15), lineWidth: 2).padding(14) }
                    }.buttonStyle(.card)
                }
            }
            if books.isEmpty { TVEmptyState(title: "No passport books", message: "Add a passport book on your iPhone, iPad, or Mac.", icon: "books.vertical") }
        }
    }
}

struct TVStampsView: View {
    @Query(sort: \PassportStamp.entryDate, order: .reverse) private var stamps: [PassportStamp]
    var country: String? = nil
    var bookID: UUID? = nil
    @State private var favorites = false
    @State private var search = ""
    private var items: [PassportStamp] {
        stamps.filter {
            (country == nil || normalizedISO2($0.countryISO2) == country)
            && (bookID == nil || $0.bookID == bookID)
            && (!favorites || $0.isFavorite)
            && (search.isEmpty || ($0.pointOfEntryName ?? "").localizedStandardContains(search)
                || PlaceNameLocalization.countryName(iso2: $0.countryISO2).localizedStandardContains(search))
        }
    }
    var body: some View {
        TVPage(title: "Passport stamps") {
            Toggle("Favorites", isOn: $favorites)
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                ForEach(items) { stamp in
                    NavigationLink { TVStampDetailView(stamp: stamp) } label: {
                        TVTile(title: "\(countryFlag(stamp.countryISO2)) \(PlaceNameLocalization.countryName(iso2: stamp.countryISO2))",
                               subtitle: [stamp.pointOfEntryName ?? "", tvDateRange(stamp.entryDate, nil),
                                          stamp.pageNumber.map { String(localized: "Page \($0)") } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                               icon: stamp.type?.symbol ?? "seal.fill", color: .indigo)
                    }.buttonStyle(.card)
                }
            }
            if items.isEmpty { TVEmptyState(title: "No passport stamps", message: "Add passport stamps on your iPhone, iPad, or Mac.", icon: "seal") }
        }.searchable(text: $search, prompt: "Search stamps")
    }
}

struct TVStampDetailView: View {
    @Environment(TVPhotoLibrary.self) private var media
    let stamp: PassportStamp
    @State private var imageID: String?
    @State private var loading = false
    @State private var attempted = false
    @State private var showSourceConfirmation = false
    @State private var fullScreen = false
    var body: some View {
        TVPage(title: "Passport stamp", subtitle: PlaceNameLocalization.countryName(iso2: stamp.countryISO2)) {
            if let imageID, media.authorized {
                Button { fullScreen = true } label: {
                    TVPhotoImage(assetID: imageID, fullSize: true).frame(height: 500)
                }.buttonStyle(.card)
            } else {
                Image(systemName: "seal.fill").font(.system(size: 120)).foregroundStyle(.indigo)
                    .frame(maxWidth: .infinity, minHeight: 300)
            }
            if let name = stamp.pointOfEntryName { Text(verbatim: name).font(.largeTitle) }
            HStack(spacing: 30) {
                if let type = stamp.type { Label(type.title, systemImage: type.symbol) }
                if let method = stamp.method { Label(method.title, systemImage: method.symbol) }
                if let date = stamp.entryDate { Text(date, format: .dateTime.month().day().year()) }
            }.font(.title3)
            if let note = stamp.note { Text(verbatim: note).font(.title3).fixedSize(horizontal: false, vertical: true) }
            if stamp.source == .photos || stamp.source == .immich && ImmichConfig.isConfigured {
                if loading { ProgressView() }
                Button("View source photo") { showSourceConfirmation = true }
                if attempted && imageID == nil { Text("The source photo is unavailable on this Apple TV.").foregroundStyle(.secondary) }
            } else {
                Text("This image is stored with an external photo provider. View it on a device connected to that provider.")
                    .font(.title3).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("View source photo?", isPresented: $showSourceConfirmation, titleVisibility: .visible) {
            Button("Continue") {
                Task {
                    loading = true
                    defer { loading = false; attempted = true }
                    if stamp.source == .photos {
                        if !media.photosAuthorized { await media.requestAccess() }
                        imageID = await media.resolve(cloudID: stamp.assetCloudID)
                    } else if let id = stamp.assetLocalID, id.hasPrefix("immich:"), media.canView(id) {
                        imageID = id
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Edits saved only on another device are not available here. The source photo may contain details you censored on that device.")
        }
        .fullScreenCover(isPresented: $fullScreen) {
            if let imageID {
                TVPhotoViewer(photos: [TVPhoto(id: imageID, date: stamp.entryDate, country: stamp.countryISO2,
                    latitude: nil, longitude: nil, favorite: stamp.isFavorite, width: 0, height: 0)], initialID: imageID)
            }
        }
        .onChange(of: media.revision) { imageID = nil; fullScreen = false; attempted = false }
    }
}
