import SwiftUI
import Photos
import CoreLocation
import Observation
import OSLog
import ImageIO
import Synchronization

nonisolated struct TVPhoto: Identifiable, Hashable, Sendable {
    let id: String
    let date: Date?
    let country: String?
    let latitude: Double?
    let longitude: Double?
    let favorite: Bool
    let width: Int
    let height: Int
}

nonisolated struct TVPhotoAlbum: Identifiable, Sendable {
    let id: String
    let title: String
    let assetIDs: Set<String>
}

nonisolated struct TVPhotoScan: Sendable {
    var failure: String?
    var remoteAssets: [ImmichLocatedAsset] = []
    var excludedLocalIDs = Set<String>()
    var albums: [TVPhotoAlbum] = []
    var photos: [TVPhoto] = []
    var records: [PhotoSearchRecord] = []
    var metadata: [String: PhotoMeta] = [:]
    var collections: [PhotoSmartCollection] = []
}

@MainActor @Observable
final class TVPhotoLibrary: NSObject, PHPhotoLibraryChangeObserver {
    private(set) var failure: String?
    private var remoteCache: [ImmichLocatedAsset]?
    private var remoteIdentity: String?
    private var remoteLoaded: Date?
    private(set) var albums: [TVPhotoAlbum] = []
    private(set) var photos: [TVPhoto] = []
    private(set) var records: [PhotoSearchRecord] = []
    private(set) var collections: [PhotoSmartCollection] = []
    private(set) var savedSearches: [PhotoSavedSearch] = []
    private(set) var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    private(set) var loading = false
    private(set) var revision = 0
    private var generation = 0
    private var observing = false
    private var exclusions = Set<String>()
    private var excludedLocalIDs = Set<String>()
    private var updatingPrivacy = false
    private var annotationData: [String: PhotoUserAnnotation] = [:]
    private var locationNotes: [String: String] = [:]
    private var excludeScreenshots = true
    private var excludeEdited = false
    private var disabledDevices = Set<String>()
    private var maximumAltitude: Double? = 6000
    private var maximumSpeed: Double? = 300 / 3.6
    private var signature: [String] = []
    private var metadataCache: [String: PhotoMeta] = [:]
    private var work: Task<TVPhotoScan, Never>?
    var photosAuthorized: Bool { status == .authorized || status == .limited }
    var authorized: Bool { photosAuthorized || ImmichConfig.isConfigured }

    func canView(_ id: String) -> Bool {
        guard !updatingPrivacy, !exclusions.contains(id), !excludedLocalIDs.contains(id) else { return false }
        return id.hasPrefix("immich:") ? ImmichConfig.isConfigured : photosAuthorized
    }

