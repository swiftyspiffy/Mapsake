//
//  FriendsView.swift
//  Mapsake
//
//  The Friends tab: a FEED of places your friends have recently added to their maps (built from the
//  snapshot diffs `FriendUpdateService` records). The top-left opens Manage Friends, where you review,
//  remove, and open each friend's full profile (globe, passport, achievements). The top-right shares
//  your own invite link. Tapping a feed item opens that friend's read-only activity history.
//

import SwiftUI
import SwiftData
import OSLog

struct FriendsView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Query(sort: \Friend.addedAt, order: .reverse) private var friends: [Friend]

    @State private var showShare = false
    @State private var showManage = false
    @State private var events: [FriendActivity] = []
    /// shareCode → avatar bytes, rebuilt in reload() so feed rows don't decode snapshots per render.
    @State private var avatars: [String: Data] = [:]
    /// Navigate by id, not by the SwiftData @Model reference: CloudKit mirroring refaults Friend
    /// objects right after one is added, which churns identity and breaks reference-bound navigation.
    @State private var selectedFriendID: UUID?
    @State private var selectedTimeline: FriendActivityTimelineSelection?
    @State private var pendingTimelineProfileID: UUID?

    /// Friends whose maps you can view (someone shared with you).
    private var incoming: [Friend] {
        friends.filter { $0.isIncoming }.sorted {
            let left = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            if left != .orderedSame { return left == .orderedAscending }
            if $0.shareCode != $1.shareCode { return ($0.shareCode ?? "") < ($1.shareCode ?? "") }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    /// Feed events grouped into bursts: one friend's additions (or unlocks) from a single refresh share
    /// a timestamp. Place adds and achievement unlocks become separate bursts even at the same time.
    private var bursts: [FeedBurst] {
        Dictionary(grouping: events) { "\($0.friendShareCode)|\($0.detectedAt.timeIntervalSince1970)|\($0.isAchievement)" }
            .values
            .map { evs in
                FeedBurst(events: evs.sorted {
                    let left = $0.localizedPlaceName ?? $0.achievementTitle ?? ""
                    let right = $1.localizedPlaceName ?? $1.achievementTitle ?? ""
                    return left == right ? $0.id.uuidString < $1.id.uuidString : left < right
                })
            }
            .sorted {
                if $0.detectedAt != $1.detectedAt { return $0.detectedAt > $1.detectedAt }
                if $0.friendShareCode != $1.friendShareCode { return $0.friendShareCode < $1.friendShareCode }
                return !$0.isAchievement && $1.isAchievement
            }
    }

    var body: some View {
        NavigationStack {
            Group {
                if incoming.isEmpty {
                    FriendsEmptyState { showShare = true }
                        .transition(.opacity)
                } else {
                    VStack(spacing: 0) {
                        friendsCarousel
                        Divider().opacity(0.4)
                        if bursts.isEmpty {
                            FeedEmptyState()
                                .transition(.opacity)
                        } else {
                            List {
                                Section {
                                    ForEach(bursts) { burst in
                                        Button { open(burst) } label: {
                                            FeedBurstRow(burst: burst, avatar: avatar(for: burst.friendShareCode))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier(
                                            "friends.feed.\(burst.friendShareCode).\(burst.events[0].id.uuidString)")
                                    }
                                } footer: {
                                    Text("New places your friends add show up here. Tap an update for that friend's activity history, or tap a friend above to open their profile.")
                                }
                            }
                            .refreshable { await FriendUpdateService.shared.refreshAll(reason: "pull"); reload() }
                            .mapsakeSensoryFeedback(.impact(weight: .light), trigger: bursts.count) { old, new in new > old }
                            .transition(.opacity)
                        }
                    }
                }
            }
            .animation(.default, value: incoming.isEmpty)
            .animation(.default, value: bursts.isEmpty)
            .tourAnchor(.friends)
            .navigationDestination(item: $selectedFriendID) { id in
                if let friend = incoming.first(where: { $0.id == id }) {
                    FriendDetailView(friend: friend)
                }
            }
            .frameContext("friends")
            .onAppear { reload(); openPendingFriend() }
            .onReceive(NotificationCenter.default.publisher(for: .friendFeedDidUpdate)) { _ in reload() }
            .onChange(of: appState.pendingFriendOpen) { _, _ in openPendingFriend() }
            .onChange(of: incoming.count) { _, _ in reload(); openPendingFriend() }
            .navigationTitle("Friends")
            #if !os(tvOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showManage = true } label: {
                        Image(systemName: "person.2.badge.gearshape")
                    }
                    .accessibilityLabel("Manage friends")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showShare = true } label: {
                        Image(systemName: "person.crop.circle.badge.plus")
                    }
                    .accessibilityLabel("Share your map with a friend")
                }
            }
            .sheet(isPresented: $showShare) { FriendShareView().environment(appState).environment(marks) }
            .sheet(isPresented: $showManage) { ManageFriendsView().environment(appState).environment(marks) }
            .sheet(item: $selectedTimeline, onDismiss: openPendingTimelineProfile) { timeline in
                FriendActivityTimelineView(timeline: timeline) {
                    pendingTimelineProfileID = timeline.friendID
                    selectedTimeline = nil
                }
            }
        }
    }

    /// A horizontal carousel of friend avatars (with names) pinned above the feed, so you can open
    /// any friend's profile in one tap without going through Manage Friends.
    private var friendsCarousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(incoming) { friend in
                    Button { selectedFriendID = friend.id } label: {
                        VStack(spacing: 6) {
                            FriendAvatar(name: friend.displayName, hue: friend.colorHue,
                                         data: avatar(for: friend.shareCode ?? ""), size: 58)
                            Text(friend.displayName)
                                .font(.caption2).foregroundStyle(.secondary)
                                .lineLimit(1).frame(width: 64)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func reload() {
        events = FriendFeedStore.recent()
        // One avatar lookup table per reload: resolving it per row decoded the friend's whole
        // snapshot JSON on every row appearance (uniquing guards the transient duplicate rows
        // that can exist before Friend.dedupe runs).
        avatars = Dictionary(incoming.compactMap { f in
            guard let code = f.shareCode, let data = f.sharedProfile?.avatar else { return nil }
            return (code, data)
        }, uniquingKeysWith: { a, _ in a })
    }

    private func avatar(for shareCode: String) -> Data? { avatars[shareCode] }

    /// Feed navigation is a snapshot of the existing local log. It is intentionally read-only,
    /// avoiding any SwiftData or CloudKit mutation while the user reviews activity.
    private func open(_ burst: FeedBurst) {
        if let friend = incoming.first(where: { $0.shareCode == burst.friendShareCode }) {
            selectedTimeline = FriendActivityTimelineSelection(
                friendID: friend.id,
                friendName: friend.displayName,
                colorHue: friend.colorHue,
                avatar: avatar(for: burst.friendShareCode),
                events: FriendFeedStore.timeline(for: burst.friendShareCode, in: events))
            Log.app.info("Opened activity history")
        }
    }

    private func openPendingTimelineProfile() {
        guard let id = pendingTimelineProfileID else { return }
        pendingTimelineProfileID = nil
        selectedFriendID = id
    }

    /// Open the friend a just-accepted invite link pointed at, then clear the pending flag.
    private func openPendingFriend() {
        guard let id = appState.pendingFriendOpen,
              let friend = incoming.first(where: { $0.id == id }) else { return }
        selectedFriendID = friend.id
        appState.pendingFriendOpen = nil
        Log.app.info("Opened shared map")
    }
}

/// A value snapshot keeps the timeline stable while CloudKit may refault the underlying Friend.
private struct FriendActivityTimelineSelection: Identifiable {
    var id: UUID { friendID }
    let friendID: UUID
    let friendName: String
    let colorHue: Double
    let avatar: Data?
    let events: [FriendActivity]
}

/// Read-only history for one friend. Snapshot activity has a discovery time rather than a true
/// creation time, so the interface labels it accurately as "Detected".
private struct FriendActivityTimelineView: View {
    @Environment(\.dismiss) private var dismiss

    let timeline: FriendActivityTimelineSelection
    let onOpenProfile: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 14) {
                        FriendAvatar(
                            name: timeline.friendName, hue: timeline.colorHue,
                            data: timeline.avatar, size: 58)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(timeline.friendName)
                                .font(.title3.weight(.semibold))
                            Text("\(timeline.events.count) updates")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, 20)

                    ForEach(Array(timeline.events.enumerated()), id: \.element.id) { index, event in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(spacing: 0) {
                                Circle()
                                    .fill(Color(hue: timeline.colorHue, saturation: 0.58, brightness: 0.88))
                                    .frame(width: 11, height: 11)
                                    .overlay(Circle().stroke(.background, lineWidth: 2))
                                if index < timeline.events.count - 1 {
                                    Rectangle()
                                        .fill(.quaternary)
                                        .frame(width: 2)
                                        .frame(maxHeight: .infinity)
                                }
                            }
                            .frame(width: 14)

                            FriendActivityTimelineCard(event: event)
                                .padding(.bottom, 14)
                        }
                    }

                    Text("This history includes updates Mapsake has discovered on this device. Mapsake records when it discovers each update because shared maps do not include the exact time a friend added a place.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
                .padding(20)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("Activity history")
            #if !os(tvOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: onOpenProfile) {
                        Label("Profile", systemImage: "person.crop.circle")
                    }
                    .accessibilityLabel("Open profile")
                }
            }
        }
    }
}

