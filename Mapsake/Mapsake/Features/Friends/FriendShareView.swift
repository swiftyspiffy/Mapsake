//
//  FriendShareView.swift
//  Mapsake
//
//  The invite screen: a playful hero, the pitch, and a Continue button that publishes your
//  current map to iCloud and opens the iOS share sheet with your invite link. Friending is
//  mutual: whoever opens your link sees your map and becomes your friend, and you see theirs.
//  The link carries an opaque code (not your identity) and never changes.
//

import SwiftUI
import SwiftData
import OSLog
import CloudKit

struct FriendShareView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(MarkController.self) private var marks

    @State private var showCreateInvite = false
    @State private var showProfileEdit = false
    @State private var showAddFriend = false

    private let accent = Color(red: 0.0, green: 0.48, blue: 1.0)   // a deliberate friendly blue

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 22) {
                        FriendsHero()
                            .frame(height: 230)
                            .padding(.top, 8)

                        VStack(spacing: 10) {
                            Text("Mapsake Friends")
                                .font(.title2.weight(.bold))
                                .multilineTextAlignment(.center)
                            Text("Compare maps, passports and achievements with family and friends. Share your link, and whoever opens it becomes your friend: they see your map and you see theirs. The link carries only a private code, never your name or account.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 8)
                        }
                        .padding(.horizontal, 20)
                    }
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }

                if needsProfileSetup {
                    profileCallout
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)
                }

                continueButton
                    .padding(.horizontal, 20)
                    .padding(.bottom, 6)

                Button { showAddFriend = true } label: {
                    Label("Add nearby or by QR code", systemImage: "qrcode.viewfinder")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(.pressableSoft)
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }
            .background(Theme.background)
            .sheet(isPresented: $showAddFriend) { AddFriendView() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                    }
                }
            }
            .sheet(isPresented: $showCreateInvite) {
                CreateInviteView().environment(marks)
            }
            .sheet(isPresented: $showProfileEdit) {
                if let profile = marks.profile { ProfileEditView(profile: profile) }
            }
        }
    }

    private var continueButton: some View {
        Button {
            showCreateInvite = true
        } label: {
            Text("Share my invite link")
                .font(.headline)
                .frame(maxWidth: .infinity).padding(.vertical, 15)
                .background(Theme.controlTint, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .foregroundStyle(Theme.controlForeground)
        }
        .buttonStyle(.pressableSoft)
        .mapsakeSensoryFeedback(.impact(weight: .medium), trigger: showCreateInvite)
    }

    /// Your profile still looks default ("Me" / no photo), so a friend would see initials and a
    /// generic name on their end. Prompt to set them, without blocking sharing.
    private var needsProfileSetup: Bool {
        let name = (marks.profile?.displayName ?? "").trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name == "Me" || marks.profile?.avatarData == nil
    }

    private var profileCallout: some View {
        Button { showProfileEdit = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.exclamationmark")
                    .font(.title2)
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add your name and photo")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("So friends recognize you when they open your link.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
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
}

/// A playful hero: a faint globe field with three friendly faces holding little globes.
private struct FriendsHero: View {
    private let names = ["Dad", "Emma", "Robert"]
    private let styles: [CartoonFace.Style] = [.dad, .emma, .robert]
    private let hues = [0.08, 0.55, 0.75]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.10, green: 0.22, blue: 0.42),
                                              Color(red: 0.05, green: 0.10, blue: 0.22)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))

            // Faint scattered globes evoking a shared world.
            ForEach(0..<5, id: \.self) { i in
                Image(systemName: "globe")
                    .font(.system(size: [70, 40, 54, 34, 44][i]))
                    .foregroundStyle(.white.opacity(0.06))
                    .offset(x: [-110, 120, 70, -60, 130][i], y: [-70, -50, 70, 60, 40][i])
            }

            HStack(spacing: 18) {
                ForEach(0..<3, id: \.self) { i in
                    VStack(spacing: 8) {
                        ZStack(alignment: .bottomTrailing) {
                            CartoonFace(style: styles[i], hue: hues[i], size: 58)
                            Image(systemName: "globe.americas.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.white)
                                .background(Circle().fill(Color(red: 0.0, green: 0.48, blue: 1.0)).frame(width: 24, height: 24))
                                .offset(x: 4, y: 4)
                        }
                        Text(names[i]).font(.caption.weight(.semibold)).foregroundStyle(.white)
                    }
                    .offset(y: i == 1 ? -14 : 0)   // gently arc the middle friend up
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 20)
    }
}

