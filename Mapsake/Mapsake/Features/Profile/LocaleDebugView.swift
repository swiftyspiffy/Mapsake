//
//  LocaleDebugView.swift
//  Mapsake
//
//  "Why is this place on my map?" Search your marked places, pick one, and see the exact photos
//  that resolved to it, with full metadata, an exportable report, and fix actions (exclude the
//  place, or disable a contributing device, then rebuild). Reached from Settings -> Advanced.
//

import SwiftUI
import Photos
import UIKit
import OSLog

struct LocaleDebugView: View {
    @Environment(MarkController.self) private var marks
    @State private var query = ""
    @State private var sortMode: SortMode = .suspicious
    @State private var photoSourcedOnly = false

    /// How to order the place list. Stray places almost always have very few contributing photos,
    /// so the default surfaces the fewest-photo places first.
    enum SortMode: String, CaseIterable, Identifiable {
        case suspicious = "Fewest photos"
        case kind = "By kind"
        case name = "A to Z"
        var id: String { rawValue }
        var label: LocalizedStringKey {
            switch self {
            case .suspicious: "Fewest photos"
            case .kind: "By kind"
            case .name: "A to Z"
            }
        }
        var systemImage: String {
            switch self {
            case .suspicious: "exclamationmark.magnifyingglass"
            case .kind: "square.stack.3d.up"
            case .name: "textformat"
            }
        }
    }

    private var results: [PlaceMark] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var all = marks.marks.filter { $0.kind != .continent }   // continents are roll-ups, not photo places
        if photoSourcedOnly { all = all.filter { $0.source == .photo } }
        let base = q.isEmpty ? all : all.filter { $0.name.lowercased().contains(q) }
        return base.sorted {
            switch sortMode {
            case .suspicious:
                if $0.photoCount != $1.photoCount { return $0.photoCount < $1.photoCount }
            case .kind:
                if $0.kindRank != $1.kindRank { return $0.kindRank < $1.kindRank }
            case .name:
                break
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        // Filter + sort once per render (the computed property used to run twice per keystroke).
        let results = self.results
        return List {
            Section {
                if results.isEmpty {
                    Text(query.isEmpty
                         ? String(localized: "You have no marked places yet.")
                         : String(localized: "No marked places match \u{201C}\(query)\u{201D}."))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(results.prefix(200)) { mark in
                        NavigationLink {
                            LocaleForensicsDetail(mark: mark)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: mark.kind.systemImage).frame(width: 24).foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mark.name)
                                    let source = mark.source == .photo
                                        ? String(localized: "from photos") : mark.source.rawValue
                                    let photos = mark.photoCount == 1
                                        ? String(localized: "1 photo")
                                        : String(localized: "\(mark.photoCount) photos")
                                    Text("\(mark.kind.title) · \(source) · \(photos)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if mark.source == .photo, mark.photoCount <= 1 {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.caption).foregroundStyle(.orange)
                                        .accessibilityLabel("Possible stray place: only \(mark.photoCount) photo")
                                }
                            }
                        }
                    }
                }
            } footer: {
                Text("Pick a place to see which photos caused it to appear on your map. Use this to track down places that shouldn't be there.")
            }
        }
        .navigationTitle("Inspect a place")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your places")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort", selection: $sortMode) {
                        ForEach(SortMode.allCases) { Label($0.label, systemImage: $0.systemImage).tag($0) }
                    }
                    Divider()
                    Toggle(isOn: $photoSourcedOnly) { Label("Photo-sourced only", systemImage: "photo") }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("Sort and filter")
            }
        }
        .onAppear { Log.imports.info("Opened locale debugger (\(marks.marks.count) marks)") }
    }
}

private extension PlaceMark {
    /// Country first, then region, city, airport, custom — coarsest-first in the list.
    var kindRank: Int {
        switch kind { case .country: 0; case .region: 1; case .city: 2; case .airport: 3; default: 4 }
    }
}

private struct LocaleForensicsDetail: View {
    @Environment(MarkController.self) private var marks
    let mark: PlaceMark