    func apply(_ records: [SyncedConfigurationRecord]) {
        let relevant = records.filter { $0.key.hasPrefix("photo-") || $0.key.hasPrefix("exclude-photo:") || $0.key == "settings:record" }
        let next = relevant.map { "\($0.id)|\($0.updatedAt.timeIntervalSince1970)|\($0.isDeleted)" }.sorted()
        guard signature != next else { return }
        signature = next
        generation += 1; work?.cancel(); work = nil
        updatingPrivacy = true
        let winners = Dictionary(grouping: relevant, by: \.key).values.compactMap { $0.sorted(by: TVReadModel.preferred).first }
        exclusions = Set(winners.filter { !$0.isDeleted && $0.key.hasPrefix("exclude-photo:") }
            .map { String($0.key.dropFirst("exclude-photo:".count)) })
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        annotationData = [:]; locationNotes = [:]; savedSearches = []
        for record in winners where !record.isDeleted {
            guard let payload = record.payload else { continue }
            if record.key.hasPrefix("photo-annotation:"), let value = try? decoder.decode(PhotoUserAnnotation.self, from: payload) {
                annotationData[String(record.key.dropFirst("photo-annotation:".count))] = value
            } else if record.key.hasPrefix("photo-location-note:"), let value = try? decoder.decode(String.self, from: payload) {
                locationNotes[String(record.key.dropFirst("photo-location-note:".count))] = value
            } else if record.key.hasPrefix("photo-saved-search:"), let value = try? decoder.decode(PhotoSavedSearch.self, from: payload) {
                savedSearches.append(value)
            }
        }
        savedSearches.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if let raw = winners.first(where: { $0.key == "settings:record" && !$0.isDeleted })?.payload,
           let record = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
            excludeScreenshots = record["excludeScreenshots"] as? Bool ?? true
            excludeEdited = record["excludeEdited"] as? Bool ?? false
            disabledDevices = Set(record["disabledDevices"] as? [String] ?? [])
            maximumAltitude = record["altitudeEnabled"] as? Bool == true ? record["maxAltitudeMeters"] as? Double : nil
            maximumSpeed = record["speedEnabled"] as? Bool == true ? record["maxSpeedMetersPerSec"] as? Double : nil
        } else if !winners.contains(where: { $0.key == "settings:record" && !$0.isDeleted }) {
            excludeScreenshots = true; excludeEdited = false; disabledDevices = []
            maximumAltitude = 6000; maximumSpeed = 300 / 3.6
        }
        // Remove old, potentially newly-excluded images before doing asynchronous work.
        photos = []; self.records = []; collections = []; albums = []; revision += 1
        Task { await refreshIfAuthorized() }
    }

    func requestAccess() async {
        Log.app.info("tvOS Photos: requesting user authorization")
        status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        await refreshIfAuthorized()
    }

    func clear() {
        generation += 1; work?.cancel(); work = nil
        remoteCache = nil; remoteIdentity = nil; remoteLoaded = nil; failure = nil
        excludedLocalIDs = []; updatingPrivacy = false
        photos = []; records = []; collections = []; albums = []; metadataCache = [:]; loading = false; revision += 1
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    func refreshIfAuthorized(forceRemote: Bool = false) async {
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard authorized else { clear(); return }
        if !photosAuthorized && photos.contains(where: { !$0.id.hasPrefix("immich:") }) {
            photos.removeAll { !$0.id.hasPrefix("immich:") }
            records.removeAll { !$0.id.hasPrefix("immich:") }
            albums = []; collections = PhotoSmartCollectionEngine.build(records); revision += 1
        }
        if photosAuthorized && !observing { PHPhotoLibrary.shared().register(self); observing = true }
        generation += 1
        let ticket = generation
        work?.cancel(); loading = true
        let excluded = exclusions, annotations = annotationData, notes = locationNotes, cached = metadataCache
        let screenshots = excludeScreenshots, edited = excludeEdited, disabled = disabledDevices
        let altitude = maximumAltitude, speed = maximumSpeed
        let photosAccess = photosAuthorized, client = ImmichConfig.client()
        let remote = !forceRemote && client?.checkpointIdentity == remoteIdentity
            && Date.now.timeIntervalSince(remoteLoaded ?? .distantPast) < 300 ? remoteCache : nil
        let fallbackRemote = client?.checkpointIdentity == remoteIdentity ? remoteCache : nil
        let task = Task.detached(priority: .utility) { () -> TVPhotoScan in
            CountryGeometryStore.shared.loadIfNeeded()
            var result = TVPhotoScan()
            var excludedLocal = Set(excluded.filter { $0.hasPrefix("immich:") })
            var localAnnotations = annotations.filter { $0.key.hasPrefix("immich:") }
            let options = PHFetchOptions()
            // PhotoKit otherwise omits images copied to the device through Finder/iTunes.
            options.includeAssetSourceTypes = [.typeUserLibrary, .typeiTunesSynced]
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            if photosAccess {
                let portable = excluded.union(annotations.keys).filter { $0.hasPrefix("photos:") }
                let clouds = portable.map { PHCloudIdentifier(stringValue: String($0.dropFirst(7))) }
                let mappings = PhotoIdentifierMapping.localIdentifiers(for: clouds)
                for cloud in clouds {
                    if case .success(let local)? = mappings[cloud] {
                        let portable = "photos:\(cloud.stringValue)"
                        if excluded.contains(portable) { excludedLocal.insert(local) }
                        if let annotation = annotations[portable] { localAnnotations[local] = annotation }
                    }
                }
                let assets = PHAsset.fetchAssets(with: options)
                result.photos.reserveCapacity(assets.count)
                for index in 0..<assets.count {
                    if Task.isCancelled { return TVPhotoScan() }
                    let asset = assets.object(at: index)
                    guard !excludedLocal.contains(asset.localIdentifier),
                          !(screenshots && asset.mediaSubtypes.contains(.photoScreenshot)) else { continue }
                    let isEdited = PHAssetResource.assetResources(for: asset).contains { $0.type == .adjustmentData }
                    if edited && isEdited { continue }
                    let location = asset.location
                    let assetAltitude = location.flatMap { $0.verticalAccuracy >= 0 ? $0.altitude : nil }
                    let assetSpeed = location.flatMap { $0.speed >= 0 ? $0.speed : nil }
                    if let altitude, let value = assetAltitude, value > altitude { continue }
                    if let speed, let value = assetSpeed, value > speed { continue }
                    let previous = cached[asset.localIdentifier]
                    let camera: String?
                    if previous?.modifiedAt == asset.modificationDate, previous != nil { camera = previous?.device }
                    else { camera = Self.camera(asset) }
                    if disabled.contains(camera ?? PhotoMeta.unknownDevice) { continue }
                    let coordinate = location?.coordinate
                    let country = coordinate.flatMap { CountryGeometryStore.shared.countryISO2Containing($0) }
                    let annotation = localAnnotations[asset.localIdentifier]
                    let favorite = asset.isFavorite || annotation?.generalFavorite == true || !(annotation?.favoriteLocations.isEmpty ?? true)
                    result.photos.append(TVPhoto(id: asset.localIdentifier, date: asset.creationDate, country: country,
                        latitude: coordinate?.latitude, longitude: coordinate?.longitude,
                        favorite: favorite, width: asset.pixelWidth, height: asset.pixelHeight))
                    if let coordinate {
                        result.metadata[asset.localIdentifier] = PhotoMeta(lat: coordinate.latitude, lon: coordinate.longitude,
                            date: asset.creationDate, device: camera, altitude: assetAltitude, speed: assetSpeed,
                            screenshot: asset.mediaSubtypes.contains(.photoScreenshot), edited: isEdited, modifiedAt: asset.modificationDate)
                    }
                    if asset.isFavorite {
                        var value = localAnnotations[asset.localIdentifier] ?? PhotoUserAnnotation()
                        value.generalFavorite = true
                        localAnnotations[asset.localIdentifier] = value
                    }
                }
            }
            if let client {
                let assets: [ImmichLocatedAsset]
                do {
                    if let remote { assets = remote }
                    else { assets = try await client.locatedAssets() }
                } catch {
                    if Task.isCancelled { return TVPhotoScan() }
                    assets = fallbackRemote ?? []
                    result.failure = error.localizedDescription
                    Log.immich.error("tvOS photo browsing failed: \(error.localizedDescription, privacy: .public)")
                }
                result.remoteAssets = assets
                for asset in assets {
                    if Task.isCancelled { return TVPhotoScan() }
                    let id = "immich:\(asset.id)"
                    guard !excludedLocal.contains(id), !disabled.contains(asset.device ?? PhotoMeta.unknownDevice) else { continue }
                    let annotation = localAnnotations[id]
                    let country = CountryGeometryStore.shared.countryISO2Containing(.init(latitude: asset.lat, longitude: asset.lon))
                    result.photos.append(TVPhoto(id: id, date: asset.date, country: country, latitude: asset.lat,
                        longitude: asset.lon, favorite: annotation?.generalFavorite == true || !(annotation?.favoriteLocations.isEmpty ?? true),
                        width: 0, height: 0))
                    result.metadata[id] = PhotoMeta(lat: asset.lat, lon: asset.lon, date: asset.date,
                        device: asset.device, altitude: nil, speed: nil, screenshot: false, edited: false)
                }
            }
            result.excludedLocalIDs = excludedLocal
            result.photos.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            guard !Task.isCancelled else { return TVPhotoScan() }
            result.records = PhotoSearchEngine.build(metadata: result.metadata,
                userData: PhotoLibraryBackup(photos: localAnnotations, locationNotes: notes), excludedAssetIDs: excludedLocal)
            result.collections = PhotoSmartCollectionEngine.build(result.records)
            // Only include authorized images that survived the user's synced exclusions and filters.
            let visibleIDs = Set(result.photos.map(\.id))
            var seenAlbums = Set<String>()
            for type: PHAssetCollectionType in photosAccess ? [.album, .smartAlbum] : [] {
                let albums = PHAssetCollection.fetchAssetCollections(with: type, subtype: .any, options: nil)
                for index in 0..<albums.count {
                    if Task.isCancelled { return TVPhotoScan() }
                    let album = albums.object(at: index)
                    guard seenAlbums.insert(album.localIdentifier).inserted else { continue }
                    let members = PHAsset.fetchAssets(in: album, options: options)
                    var identifiers = Set<String>()
                    members.enumerateObjects { asset, _, _ in
                        if visibleIDs.contains(asset.localIdentifier) { identifiers.insert(asset.localIdentifier) }
                    }
                    if !identifiers.isEmpty {
                        result.albums.append(TVPhotoAlbum(id: album.localIdentifier,
                            title: album.localizedTitle ?? String(localized: "Album"), assetIDs: identifiers))
                    }
                }
            }
            result.albums.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            return result
        }
        work = task
        var result = await task.value
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard ticket == generation, authorized else { if !authorized { clear() }; return }
        if !photosAuthorized {
            result.photos.removeAll { !$0.id.hasPrefix("immich:") }
            result.records.removeAll { !$0.id.hasPrefix("immich:") }
            result.metadata = result.metadata.filter { $0.key.hasPrefix("immich:") }
            result.albums = []; result.collections = PhotoSmartCollectionEngine.build(result.records)
        }
        excludedLocalIDs = result.excludedLocalIDs; updatingPrivacy = false
        photos = result.photos; records = result.records; collections = result.collections; albums = result.albums; metadataCache = result.metadata
        failure = result.failure
        if result.failure == nil { remoteCache = result.remoteAssets; remoteIdentity = client?.checkpointIdentity; remoteLoaded = .now }
        revision += 1; loading = false
        Log.app.info("tvOS Photos: indexed \(result.photos.count) authorized images")
    }

    nonisolated private static func camera(_ asset: PHAsset) -> String? {
        let value = Mutex<String?>(nil)
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false; options.isSynchronous = true; options.version = .original
        PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return }
            let model = PhotoDeviceMetadataResolver.model(fromImageProperties: properties)
            value.withLock { $0 = model }
        }
        return value.withLock { $0 }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in await self?.refreshIfAuthorized() }
    }

    func resolve(cloudID: String?) async -> String? {
        guard photosAuthorized, let cloudID, !exclusions.contains("photos:\(cloudID)") else { return nil }
        let ticket = generation
        let value: String? = await Task.detached(priority: .utility) {
            let cloud = PHCloudIdentifier(stringValue: cloudID)
            if case .success(let id)? = PhotoIdentifierMapping.localIdentifiers(for: [cloud])[cloud] { return id }
            return nil
        }.value
        guard ticket == generation, photosAuthorized, !exclusions.contains("photos:\(cloudID)") else { return nil }
        guard let value, canView(value) else { return nil }
        return value
    }
}