private struct FriendActivityTimelineCard: View {
    let event: FriendActivity

    private var placeKind: PlaceKind? { event.kind.flatMap(PlaceKind.init(rawValue:)) }
    private var travelStatus: TravelStatus? { event.status.flatMap(TravelStatus.init(rawValue:)) }
    private var title: String {
        event.achievementTitle ?? event.localizedPlaceName ?? String(localized: "Friend update")
    }
    private var icon: String {
        event.achievementIcon ?? placeKind?.systemImage ?? "sparkles"
    }
    private var eventType: String {
        event.isAchievement ? String(localized: "Achievement")
            : placeKind?.title ?? String(localized: "Place")
    }
    private var statusTitle: String? {
        switch travelStatus {
        case .visited: String(localized: "Visited")
        case .lived: String(localized: "Lived")
        case .next: String(localized: "Next")
        case nil: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(event.isAchievement ? .yellow : .secondary)
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(eventType)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                }
                Spacer(minLength: 4)
                Text(event.detectedAt, format: .relative(presentation: .named))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Divider()

            if let iso = event.countryISO2 {
                TimelineDetailRow(
                    label: String(localized: "Country"),
                    value: "\(countryFlag(iso)) \(PlaceNameLocalization.countryName(iso2: iso))")
            }
            if let kind = placeKind {
                TimelineDetailRow(label: String(localized: "Place type"), value: kind.title)
            }
            if let statusTitle {
                TimelineDetailRow(label: String(localized: "Status"), value: statusTitle)
            }
            if let start = event.visitStart {
                TimelineDetailRow(label: event.status == TravelStatus.next.rawValue
                    ? String(localized: "Planned travel date") : String(localized: "Travel date"),
                    value: start.formatted(date: .long, time: .omitted))
            }
            if let end = event.visitEnd, end != event.visitStart {
                TimelineDetailRow(label: String(localized: "Travel end date"),
                    value: end.formatted(date: .long, time: .omitted))
            }
            TimelineDetailRow(
                label: String(localized: "Added to feed"),
                value: event.detectedAt.formatted(date: .long, time: .shortened))
        }
        .padding(15)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.quaternary, lineWidth: 0.5)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("friends.timeline.update.\(event.id.uuidString)")
    }
}