    @State private var result: LocaleForensicsResult?
    @State private var loading = true
    @State private var shareItem: ShareableFile?
    @State private var didExclude = false
    /// Multi-select mode for the photo list: long-press a photo to start, then tap to pick more and
    /// exclude them all from the map at once.
    @State private var selecting = false
    @State private var selected: Set<String> = []

    var body: some View {
        List {
            if loading {
                Section { HStack { ProgressView(); Text("Scanning your photo index…").foregroundStyle(.secondary) } }
            } else if let result {
                summarySection(result)
                if !result.deviceBreakdown.isEmpty { devicesSection(result) }
                photosSection(result)
                if selecting { excludeSelectedSection }
                fixSection(result)
            }
        }
        .navigationTitle(mark.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if result != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { share() } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Export report")
                }
            }
        }
        .sheet(item: $shareItem) { ActivityView(items: [$0.url]) }
        .task { await load() }
    }

    // MARK: Sections

    private func summarySection(_ r: LocaleForensicsResult) -> some View {
        Section {
            row("Kind", mark.kind.title)
            row("Gazetteer id", mark.gazetteerID ?? String(localized: "None"))
            if let iso = mark.countryISO2 { row("Country", "\(countryFlag(iso)) \(iso)") }
            row("Source", sourceLabel(mark.source))
            row("Contributing photos", "\(r.photos.count)")
            if let (lo, hi) = r.dateRange {
                let first = lo.formatted(.dateTime.year().month().day())
                let last = hi.formatted(.dateTime.year().month().day())
                row("Date range", String(localized: "\(first) to \(last)"))
            }
            row("With altitude / speed", "\(r.withAltitude) / \(r.withSpeed)")
            row("Screenshots / edited", "\(r.screenshots) / \(r.edited)")
        } header: {
            Text("Summary")
        } footer: {
            if r.capped {
                Text("Scanned a capped \(r.candidatesScanned) nearby photos (the library is very large), so a few contributors may be missing.")
            } else if r.photos.isEmpty {
                Text("No cached photos resolve to this place. It may have come from a file import, an older import before metadata caching, or a different source.")
            } else {
                Text("These are the photos whose location resolves to this place using the same logic the importer uses.")
            }
        }
    }

    private func devicesSection(_ r: LocaleForensicsResult) -> some View {
        Section("Devices behind it") {
            ForEach(r.deviceBreakdown, id: \.device) { d in
                HStack { Text(d.device); Spacer(); Text("\(d.count)").foregroundStyle(.secondary) }
            }
        }
    }

    private func photosSection(_ r: LocaleForensicsResult) -> some View {
        Section {
            if r.photos.isEmpty {
                Text("None.").foregroundStyle(.secondary)
            } else {
                ForEach(r.photos.prefix(300)) { p in photoRow(p) }
                if r.photos.count > 300 {
                    Text("… and \(r.photos.count - 300) more (in the exported report).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            HStack {
                Text("Photos (\(r.photos.count))")
                Spacer()
                if !r.photos.isEmpty {
                    Button(selecting ? "Done" : "Select") {
                        withAnimation { selecting.toggle(); if !selecting { selected = [] } }
                    }
                    .font(.caption.weight(.semibold))
                    .textCase(nil)
                }
            }
        }
    }

    /// One photo row: a tappable selector while multi-selecting, otherwise a link to the per-photo
    /// detail. Long-pressing any row starts multi-select with that photo picked.
    @ViewBuilder
    private func photoRow(_ p: ContributingPhoto) -> some View {
        let isSel = selected.contains(p.assetID)
        if selecting {
            Button {
                if isSel { selected.remove(p.assetID) } else { selected.insert(p.assetID) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSel ? Color.accentColor : Color.secondary)
                    photoRowBody(p)
                }
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink { PhotoForensicsDetail(photo: p) } label: { photoRowBody(p) }
                .simultaneousGesture(LongPressGesture().onEnded { _ in
                    withAnimation { selecting = true; selected = [p.assetID] }
                })
        }
    }

    private func photoRowBody(_ p: ContributingPhoto) -> some View {
        HStack(spacing: 12) {
            AssetThumbnail(assetID: p.assetID, size: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(p.meta.date.map { $0.formatted(.dateTime.year().month().day().hour().minute()) }
                     ?? String(localized: "No date"))
                    .font(.subheadline)
                let device = p.meta.device ?? (PhotoMetadataStore.isImmich(p.assetID)
                    ? "Immich" : String(localized: "Unknown device"))
                Text(verbatim: "\(device) · \(String(format: "%.4f", p.meta.lat)), \(String(format: "%.4f", p.meta.lon))")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if let a = p.meta.altitude { tag("\(Int(a)) m") }
                    if let s = p.meta.speed { tag("\(Int(s * 3.6)) km/h") }
                    if p.meta.screenshot { tag(String(localized: "screenshot"), .orange) }
                    if p.meta.edited { tag(String(localized: "edited"), .orange) }
                }
            }
        }
    }

    /// The bulk action shown while multi-selecting: exclude every picked photo from the map.
    private var excludeSelectedSection: some View {
        Section {
            Button(role: .destructive) { excludeSelected() } label: {
                Label("Exclude these images from my map", systemImage: "nosign")
            }
            .disabled(selected.isEmpty)
        } header: {
            Text("\(selected.count) selected")
        } footer: {
            Text("Selected photos stop contributing a place to your map, globe, achievements, and comparisons.")
        }
    }

    @ViewBuilder
    private func fixSection(_ r: LocaleForensicsResult) -> some View {
        Section {
            Button(role: .destructive) { excludePlace() } label: {
                Label(didExclude ? "Excluded, rebuilding…" : "Exclude this place from my map", systemImage: "nosign")
            }
            .disabled(didExclude)
            ForEach(r.deviceBreakdown.filter { $0.device != PhotoMetadataStore.unknownDevice }, id: \.device) { d in
                Button { disableDevice(d.device) } label: {
                    Label("Stop counting photos from \(d.device)", systemImage: "iphone.slash")
                }
            }
        } header: {
            Text("Fix it")
        } footer: {
            Text("Excluding adds this place to your Photo filters' exclude list and rebuilds the photo map. Disabling a device drops all its photos. Both are reversible in Record, Photo filters.")
        }
    }

    // MARK: Bits

    private func row(_ k: LocalizedStringKey, _ v: String) -> some View {
        HStack { Text(k); Spacer(); Text(v).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
    }

    private func sourceLabel(_ source: EntrySource) -> String {
        switch source {
        case .manual: String(localized: "Manual")
        case .photo: String(localized: "Photo")
        case .imported: String(localized: "Imported")
        case .tracked: String(localized: "Movement")
        case .calendar: String(localized: "Calendar")
        }
    }
    private func tag(_ text: String, _ color: Color = .secondary) -> some View {
        Text(text).font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule()).foregroundStyle(color)
    }

    // MARK: Actions

    @MainActor
    private func load() async {
        loading = true
        await Task.yield()
        result = await LocaleForensics.contributors(to: mark)
        loading = false
    }

    private func share() {
        guard let result else { return }
        let url = BackupService.writeTemp(Data(LocaleForensics.report(result).utf8), fileName: "locale-forensics.txt")
        shareItem = ShareableFile(url: url)
    }

    private func excludePlace() {
        guard let id = mark.gazetteerID else { return }
        RecordSettings.addToBlacklist(mark.kind, id: id, name: mark.name)
        didExclude = true
        Log.imports.info("Forensics: excluded \(mark.name, privacy: .public)")
        PhotoIndexCoordinator.filtersDidChange(reason: "place inspector exclusion")
    }

    private func disableDevice(_ device: String) {
        RecordSettings.setDevice(device, enabled: false)
        Log.imports.info("Forensics: disabled device \(device, privacy: .public)")
        PhotoIndexCoordinator.filtersDidChange(reason: "place inspector device filter")
    }

    /// Permanently drop the selected photos (local or Immich) from the index + future imports, then
    /// rebuild the photo map and reload this place's contributors.
    private func excludeSelected() {
        let ids = selected
        guard !ids.isEmpty else { return }
        PhotoIndexCoordinator.remove(ids, permanentlyExclude: true, reason: "place inspector selection")
        Log.imports.info("Forensics: excluded \(ids.count, privacy: .public) photo(s) from the map")
        selected = []
        selecting = false
        Task { await load() }
    }
}