struct TVPhotoImage: View {
    @Environment(TVPhotoLibrary.self) private var media
    let assetID: String
    var fullSize = false
    @State private var image: UIImage?
    @State private var loading = true
    @State private var retry = 0
    var body: some View {
        ZStack {
            Color.secondary.opacity(0.08)
            if let image, media.canView(assetID) {
                if fullSize { Image(uiImage: image).resizable().scaledToFit() }
                else { Image(uiImage: image).resizable().scaledToFill() }
            } else if loading { ProgressView() }
            else {
                VStack(spacing: 16) {
                    Image(systemName: "photo.badge.exclamationmark").font(.largeTitle)
                    Text("Photo unavailable").font(.callout)
                    if fullSize { Button("Retry") { retry += 1 } }
                }.foregroundStyle(.secondary)
            }
        }.clipped()
        .task(id: "\(assetID)|\(fullSize)|\(media.revision)|\(retry)") {
            image = nil; loading = true
            guard media.canView(assetID) else { loading = false; return }
            let value = await TVPhotoRequest.load(assetID, edge: fullSize ? 3840 : 600)
            guard !Task.isCancelled, media.canView(assetID) else { return }
            if let value { image = UIImage(cgImage: value.image, scale: 1, orientation: value.uiOrientation) }
            loading = false
        }
        .onChange(of: media.authorized) { if !media.authorized { image = nil } }
    }
}

