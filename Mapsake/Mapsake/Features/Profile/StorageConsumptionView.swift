//
//  StorageConsumptionView.swift
//  Mapsake
//
//  Read-only storage accounting with a very small cleanup allowlist. User-authored travel,
//  profile, passport, and photo-organization data can never become cleanup targets.
//

import SwiftUI

struct StorageConsumptionView: View {
    @Environment(MarkController.self) private var marks
    @State private var items: [StorageConsumptionItem] = []
    @State private var loading = true
    @State private var pendingCleanup: StorageConsumptionCategory?

    private var total: Int64 { items.reduce(0) { $0 + $1.bytes } }
    private var displayedItems: [StorageConsumptionItem] {
        StorageConsumptionEngine.sortedBySize(items.filter { $0.bytes > 0 })
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Total measured") {
                    Text(bytes(total)).font(.headline.monospacedDigit())
                        .accessibilityIdentifier("storageConsumption.total")
                }
            } footer: {
                Text("Apple may report a different total because system snapshots, purgeable files, and shared frameworks are accounted for separately.")
            }

            Section("Breakdown") {
                if loading {
                    HStack { Spacer(); ProgressView("Measuring storage"); Spacer() }
                } else {
                    StorageBreakdownBar(items: displayedItems)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    ForEach(displayedItems) { item in
                        NavigationLink {
                            StorageCategoryDetailView(
                                item: item,
                                onClean: item.category == .photoIndexes
                                    ? { pendingCleanup = item.category } : nil)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: symbol(item.category)).frame(width: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(title(item.category))
                                    Text(detail(item.category)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 3) {
                                    Text(bytes(item.bytes)).font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    if StorageCleanupPolicy.canClean(item.category) {
                                        Label(
                                            "Regenerable",
                                            systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.green)
                                    } else {
                                        Label("Protected", systemImage: "lock.fill")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .accessibilityIdentifier("storageConsumption.category.\(item.category.rawValue)")
                    }
                }
            }

            Section {
                NavigationLink { StorageInspectorView() } label: {
                    Label("Storage inspector", systemImage: "internaldrive")
                }
                .accessibilityIdentifier("storageConsumption.inspector")
                Label("Protected categories cannot be cleaned here", systemImage: "lock.shield.fill")
                    .foregroundStyle(.secondary)
            } footer: {
                Text("Places, dates, notes, trips, profile media, passport data, friends, and photo organization are protected. Use Manage Data exports before making any intentional data change.")
            }
        }
        .navigationTitle("Storage Consumption")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if StorageConsumptionRefreshPolicy.shouldMeasure(
                hasSnapshot: !items.isEmpty, explicitlyRequested: false) {
                await measure()
            }
        }
        .refreshable { await measure() }
        .alert("Clear regenerable files?", isPresented: Binding(
            get: { pendingCleanup != nil }, set: { if !$0 { pendingCleanup = nil } }
        )) {
            Button("Clear", role: .destructive) { clean() }
            Button("Cancel", role: .cancel) { pendingCleanup = nil }
        } message: {
            Text("Mapsake will remove only the selected derived cache or temporary export. Your travel and profile data will not be opened or changed.")
        }
        .accessibilityIdentifier("storageConsumption.list")
    }

    private func measure() async {
        loading = true
        let bundle = Bundle.main.bundleURL
        let root = (try? FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true).deletingLastPathComponent())
            ?? FileManager.default.temporaryDirectory
        let shared = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.org.example.Mapsake")
        let measured = await Task.detached(priority: .utility) {
            StorageConsumptionEngine.measure(
                bundleURL: bundle, dataRoot: root, sharedContainerURL: shared)
        }.value
        let mediaBytes = Int64((marks.profile?.avatarData?.count ?? 0)
            + (marks.profile?.bannerData?.count ?? 0))
        items = StorageConsumptionEngine.breakingOutEmbeddedProfileMedia(
            measured, profileMediaBytes: mediaBytes)
        loading = false
    }

    private func clean() {
        guard let category = pendingCleanup, StorageCleanupPolicy.canClean(category) else {
            pendingCleanup = nil
            return
        }
        switch category {
        case .photoIndexes:
            // Only this documented, regenerable cache is removed. Never delete the whole Caches
            // directory because future features may keep user-authored state there by mistake.
            PhotoSearchIndexStore.reset()
        case .temporaryExports:
            // Export cleanup now requires the inspector's age and file-identity preview.
            break
        case .cache, .appBinary, .travelDatabase, .profileMedia, .passportData,
             .sharedContainer, .other:
            break
        }
        pendingCleanup = nil
        Task { await measure() }
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    private func title(_ category: StorageConsumptionCategory) -> LocalizedStringKey {
        switch category {
        case .appBinary: "Mapsake app"
        case .travelDatabase: "Travel database"
        case .profileMedia: "Profile media"
        case .passportData: "Passport and stamps"
        case .sharedContainer: "Shared app data"
        case .photoIndexes: "Photo indexes"
        case .cache: "Other caches"
        case .temporaryExports: "Temporary exports"
        case .other: "Other app data"
        }
    }

    private func detail(_ category: StorageConsumptionCategory) -> LocalizedStringKey {
        switch category {
        case .appBinary: "Installed code, maps, and bundled place data"
        case .travelDatabase: "Places, dates, notes, trips, friends, and synced state"
        case .profileMedia: "Your profile picture and banner"
        case .passportData: "Private passport keepsakes and stamp thumbnails"
        case .sharedContainer: "Widget settings, snapshots, and pending shared imports"
        case .photoIndexes: "Rebuilt from photo metadata when needed"
        case .cache: "Supporting files, protected from bulk cleanup"
        case .temporaryExports: "Share files created by Mapsake"
        case .other: "Settings and supporting app files"
        }
    }

    private func symbol(_ category: StorageConsumptionCategory) -> String {
        switch category {
        case .appBinary: "app.fill"
        case .travelDatabase: "cylinder.split.1x2.fill"
        case .profileMedia: "person.crop.rectangle.stack.fill"
        case .passportData: "book.closed.fill"
        case .sharedContainer: "square.stack.3d.up.fill"
        case .photoIndexes: "photo.stack.fill"
        case .cache: "arrow.trianglehead.2.clockwise.rotate.90"
        case .temporaryExports: "square.and.arrow.up"
        case .other: "internaldrive"
        }
    }
}