/// A friendly cartoon face drawn with shapes (so it renders identically on the Simulator
/// and on device, unlike emoji), on a soft per-friend gradient. Memoji-ish, not a photo.
struct CartoonFace: View {
    enum Style { case dad, emma, robert }
    let style: Style
    var hue: Double = 0.55
    var size: CGFloat = 58

    private var skin: Color {
        switch style {
        case .dad: Color(red: 0.96, green: 0.80, blue: 0.68)
        case .emma: Color(red: 0.99, green: 0.84, blue: 0.74)
        case .robert: Color(red: 0.82, green: 0.62, blue: 0.47)
        }
    }
    private var hair: Color {
        switch style {
        case .dad: Color(red: 0.55, green: 0.56, blue: 0.60)      // greying
        case .emma: Color(red: 0.45, green: 0.27, blue: 0.13)     // brown
        case .robert: Color(red: 0.20, green: 0.16, blue: 0.13)   // near-black
        }
    }

    var body: some View {
        let s = size
        ZStack {
            Circle().fill(LinearGradient(
                colors: [Color(hue: hue, saturation: 0.42, brightness: 0.96),
                         Color(hue: hue, saturation: 0.60, brightness: 0.80)],
                startPoint: .topLeading, endPoint: .bottomTrailing))

            // Hair / beard masses that sit behind the head.
            if style == .emma {   // long hair framing the face
                Ellipse().fill(hair).frame(width: s * 0.62, height: s * 0.72).offset(y: s * 0.07)
            }
            if style == .robert {  // beard framing the jaw (face shows in front)
                Ellipse().fill(hair).frame(width: s * 0.58, height: s * 0.56).offset(y: s * 0.14)
            }

            // Ears.
            HStack(spacing: s * 0.44) {
                Circle().fill(skin).frame(width: s * 0.12, height: s * 0.12)
                Circle().fill(skin).frame(width: s * 0.12, height: s * 0.12)
            }
            .offset(y: s * 0.04)

            // Head.
            Ellipse().fill(skin).frame(width: s * 0.52, height: s * 0.6).offset(y: s * 0.04)

            // Hair on top (cap shape varies by style).
            hairTop(s)

            // Eyes.
            HStack(spacing: s * 0.16) {
                eye(s); eye(s)
            }
            .offset(y: -s * 0.02)

            // Glasses (Dad).
            if style == .dad {
                HStack(spacing: s * 0.04) {
                    lens(s); lens(s)
                }
                .offset(y: -s * 0.02)
            }

            // Mustache (Robert) — sells the beard without covering the smile.
            if style == .robert {
                Capsule().fill(hair).frame(width: s * 0.2, height: s * 0.055).offset(y: s * 0.09)
            }

            // Smile.
            SmileArc().stroke(Color(red: 0.5, green: 0.25, blue: 0.2), style: StrokeStyle(lineWidth: max(1.4, s * 0.03), lineCap: .round))
                .frame(width: s * 0.2, height: s * 0.12)
                .offset(y: s * 0.16)
        }
        .frame(width: s, height: s)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1.5))
    }

    private func eye(_ s: CGFloat) -> some View {
        Ellipse().fill(Color(white: 0.15)).frame(width: s * 0.07, height: s * 0.1)
    }

    private func lens(_ s: CGFloat) -> some View {
        Circle().strokeBorder(Color(white: 0.2), lineWidth: max(1, s * 0.02))
            .frame(width: s * 0.2, height: s * 0.2)
    }

    @ViewBuilder
    private func hairTop(_ s: CGFloat) -> some View {
        switch style {
        case .dad:    // short, slightly receding cap
            Ellipse().fill(hair).frame(width: s * 0.46, height: s * 0.34).offset(y: -s * 0.16)
        case .emma:   // neat top; the framing length comes from the hair behind
            Ellipse().fill(hair).frame(width: s * 0.5, height: s * 0.36).offset(y: -s * 0.15)
        case .robert: // tight buzz cap
            Ellipse().fill(hair).frame(width: s * 0.5, height: s * 0.3).offset(y: -s * 0.18)
        }
    }
}

/// A simple upward smile (a downward-bowing arc).
private struct SmileArc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                       control: CGPoint(x: rect.midX, y: rect.maxY * 1.6))
        return p
    }
}