private struct TimelineDetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// One friend's additions (or unlocks) from a single refresh.
struct FeedBurst: Identifiable {
    let events: [FriendActivity]
    var id: String { "\(friendShareCode)|\(detectedAt.timeIntervalSince1970)|\(isAchievement)" }
    var friendShareCode: String { events[0].friendShareCode }
    var friendName: String { events[0].friendName }
    var colorHue: Double { events[0].colorHue }
    var detectedAt: Date { events[0].detectedAt }
    var isAchievement: Bool { events[0].isAchievement }
}

/// A feed row: who, what they added (flags + names), and when.
private struct FeedBurstRow: View {
    let burst: FeedBurst
    let avatar: Data?

    /// What they added / unlocked: country adds first (with flags), achievement titles for unlock
    /// bursts; the overflow past a few becomes "+N more".
    private var blurb: String {
        if burst.isAchievement {
            let titles = burst.events.compactMap { $0.achievementTitle }
            return String(localized: "Unlocked \(joined(titles))")
        }
        let names = burst.events
            .sorted { ($0.kind == PlaceKind.country.rawValue ? 0 : 1) < ($1.kind == PlaceKind.country.rawValue ? 0 : 1) }
            .map { e -> String in
                if let iso = e.countryISO2, e.kind == PlaceKind.country.rawValue {
                    return "\(countryFlag(iso)) \(e.localizedPlaceName ?? "")"
                }
                return e.localizedPlaceName ?? ""
            }
        return joined(names)
    }