private struct StorageBreakdownBar: View {
    let items: [StorageConsumptionItem]

    private var total: Double { Double(max(1, items.reduce(0) { $0 + $1.bytes })) }

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 2) {
                ForEach(items) { item in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(color(item.category))
                        .frame(width: max(2, proxy.size.width * Double(item.bytes) / total))
                        .accessibilityLabel(categoryName(item.category))
                        .accessibilityValue(Text(
                            Double(item.bytes) / total,
                            format: .percent.precision(.fractionLength(1))))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .frame(height: 18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Breakdown")
        .accessibilityIdentifier("storageConsumption.breakdownBar")
    }

    private func color(_ category: StorageConsumptionCategory) -> Color {
        switch category {
        case .appBinary: .blue
        case .travelDatabase: .orange
        case .profileMedia: .pink
        case .passportData: .purple
        case .sharedContainer: .indigo
        case .photoIndexes: .cyan
        case .cache: .mint
        case .temporaryExports: .green
        case .other: .gray
        }
    }

    private func categoryName(_ category: StorageConsumptionCategory) -> LocalizedStringKey {
        switch category {
        case .appBinary: "Mapsake app"
        case .travelDatabase: "Travel database"
        case .profileMedia: "Profile media"
        case .passportData: "Passport and stamps"
        case .sharedContainer: "Shared app data"
        case .photoIndexes: "Photo indexes"
        case .cache: "Other caches"
        case .temporaryExports: "Temporary exports"
        case .other: "Other app data"
        }
    }
}

private struct StorageCategoryDetailView: View {
    let item: StorageConsumptionItem
    let onClean: (() -> Void)?

    var body: some View {
        List {
            Section {
                LabeledContent("Size") {
                    Text(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))
                        .monospacedDigit()
                }
                LabeledContent("Cleanup") {
                    Text(onClean == nil ? "Protected" : "Regenerable")
                }
            }
            if item.category == .travelDatabase {
                Section {
                    Text("Includes the travel database, transaction journals, and attached data, even when stored in the shared app container. These files keep your places and iCloud state safe. They are not widget copies and must not be deleted to free space.")
                    Text("Saved trips contain place references, dates, notes, and optional cover images. Creating a trip does not copy your original photo library. Sync history is retained to protect edits made on other devices.")
                }
            } else if item.category == .sharedContainer {
                Section {
                    Text("Shared app data is used by Mapsake and its extensions. It includes widget settings, snapshots, and files waiting to be imported. It is not a count of installed widgets. Travel database files are shown separately under Travel database.")
                    Text("Unknown shared files and pending imports are protected. Removing widgets does not necessarily reduce this category.")
                }
            } else if item.category == .temporaryExports {
                Section {
                    Text("Sharing a ZIP creates a temporary source file inside Mapsake. Deleting a copy in Files does not delete that source. Finished shares are cleaned up automatically; this section also lets you clear older exports safely.")
                    NavigationLink { StorageInspectorView() } label: {
                        Label("Storage inspector", systemImage: "internaldrive")
                    }
                }
            }
            if let onClean {
                Section {
                    Button(role: .destructive, action: onClean) {
                        Label("Clear regenerable files", systemImage: "trash")
                    }
                } footer: {
                    Text("This does not remove places, dates, notes, trips, photos, profile media, passport data, or friends.")
                }
            }
        }
        .navigationTitle("Storage Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}