struct TVPhotosView: View {
    @Environment(TVPhotoLibrary.self) private var media
    var country: String? = nil
    var start: Date? = nil
    var end: Date? = nil
    @State private var filters = PhotoSearchFilters()
    @State private var collectionID = "all"
    @State private var albumID = "all"
    @State private var matchedIDs: Set<String>? = nil
    @State private var year = 0
    @State private var pageSize = 60
    @State private var selected: TVPhoto?
    @State private var search = ""
    private var items: [TVPhoto] {
        let album = media.albums.first { $0.id == albumID }
        return media.photos.filter {
            (album == nil || album!.assetIDs.contains($0.id)) && (country == nil || $0.country == country) && (matchedIDs == nil || matchedIDs!.contains($0.id))
            && (year == 0 || $0.date.map { Calendar.current.component(.year, from: $0) == year } == true)
            && (start == nil || ($0.date ?? .distantPast) >= Calendar.current.startOfDay(for: start!))
            && (end == nil || ($0.date ?? .distantFuture) < (Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: end!)) ?? end!))

        }
    }
    private var filterSignature: String {
        "\(media.revision)|\(search)|\(collectionID)|\((try? JSONEncoder().encode(filters).base64EncodedString()) ?? "")"
    }
    var body: some View {
        TVPage(title: "Photos") {
            if !media.authorized {
                TVEmptyState(title: "Your photos on Apple TV", message: "Allow Photos access to browse your travel images. Viewing photos never changes your library or travel records.", icon: "photo.on.rectangle")
                photoAccessControl
                NavigationLink { TVImmichView() } label: { Label("Immich", systemImage: "server.rack") }
            } else {
                HStack(spacing: 28) {
                    Toggle("Favorites", isOn: $filters.favoritesOnly)
                    Picker("Year", selection: $year) {
                        Text("All years").tag(0)
                        ForEach(Set(media.photos.compactMap(\.date).map { Calendar.current.component(.year, from: $0) }).sorted(by: >), id: \.self) {
                            Text(verbatim: String($0)).tag($0)
                        }
                    }
                    Button("Refresh") { Task { await media.refreshIfAuthorized(forceRemote: true) } }
                    NavigationLink { TVImmichView() } label: { Label("Immich", systemImage: "server.rack") }
                    if !media.photosAuthorized { photoAccessControl }
                }
                HStack(spacing: 28) {
                    NavigationLink { TVPhotoFiltersView(filters: $filters) } label: { Label("Filters", systemImage: "line.3.horizontal.decrease") }
                    Picker("Albums", selection: $albumID) {
                        Text("All photos").tag("all")
                        ForEach(media.albums) { Text(verbatim: $0.title).tag($0.id) }
                    }
                    Picker("Collections", selection: $collectionID) {
                        Text("All photos").tag("all")
                        ForEach(media.collections) { Text(verbatim: $0.title).tag($0.id) }
                    }
                    if !media.savedSearches.isEmpty {
                        Menu("Saved searches") {
                            ForEach(media.savedSearches) { saved in
                                Button(saved.name) { search = saved.query; filters = saved.filters; collectionID = "all" }
                            }
                        }
                    }
                }
                if media.loading { ProgressView("Loading photos") }
                if let failure = media.failure { Text(verbatim: failure).foregroundStyle(.secondary) }
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(items.prefix(pageSize)) { photo in
                        Button { selected = photo } label: {
                            VStack(alignment: .leading, spacing: 12) {
                                TVPhotoImage(assetID: photo.id).frame(height: 240).clipped()
                                Text(verbatim: photo.country.map { PlaceNameLocalization.countryName(iso2: $0) } ?? String(localized: "Photo"))
                                    .font(.title3).padding(.horizontal, 20)
                                if let date = photo.date { Text(date, format: .dateTime.month().day().year()).padding([.horizontal, .bottom], 20) }
                            }.background(.regularMaterial).clipShape(RoundedRectangle(cornerRadius: 24))
                        }.buttonStyle(.card).accessibilityIdentifier("tv.photo.\(photo.id)")
                    }
                }
                if items.count > pageSize { Button("Show more") { pageSize += 60 } }
                if !media.loading && items.isEmpty { TVEmptyState(title: "No photos", message: "Try a different search or filter.", icon: "photo") }
            }
        }
        .searchable(text: $search, prompt: "Search photos")
        .task { if media.photos.isEmpty { await media.refreshIfAuthorized() } }
        .task(id: filterSignature) {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            let values = media.records, query = search, selection = filters
            let collection = media.collections.first { $0.id == collectionID }
            if query.isEmpty && selection.activeCount == 0 && collection == nil { matchedIDs = nil; return }
            let result = await Task.detached(priority: .utility) {
                Set(PhotoSearchEngine.filter(values, query: query, filters: selection)
                    .filter { collection?.matches($0) ?? true }.map(\.id))
            }.value
            guard !Task.isCancelled else { return }
            matchedIDs = result; pageSize = 60
        }
        .onChange(of: albumID) { pageSize = 60 }
        .fullScreenCover(item: $selected) { photo in
            TVPhotoViewer(photos: items, initialID: photo.id)
        }
    }
    @ViewBuilder private var photoAccessControl: some View {
        if media.status == .denied || media.status == .restricted {
            VStack(alignment: .leading, spacing: 20) {
                Text("Photos access is disabled. Review Mapsake's photo permission in Apple TV Settings, then choose Check again.")
                    .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Check again") { Task { await media.refreshIfAuthorized() } }
            }
        } else {
            Button("Allow Photos access") { Task { await media.requestAccess() } }
        }
    }

}