/// A small thumbnail loaded by asset id (the inspector shows these so you can recognise the offending
/// photo). Local PHAsset ids load from the Photos library; Immich ids (namespaced `immich:<id>`) are
/// fetched from the Immich server over the network. Falls back to a placeholder while loading / if gone.
struct AssetThumbnail: View {
    let assetID: String
    var size: CGFloat = 54
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.secondary.opacity(0.15))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: PhotoMetadataStore.isImmich(assetID) ? "icloud.and.arrow.down" : "photo")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .animation(.easeIn(duration: 0.18), value: image)
        .task { await load() }
    }

    private func load() async {
        guard image == nil else { return }
        if PhotoMetadataStore.isImmich(assetID) {
            guard let client = ImmichConfig.client(),
                  let data = await client.thumbnail(assetID: PhotoMetadataStore.immichAssetID(assetID)),
                  let img = UIImage(data: data) else { return }
            image = img
            return
        }
        guard PhotoAccessSnapshotStore.allows(assetID) else { return }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return }
        let opts = PHImageRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.deliveryMode = .opportunistic
        opts.resizeMode = .fast
        let target = CGSize(width: size * 3, height: size * 3)
        PHImageManager.default().requestImage(for: asset, targetSize: target, contentMode: .aspectFill, options: opts) { img, _ in
            if let img { image = img }
        }
    }
}