    /// Join up to 3 items, with "+N more" for the rest.
    private func joined(_ items: [String]) -> String {
        let shown = items.prefix(3).joined(separator: ", ")
        let more = items.count - 3
        return more > 0 ? "\(shown)  " + String(localized: "+\(more) more") : shown
    }

    var body: some View {
        HStack(spacing: 12) {
            FriendAvatar(name: burst.friendName, hue: burst.colorHue, data: avatar, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(burst.friendName).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 6)
                    Text("Added to feed \(burst.detectedAt.formatted(.relative(presentation: .named)))")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                HStack(spacing: 5) {
                    if burst.isAchievement {
                        Image(systemName: "rosette").font(.caption)
                            .foregroundStyle(Color(red: 0.98, green: 0.78, blue: 0.25))
                    }
                    Text(blurb).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// Shown when you have friends but the feed has no activity yet (it builds up over time).
private struct FeedEmptyState: View {
    var body: some View {
        ContentUnavailableView {
            Label("No activity yet", systemImage: "sparkles")
        } description: {
            Text("When your friends add new places to their maps, they'll appear here. Pull to refresh, or open a friend from Manage Friends to see their map now.")
        }
        .background(Theme.background)
    }
}

/// Friendly first-run state with a single call to action (no friends yet).
private struct FriendsEmptyState: View {
    @Environment(AppState.self) private var appState
    let onShare: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 52))
                .foregroundStyle(appState.accent(for: .visited).gradient)
                .symbolEffect(.bounce, options: .nonRepeating)
            Text("Compare maps with friends")
                .font(.title3.weight(.semibold))
            Text("Share your link with someone you choose, and you'll both become friends. Your map is reachable only through your private invite code, never your name or account.")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button(action: onShare) {
                Label("Share my map", systemImage: "square.and.arrow.up")
                    .primaryCTA(fill: appState.accent(for: .visited))
            }
            .buttonStyle(.pressableSoft)
            .padding(.horizontal, 40).padding(.top, 4)
        }
        .frame(maxWidth: 460)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

#Preview {
    FriendsView()
        .environment(AppState())
        .modelContainer(for: Friend.self, inMemory: true)
        .preferredColorScheme(.dark)
}