struct TVPhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TVPhotoLibrary.self) private var media
    let photos: [TVPhoto]
    let initialID: String
    var autoplay = false
    @State private var index = 0
    @State private var playing = false
    @State private var metadata = false
    @State private var zoom: CGFloat = 1
    @State private var pan = CGSize.zero
    @FocusState private var imageFocused: Bool
    @FocusState private var zoomButtonFocused: Bool
    @AppStorage("tv.ambient.interval") private var interval = 15
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !photos.isEmpty, media.authorized {
                let photo = photos[min(index, photos.count - 1)]
                TVPhotoImage(assetID: photo.id, fullSize: true).scaleEffect(zoom).offset(pan).clipped().ignoresSafeArea()
                    .allowsHitTesting(false).accessibilityHidden(true)
                if zoom > 1 {
                    Color.clear.contentShape(Rectangle()).focusable().focused($imageFocused)
                        .accessibilityLabel("Zoom")
                        .onMoveCommand { direction in
                            switch direction {
                            case .left: pan.width = min(850, pan.width + 80)
                            case .right: pan.width = max(-850, pan.width - 80)
                            case .up: pan.height = min(480, pan.height + 80)
                            case .down: pan.height = max(-480, pan.height - 80)
                            default: break
                            }
                        }
                        .onExitCommand { zoom = 1; pan = .zero; imageFocused = false; zoomButtonFocused = true }
                }
                VStack {
                    if metadata {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 24) {
                                Text(verbatim: photo.country.map { PlaceNameLocalization.countryName(iso2: $0) } ?? "")
                                if let date = photo.date { Text(date, format: .dateTime.month().day().year().hour().minute()) }
                                if photo.width > 0 { Text(verbatim: "\(photo.width) × \(photo.height)") }
                            }
                            if let record = media.records.first(where: { $0.id == photo.id }) {
                                Text(verbatim: record.primaryLocation).font(.title2)
                                if let device = record.meta.device { Label(device, systemImage: "camera") }
                                HStack(spacing: 24) {
                                    if let altitude = record.meta.altitude {
                                        Text(Measurement(value: altitude, unit: UnitLength.meters), format: .measurement(width: .abbreviated, usage: .asProvided))
                                    }
                                    if let speed = record.meta.speed {
                                        Text(Measurement(value: speed, unit: UnitSpeed.metersPerSecond), format: .measurement(width: .abbreviated))
                                    }
                                    if record.rating > 0 { Text(verbatim: String(repeating: "★", count: min(5, record.rating))) }
                                }
                                if let note = record.note, !note.isEmpty { Text(verbatim: note).lineLimit(5) }
                                if !record.tags.isEmpty { Text(verbatim: record.tags.joined(separator: " · ")) }
                            }
                        }.font(.body).padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                            .focusable().accessibilityElement(children: .combine)
                    }
                    Spacer()
                    HStack(spacing: 24) {
                        Button { advance(-1) } label: { Label("Previous", systemImage: "chevron.left") }
                        Button { playing.toggle() } label: { Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") }
                        Button { advance(1) } label: { Label("Next", systemImage: "chevron.right") }
                        Button { zoom = zoom == 1 ? 2 : 1; pan = .zero; imageFocused = zoom > 1; playing = false } label: { Label("Zoom", systemImage: "plus.magnifyingglass") }.focused($zoomButtonFocused)
                        Button { metadata.toggle() } label: { Label("Details", systemImage: "info.circle") }
                        Button("Done") { dismiss() }
                    }
                }.padding(50)
            }
        }
        .preferredColorScheme(.dark)
        .buttonStyle(TVControlButtonStyle())
        .onChange(of: media.revision) { dismiss() }
        .onAppear { index = photos.firstIndex { $0.id == initialID } ?? 0; playing = autoplay }
        .onPlayPauseCommand { playing.toggle() }
        .onExitCommand { if zoom != 1 { zoom = 1; pan = .zero; imageFocused = false; zoomButtonFocused = true } else { dismiss() } }
        .onChange(of: media.authorized) { if !media.authorized { dismiss() } }
        .task(id: playing) {
            guard playing else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(max(5, interval))) } catch { return }
                advance(1)
            }
        }
    }
    private func advance(_ delta: Int) {
        guard !photos.isEmpty else { return }
        index = (index + delta + photos.count) % photos.count
        zoom = 1; pan = .zero; imageFocused = false
    }
}

private struct TVPhotoFiltersView: View {
    @Binding var filters: PhotoSearchFilters
    var body: some View {
        TVPage(title: "Photo filters") {
            Toggle("Favorites", isOn: $filters.favoritesOnly)
            Toggle("With notes", isOn: $filters.notesOnly)
            Picker("Source", selection: $filters.source) {
                ForEach(PhotoSearchSource.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            Picker("Date", selection: $filters.date) {
                ForEach(PhotoSearchDate.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            Picker("Elevation", selection: $filters.elevation) {
                ForEach(PhotoSearchElevation.allCases.filter { $0 != .custom }) { Text(verbatim: $0.title).tag($0) }
            }
            Picker("Motion", selection: $filters.motion) {
                ForEach(PhotoSearchMotion.allCases.filter { $0 != .custom }) { Text(verbatim: $0.title).tag($0) }
            }
            Picker("Minimum rating", selection: $filters.minimumRating) {
                Text("Any rating").tag(0)
                ForEach(1...5, id: \.self) { Text("\($0) stars").tag($0) }
            }
            Toggle("Screenshots", isOn: $filters.screenshotsOnly)
            Toggle("Edited", isOn: $filters.editedOnly)
            Button("Reset filters") { filters.reset() }
        }
    }
}