/// Per-photo inspector: a bigger thumbnail, this photo's metadata, and two drop actions, one that
/// just takes it out of the current map and one that also keeps it out of all future imports.
private struct PhotoForensicsDetail: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    let photo: ContributingPhoto
    @State private var showViewer = false

    var body: some View {
        List {
            Section {
                HStack {
                    Spacer()
                    Button { showViewer = true } label: { AssetThumbnail(assetID: photo.assetID, size: 200) }
                        .buttonStyle(.plain)
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
            Section("Details") {
                row("Taken", photo.meta.date.map {
                    $0.formatted(.dateTime.year().month().day().hour().minute())
                } ?? String(localized: "No date"))
                row("Device", photo.meta.device ?? String(localized: "Unknown"))
                row("Location", String(format: "%.4f, %.4f", photo.meta.lat, photo.meta.lon))
                Link(destination: URL(string: "https://www.google.com/maps/search/?api=1&query=\(photo.meta.lat),\(photo.meta.lon)")!) {
                    Label("Open in Google Maps", systemImage: "map")
                }
                if let a = photo.meta.altitude { row("Altitude", "\(Int(a)) m") }
                if let s = photo.meta.speed { row("Speed", "\(Int(s * 3.6)) km/h") }
                if photo.meta.screenshot { row("Screenshot", String(localized: "Yes")) }
                if photo.meta.edited { row("Edited", String(localized: "Yes")) }
            }
            Section {
                Button(role: .destructive) { drop(permanent: false) } label: {
                    Label("Remove from my map", systemImage: "minus.circle")
                }
                Button(role: .destructive) { drop(permanent: true) } label: {
                    Label("Never index this photo", systemImage: "hand.raised")
                }
            } footer: {
                Text("Remove takes this one photo out of the index and rebuilds your map. Never index also keeps it out of every future import. Neither affects other photos from the same device.")
            }
        }
        .navigationTitle("Photo")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showViewer) {
            PhotoViewer(assetIDs: [photo.assetID], startIndex: 0,
                        metas: [photo.assetID: photo.meta], placeName: "")
        }
    }

    private func row(_ k: LocalizedStringKey, _ v: String) -> some View {
        HStack { Text(k); Spacer(); Text(v).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
    }

    private func drop(permanent: Bool) {
        PhotoIndexCoordinator.remove([photo.assetID], permanentlyExclude: permanent,
                                     reason: permanent ? "image database permanent exclusion" : "image database removal")
        Log.imports.info("Inspector dropped a photo (permanent: \(permanent, privacy: .public))")
        dismiss()
    }
}
