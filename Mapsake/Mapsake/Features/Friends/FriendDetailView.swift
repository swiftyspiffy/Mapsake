//
//  FriendDetailView.swift
//  Mapsake
//
//  A friend's shared map, rendered like your own Atlas: the same MapKit map (globe when zoomed out,
//  streets when zoomed in, honoring your fill style, label, states, and rotation settings) with a
//  lens selector (visited / lived / next, plus Combined when they shared 2+), and links to their
//  Passport and Achievements. All from the same `FriendData` snapshot.
//

import SwiftUI
import SwiftData
import OSLog

struct FriendDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var friend: Friend

    @State private var showCompare = false
    @State private var lens: PassportLens = .visited
    /// True while fetching the snapshot from CloudKit (auto on first appear if the cache is cold, or
    /// from the manual Retry button).
    @State private var fetching = false
    /// Guards the one-shot auto-fetch so a failed fetch doesn't loop.
    @State private var fetchAttempted = false
    /// True while the friend's map is being manipulated, so the page scroll is paused
    /// (you scroll by swiping outside the map).
    @State private var globeInteracting = false

    /// Decoded once per snapshot (keyed by the JSON content via .task(id:)): the computed-property
    /// form re-walked the decode path several times on every render.
    @State private var data: FriendData?
    @State private var decodeAttempted = false
    @State private var confirmRemoval = false
    @State private var removalError: String?

    /// The lenses this friend shared, plus a Combined option when there's more than one.
    private var availableLenses: [PassportLens] {
        guard let data else { return [.visited] }
        let shared = data.sharedLenses.compactMap { PassportLens(rawValue: $0.rawValue) }
        return shared.count > 1 ? shared + [.combined] : shared
    }

    var body: some View {
        Group {
            if let data {
                content(data)
                    .transition(.opacity)
            } else if fetching || !decodeAttempted {
                // Never blank: show a skeleton while decoding the cache or fetching from CloudKit.
                loadingView
                    .transition(.opacity)
            } else {
                unavailable
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: data == nil)
        .background(Theme.background)
        .navigationTitle(friend.displayName)
        .navigationBarTitleDisplayMode(.inline)
        // id: the snapshot JSON, so a refresh (or a fetch) re-decodes automatically.
        .task(id: friend.cachedStatsJSON) {
            await loadData()
        }
        .alert(
            Text("Remove \(friend.displayName)?"),
            isPresented: $confirmRemoval
        ) {
            Button("Remove friend", role: .destructive) { removeFriend() }
            Button("Cancel", role: .cancel) {
                Log.sync.debug("Cancelled removing friend")
            }
        } message: {
            Text("You will stop seeing their map and their activity leaves your feed on your Mapsake devices. Adding them back needs a new invite link.")
        }
        .alert(
            "Couldn't remove friend",
            isPresented: Binding(
                get: { removalError != nil },
                set: { if !$0 { removalError = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(removalError ?? "")
        }
    }

    /// Redacted skeleton mirroring `content`'s geometry (header, map card, stat row, link rows),
    /// shown while the snapshot decodes or is fetched, so the detail is never an empty screen
    /// (the bug after a reinstall, when the local decode cache is cold). No LensMapView here:
    /// spinning up an MKMapView just for a placeholder is wasteful.
    private var loadingView: some View {
        GeometryReader { geo in
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    Circle().fill(.ultraThinMaterial).frame(width: 44, height: 44)
                    Capsule().fill(.ultraThinMaterial).frame(width: 140, height: 22)
                    Spacer(minLength: 6)
                }
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .frame(height: max(300, geo.size.height * 0.46))
                    .overlay(ProgressView())
                HStack(spacing: 0) {
                    stat("0", "Countries")
                    divider
                    stat("0", "Continents")
                    divider
                    stat("0", "Cities")
                }
                .padding(.vertical, 14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .frame(height: 72)
                }
            }
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .redacted(reason: .placeholder)
        }
    }

    /// Decode the cached snapshot; if there's none usable (e.g. after a reinstall the local decode
    /// cache is cold and the snapshot may not have round-tripped), fetch it once from CloudKit by
    /// shareCode, then re-decode. Falls back to `unavailable` (+ manual Retry) only if that fails.
    private func loadData() async {
        data = friend.sharedProfile.map(FriendData.init)
        if let first = availableLenses.first, !availableLenses.contains(lens) { lens = first }
        if data != nil { decodeAttempted = true; return }
        if friend.shareCode != nil, !fetchAttempted {
            fetchAttempted = true
            await loadSnapshot()
            data = friend.sharedProfile.map(FriendData.init)
            if let first = availableLenses.first, !availableLenses.contains(lens) { lens = first }
        }
        decodeAttempted = true
    }

    @ViewBuilder
    private func content(_ data: FriendData) -> some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 16) {
                    headerRow(data)
                    FriendSnapshotFreshnessView(id: friend.id, publishedAt: data.profile.exportedAt)
                    LensMapView(source: data, status: lens.travelStatus, lenses: data.sharedLenses,
                                onInteracting: { globeInteracting = $0 })
                        .frame(height: max(300, geo.size.height * 0.46))
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.08)))
                    if availableLenses.count > 1 {
                        PassportLensPicker(selection: $lens, options: availableLenses)
                    }
                    statRow(data)
                    NavigationLink {
                        FriendPassportView(friend: friend)
                    } label: {
                        linkRow("Their Passport", "Stat cards, flags, and time spent", "book.pages.fill")
                    }
                    NavigationLink {
                        FriendAchievementsView(friend: friend)
                    } label: {
                        linkRow("Their Achievements", "Milestones they've unlocked", "rosette")
                    }
                    NavigationLink {
                        FriendFeaturedDestinationsView(
                            friendName: friend.displayName,
                            statuses: data.featuredDestinationStatuses)
                    } label: {
                        linkRow("Their Parks & Heritage", "Parks, monuments, and heritage places they've marked", "leaf.fill")
                    }
                    notifySection(data)
                    removeButton
                }
                .padding()
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollDisabled(globeInteracting)
            .fullScreenCover(isPresented: $showCompare) {
                FriendCompareView(friend: friend, data: data)
                    .environment(appState)
                    .environment(marks)
            }
        }
    }

    /// The friend's avatar + name, with the Compare button. (The map is globe or flat by zoom, so
    /// there's no globe/map toggle.)
    private func headerRow(_ data: FriendData) -> some View {
        HStack(spacing: 10) {
            FriendAvatar(name: friend.displayName, hue: friend.colorHue, data: data.avatar, size: 44)
            Text(friend.displayName).font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            compareButton
        }
    }

    /// Opens the full-screen head-to-head comparison of your map against this friend's.
    private var compareButton: some View {
        Button { showCompare = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.left.arrow.right")
                Text("Compare")
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .foregroundStyle(Theme.controlForeground)
            .background(Theme.controlTint, in: Capsule())
        }
        .buttonStyle(.plain)
        .mapsakeSensoryFeedback(.impact(weight: .medium), trigger: showCompare)
    }

    // MARK: Stats (reflect the selected lens)

    private func statRow(_ data: FriendData) -> some View {
        let lensSet = lensCountries(data)
        let continents = GazetteerService.shared.continents(forCountries: Array(lensSet)).count
        return HStack(spacing: 0) {
            stat("\(lensSet.count)", "Countries")
            divider
            stat("\(continents)", "Continents")
            divider
            stat("\(lensCityCount(data))", "Cities")
        }
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func lensCountries(_ data: FriendData) -> Set<String> {
        if lens == .combined {
            return data.sharedLenses.reduce(into: Set<String>()) { $0.formUnion(data.countryCodes(status: $1)) }
        }
        return lens.travelStatus.map { data.countryCodes(status: $0) } ?? []
    }

    private func lensCityCount(_ data: FriendData) -> Int {
        let statuses: Set<String> = lens.travelStatus.map { [$0.rawValue] } ?? Set(data.sharedLenses.map(\.rawValue))
        return data.count(kind: .city, statuses: statuses, continent: nil)
    }

    private func stat(_ value: String, _ label: LocalizedStringKey) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.title3.weight(.bold)).contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var divider: some View {
        Rectangle().fill(.secondary.opacity(0.2)).frame(width: 1, height: 30)
    }

    private func linkRow(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey, _ icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title2).frame(width: 32)
                .foregroundStyle(appState.accent(for: .visited))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.subheadline).foregroundStyle(.tertiary)
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }

    /// Per-lens update notifications for this friend, with a cooldown.
    @ViewBuilder
    private func notifySection(_ data: FriendData) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Notify me when \(friend.displayName)…", systemImage: "bell.badge")
                .font(.headline)
            ForEach(data.sharedLenses) { lens in
                Toggle(notifyLabel(lens), isOn: notifyBinding(lens))
                    .tint(appState.accent(for: lens))
            }
            if friend.anyNotify {
                Stepper(value: $friend.notifyCooldownHours, in: 1...168) {
                    Text("At most once every \(friend.notifyCooldownHours) hours")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Text("You'll get at most one update notification this often, for the lenses you choose.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .mapsakeSensoryFeedback(.selection, trigger: friend.anyNotify)
        .onChange(of: friend.anyNotify) { _, on in
            if on { Task { await NotificationService.requestAuthorization() } }
        }
    }

    private func notifyBinding(_ lens: TravelStatus) -> Binding<Bool> {
        switch lens {
        case .visited: $friend.notifyVisited
        case .lived: $friend.notifyLived
        case .next: $friend.notifyNext
        }
    }

    private func notifyLabel(_ lens: TravelStatus) -> LocalizedStringKey {
        switch lens {
        case .visited: "They visit somewhere new"
        case .lived: "They add a place they've lived"
        case .next: "They add a place to go next"
        }
    }

    // MARK: Unavailable + retry

    /// Shown when the cached snapshot is missing or undecodable AND the auto-fetch failed. Recoverable
    /// by re-fetching.
    @ViewBuilder
    private var unavailable: some View {
        VStack(spacing: 18) {
            ContentUnavailableView("Map unavailable", systemImage: "globe.badge.chevron.backward",
                                   description: Text("This friend's shared map couldn't be loaded. Retry, or ask them to re-share."))
            if friend.shareCode != nil {
                Button {
                    Task {
                        await loadSnapshot()
                        data = friend.sharedProfile.map(FriendData.init)
                        if let first = availableLenses.first, !availableLenses.contains(lens) { lens = first }
                        decodeAttempted = true
                    }
                } label: {
                    if fetching { ProgressView() } else { Label("Retry", systemImage: "arrow.clockwise") }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.controlTint)
                .foregroundStyle(Theme.controlForeground)
                .disabled(fetching)
            }
            removeButton
        }
    }

    private var removeButton: some View {
        Button(role: .destructive) { confirmRemoval = true } label: {
            Label("Remove friend", systemImage: "person.crop.circle.badge.minus")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
        }
        .buttonStyle(.bordered)
        .tint(.red)
        .accessibilityIdentifier("friends.remove")
    }

    private func removeFriend() {
        do {
            try FriendRemovalService.remove(friend, in: context)
            dismiss()
        } catch {
            removalError = error.localizedDescription
        }
    }

    /// Fetch this friend's latest shared map from the CloudKit public DB by shareCode and cache it.
    /// Used by the auto-fetch on appear and the manual Retry button.
    private func loadSnapshot() async {
        guard let code = friend.shareCode else { return }
        fetching = true
        defer { fetching = false }
        if let fresh = try? await FriendShareService.shared.fetchSharedMap(code: code) {
            let previousCache = friend.cachedStatsJSON, previousName = friend.displayName
            friend.cachedStatsJSON = String(data: fresh.encoded(), encoding: .utf8)
            friend.displayName = fresh.displayName
            let saved = context.saveLogging()
            if !saved { friend.cachedStatsJSON = previousCache; friend.displayName = previousName }
            FriendCheckReceipt.record(friend.id, publishedAt: fresh.exportedAt, success: saved)
            Log.sync.info("Fetched friend map")
        } else {
            FriendCheckReceipt.record(friend.id, publishedAt: nil, success: false)
            Log.sync.error("Friend map fetch failed")
        }
    }
}
