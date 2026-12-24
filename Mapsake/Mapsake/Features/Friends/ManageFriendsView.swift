//
//  ManageFriendsView.swift
//  Mapsake
//
//  Managing Friends in the mutual, universal-link model: re-share your own invite link (anyone
//  who opens it becomes your friend, and you become theirs), and review or remove the friends
//  you have. There are no per-friend lens toggles anymore: your link shares your whole map, the
//  same way "anyone with the link can view" worked before, just simpler and mutual. Per-friend
//  update notifications still live on each friend's detail screen.
//

import SwiftUI
import SwiftData
import OSLog
import CloudKit

struct ManageFriendsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(MarkController.self) private var marks
    @Query(sort: \Friend.addedAt, order: .reverse) private var friends: [Friend]

    @State private var confirmStop = false
    @State private var stopping = false
    @State private var stopFailed = false
    @State private var showCreateInvite = false
    @State private var pendingRemoval: Friend?
    @State private var removalError: String?

    @MainActor
    private func stopSharing() async {
        guard !stopping, let profile = marks.profile else { stopFailed = true; return }
        stopping = true
        defer { stopping = false }
        do {
            let codes = Set([profile.shareCode, FriendSharing.recoveredShareCode].compactMap { $0 })
            for code in codes where !code.isEmpty {
                try await FriendShareService.shared.retireMyMap(code: code)
            }
            guard marks.profile?.id == profile.id, profile.shareCode.map(codes.contains) ?? true else {
                stopFailed = true
                return
            }
            profile.shareCode = nil
            try context.save()
            FriendSharing.clearRecoveryIdentity()
            UserDefaults.standard.removeObject(forKey: "friends.lastPublishedSignature")
        } catch {
            stopFailed = true
        }
    }

    private var current: [Friend] { friends.filter { $0.isIncoming } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showCreateInvite = true
                    } label: {
                        Label("Share my invite link", systemImage: "square.and.arrow.up")
                    }
                    .mapsakeSensoryFeedback(.impact(weight: .medium), trigger: showCreateInvite)
                } footer: {
                    Text("Send this link to anyone. When they open it before it expires, you'll both become friends: they'll see your map and you'll see theirs.")
                }

                Section {
                    if current.isEmpty {
                        ContentUnavailableView("No friends yet",
                                               systemImage: "person.2",
                                               description: Text("Share your invite link above, or open a friend's link, to start comparing maps."))
                    } else {
                        ForEach(current) { friend in
                            // Inline destination capturing the Friend directly. (A value-based
                            // NavigationLink + navigationDestination(for: UUID) re-looked-up the row
                            // by id, and after a reinstall the CloudKit re-sync + Friend.dedupe could
                            // delete/replace that row, so the lookup failed and pushed a blank screen.)
                            NavigationLink {
                                FriendDetailView(friend: friend)
                            } label: {
                                HStack(spacing: 12) {
                                    FriendAvatar(name: friend.displayName, hue: friend.colorHue, data: friend.sharedProfile?.avatar, size: 38)
                                    Text(friend.displayName)
                                }
                            }
                            .accessibilityIdentifier("friends.manage.friend.\(friend.id.uuidString)")
                            .contextMenu {
                                Button("Remove friend", role: .destructive) { pendingRemoval = friend }
                            }
                        }
                        .onDelete { offsets in
                            guard let i = offsets.first else { return }
                            pendingRemoval = current[i]
                        }
                    }
                } header: {
                    if !current.isEmpty {
                        Text("Your friends")
                    }
                } footer: {
                    if !current.isEmpty {
                        Text("Tap a friend to open their map, passport, and achievements. Swipe to remove them from your device, which stops showing their map here; it doesn't change their map or yours.")
                    }
                }
                if marks.profile?.shareCode != nil || FriendSharing.recoveredShareCode != nil {
                    Section {
                        Button("Stop sharing with everyone", role: .destructive) { confirmStop = true }
                    } footer: {
                        Text("This retires your current Friends map and all its invites. Send new invites to share again. Copies already saved by others may remain.")
                    }
                }
            }
            .disabled(stopping)
            .confirmationDialog("Stop sharing with everyone", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Stop sharing", role: .destructive) { Task { await stopSharing() } }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Couldn’t stop sharing. Check iCloud and try again.", isPresented: $stopFailed) {
                Button("OK") {}
            }
            .navigationTitle("Manage Friends")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showCreateInvite) { CreateInviteView().environment(marks) }
            .alert(
                Text("Remove \(pendingRemoval?.displayName ?? "")?"),
                isPresented: Binding(
                    get: { pendingRemoval != nil },
                    set: { if !$0 { pendingRemoval = nil } }
                ),
                presenting: pendingRemoval
            ) { friend in
                Button("Remove friend", role: .destructive) { remove(friend) }
                Button("Cancel", role: .cancel) {
                    Log.sync.debug("Cancelled removing friend")
                }
            } message: { _ in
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
    }

    private func remove(_ friend: Friend) {
        do {
            try FriendRemovalService.remove(friend, in: context)
        } catch {
            removalError = error.localizedDescription
        }
    }
}
