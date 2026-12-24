//
//  CreateInviteView.swift
//  Mapsake
//
//  The modal shown right before creating a friend invite link. It (1) shows how you'll appear to a
//  friend (your name + photo, with a nudge to set them if still default), (2) explains the privacy
//  model (photos never leave your device; only your locations, passport, and achievements are
//  shared), and (3) lets you choose how long the link stays valid. Creating mints a fresh
//  time-limited invite and opens the iOS share sheet.
//

import SwiftUI
import SwiftData
import OSLog
import CloudKit

/// How long a freshly created invite link stays valid.
enum InviteDuration: String, CaseIterable, Identifiable {
    case thirtyMinutes, oneDay, oneMonth, oneYear
    var id: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .thirtyMinutes: 30 * 60
        case .oneDay: 24 * 3600
        case .oneMonth: 30 * 24 * 3600
        case .oneYear: 365 * 24 * 3600
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .thirtyMinutes: "30 minutes"
        case .oneDay: "1 day"
        case .oneMonth: "1 month"
        case .oneYear: "1 year"
        }
    }

    static let `default`: InviteDuration = .oneDay
}

struct CreateInviteView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(MarkController.self) private var marks

    @State private var duration: InviteDuration = .default
    @State private var creating = false
    @State private var shareItem: ShareableFile?
    @State private var errorMessage: String?
    @State private var showProfileEdit = false

    private let accent = Color(red: 0.0, green: 0.48, blue: 1.0)

    private var displayName: String {
        let n = (marks.profile?.displayName ?? "").trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "Me" : n
    }
    private var avatarData: Data? { marks.profile?.avatarData }
    private var isDefaultProfile: Bool {
        let n = (marks.profile?.displayName ?? "").trimmingCharacters(in: .whitespaces)
        return n.isEmpty || n == "Me" || avatarData == nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    selfPreview
                    if isDefaultProfile { profileNudge }
                    privacyCard
                    durationCard
                }
                .padding()
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("Invite a friend")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) { createButton }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: $showProfileEdit) {
                if let profile = marks.profile { ProfileEditView(profile: profile) }
            }
            .sheet(item: $shareItem) { item in
                ActivityView(items: [item.url]).onDisappear { dismiss() }
            }
            .alert("Couldn't create invite", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    // MARK: How you'll appear

    private var selfPreview: some View {
        VStack(spacing: 10) {
            FriendAvatar(name: displayName, hue: 0.58, data: avatarData, size: 76)
            Text(displayName).font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
            Text("This is how you'll appear to your friend.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var profileNudge: some View {
        Button { showProfileEdit = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.exclamationmark")
                    .font(.title2).foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add your name and photo").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text("So friends recognize you, not a default name and initials.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent.opacity(0.25)))
        }
        .buttonStyle(.plain)
    }

    // MARK: Privacy

    private var privacyCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.shield.fill").font(.title2).foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 4) {
                Text("Your photos never leave your device").font(.subheadline.weight(.semibold))
                Text("Friends only see your locations on the globe and 2D map, your passport, and your achievements, plus the name and photo you set. Your photos themselves are never shared and never leave your device.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: Duration

    private var durationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("How long the link stays valid", systemImage: "clock")
                .font(.subheadline.weight(.semibold))
            Picker("How long the link stays valid", selection: $duration) {
                ForEach(InviteDuration.allCases) { d in Text(d.label).tag(d) }
            }
            .pickerStyle(.segmented)
            .mapsakeSensoryFeedback(.selection, trigger: duration)
            Text("Anyone who opens this link before it expires becomes your friend, and you become theirs. You can create a new link anytime.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var createButton: some View {
        Button {
            Task { await create() }
        } label: {
            HStack(spacing: 8) {
                if creating { ProgressView().tint(Theme.controlForeground) }
                Text(creating
                     ? String(localized: "Creating link…")
                     : String(localized: "Create invite link"))
            }
            .font(.headline)
            .frame(maxWidth: .infinity).padding(.vertical, 15)
            .background(Theme.controlTint, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .foregroundStyle(Theme.controlForeground)
        }
        .buttonStyle(.pressableSoft)
        .disabled(creating)
        .padding(.horizontal, 20).padding(.bottom, 10)
        .background(.bar)
    }

    @MainActor
    private func create() async {
        creating = true
        defer { creating = false }
        // Ask for notification permission so we can tell you when someone accepts. The system only
        // prompts once; later calls just return the current status.
        _ = await NotificationService.requestAuthorization()
        do {
            let url = try await FriendSharing.createInviteLink(
                marks: marks, profile: marks.profile, context: context, duration: duration.seconds)
            Log.sync.info("Created invite link (duration \(duration.rawValue, privacy: .public))")
            shareItem = ShareableFile(url: url)
        } catch {
            Log.sync.error("Create invite link failed")
            if let ck = error as? CKError {
                errorMessage = "Couldn't reach iCloud (error \(ck.errorCode)). Make sure you're signed into iCloud, then try again."
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }
}
