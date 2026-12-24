//
//  PublicShareView.swift
//  Mapsake
//
//  "Share my map publicly": one screen to publish a public, browser-viewable link
//  (share.mapsake.app/m/<id>) and control exactly what it shows. The master toggle is OFF by
//  default; nothing is published until the user turns it on. The map snapshot lives in CloudKit
//  (a dedicated PublicSnapshot record); mapsake.app holds only the link state (on/off, password,
//  expiry, surfaces). Turning it off deletes both, so the link dies immediately.
//
//  iOS-only (CloudKit + the website API); not in the read-only tvOS viewer / App Clip.
//

import SwiftUI
import SwiftData
import OSLog
import CloudKit
import UIKit
import CoreImage.CIFilterBuiltins

struct PublicShareView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    // Local mirrors of the persisted state (loaded from Profile on appear), so a control change can
    // be validated + synced explicitly rather than writing through the model on every keystroke.
    @State private var isOn = false
    @State private var surfaces = PublicShareSurface.defaultCases
    @State private var lenses: Set<TravelStatus> = Set(TravelStatus.allCases)
    @State private var requirePassword = false
    @State private var password = ""

    @State private var busy = false
    @State private var statusText: LocalizedStringKey?
    @State private var errorMessage: String?
    @State private var shareItem: ShareableFile?
    @State private var copied = false
    @State private var loaded = false

    // Custom link editor.
    @State private var customSlug = ""
    @State private var slugStatus: SlugStatus = .idle
    @State private var slugCheckTask: Task<Void, Never>?
    enum SlugStatus: Equatable { case idle, checking, ok, reclaimable, taken, invalid, current }

    private let accent = Color(red: 0.0, green: 0.48, blue: 1.0)

    private var profile: Profile? { marks.profile }
    private var shareId: String? { profile?.publicShareId }

    var body: some View {
        if HostedServices.enabled {
            content
        } else {
            ContentUnavailableView("Unavailable in this build", systemImage: "network.slash")
        }
    }

    private var content: some View {
        List {
            explainerSection
            masterSection
            if isOn, let id = shareId {
                linkSection(id: id)
                customLinkSection
                visibilitySection
                lensesSection
                privacySection
            }
        }
        .navigationTitle("Public link")
        #if !targetEnvironment(macCatalyst)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .onAppear(perform: loadFromProfile)
        .onChange(of: customSlug) { _, v in validateSlug(v) }
        .alert("Public sharing", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(errorMessage ?? "") }
        .sheet(item: $shareItem) { ActivityView(items: [$0.url]) }
    }

    // MARK: Explainer (what it does + privacy)

    private var explainerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Label("Share your map on the web", systemImage: "globe")
                    .font(.headline)
                Text("Publish a link anyone can open in a browser to see your map, no app needed.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Divider()
                privacyRow("lock.icloud.fill", "Your data stays in your iCloud and Apple's systems. It never touches any developer servers.")
                privacyRow("photo.on.rectangle.angled", "Your photos never leave your device. They're not uploaded and never appear on the share page.")
                privacyRow("hand.raised.fill", "Nothing is shared until you turn it on, and turning it off removes the link.")
            }
            .padding(.vertical, 4)
        }
    }

    private func privacyRow(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(accent)
                .frame(width: 22)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Master toggle

    private var masterSection: some View {
        Section {
            Toggle(isOn: Binding(get: { isOn }, set: { toggleMaster($0) })) {
                Label("Share my map publicly", systemImage: "globe")
            }
            .disabled(busy)
            .mapsakeSensoryFeedback(.selection, trigger: isOn)
            if busy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(statusText ?? LocalizedStringKey("Working…"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text("Anyone with the link can view your map in a web browser, no app needed. Your data stays in your iCloud; mapsake.app only holds the link settings. Turn this off to disable the link instantly.")
        }
    }

    // MARK: Link

    private func linkSection(id: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(PublicMapLink.display(for: id))
                    .font(.callout.monospaced())
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .lineLimit(1).minimumScaleFactor(0.6)
                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = PublicMapLink.url(for: id)?.absoluteString
                        withAnimation { copied = true }
                        Task { try? await Task.sleep(for: .seconds(2)); withAnimation { copied = false } }
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.pressableSoft)
                    Button {
                        if let url = PublicMapLink.url(for: id) { shareItem = ShareableFile(url: url) }
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.pressableSoft)
                }
            }
            .padding(.vertical, 2)

            if let img = qrImage(for: id) {
                VStack(spacing: 6) {
                    Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
                        .frame(width: 180, height: 180)
                        .padding(10).background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Text("Scan to open the map").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }

            Link(destination: PublicMapLink.url(for: id) ?? URL(string: "https://\(PublicMapLink.host)")!) {
                Label("Open public page", systemImage: "safari")
            }
        } header: {
            Text("Your public link")
        }
    }

    // MARK: Custom link

    private var customLinkSection: some View {
        Section {
            TextField("your-name", text: $customSlug)
                .autocorrectionDisabled()
                #if !targetEnvironment(macCatalyst)
                .textInputAutocapitalization(.never)
                #endif
                .disabled(busy)
            slugStatusRow
            Button {
                Task { await applyCustomLink() }
            } label: {
                Text(slugStatus == .reclaimable
                     ? String(localized: "Take back this link")
                     : String(localized: "Use this link"))
            }
                .disabled(busy || (slugStatus != .ok && slugStatus != .reclaimable))
        } header: {
            Text("Custom link")
        } footer: {
            Text("Choose a memorable link: letters, numbers, and hyphens, 3 to 30 characters. Changing it releases your current link for others to use.")
        }
    }

    @ViewBuilder private var slugStatusRow: some View {
        switch slugStatus {
        case .idle: EmptyView()
        case .checking:
            HStack(spacing: 8) { ProgressView(); Text("Checking…") }.font(.footnote).foregroundStyle(.secondary)
        case .ok:
            Label("Available", systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(.green)
        case .reclaimable:
            Label("This is your link. Take it back.", systemImage: "arrow.uturn.backward.circle.fill").font(.footnote).foregroundStyle(.green)
        case .taken:
            Label("That link is taken", systemImage: "xmark.circle.fill").font(.footnote).foregroundStyle(.red)
        case .invalid:
            Label("Use letters, numbers, and hyphens (3 to 30 characters).", systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
        case .current:
            Text("This is your current link.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// Debounced live validation: format pre-check + server availability.
    private func validateSlug(_ raw: String) {
        slugCheckTask?.cancel()
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { slugStatus = .idle; return }
        if s == shareId { slugStatus = .current; return }
        slugStatus = .checking
        slugCheckTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if Task.isCancelled { return }
            let r = await PublicShareService.shared.checkSlug(s)
            if Task.isCancelled || customSlug.trimmingCharacters(in: .whitespaces) != s { return }
            slugStatus = !r.valid ? .invalid : (r.reclaimable ? .reclaimable : (r.available ? .ok : .taken))
        }
    }

    /// Switch to a custom slug. We publish the snapshot to the new slug FIRST: CloudKit only lets the
    /// record's creator write it, so this succeeds for a brand-new slug or one you already own (a
    /// reclaim after losing the manageKey) and fails if someone else owns it, which is exactly the
    /// ownership gate we want. Then we register/reclaim the link state (the server re-issues a key to
    /// the rightful CloudKit owner) and release the old link + record.
    @MainActor
    private func applyCustomLink() async {
        guard let p = profile, let oldId = p.publicShareId, let oldKey = p.publicManageKey, !busy else { return }
        let newId = customSlug.trimmingCharacters(in: .whitespaces)
        guard slugStatus == .ok || slugStatus == .reclaimable, newId != oldId else { return }
        busy = true; statusText = "Updating your link…"
        defer { busy = false; statusText = nil }
        let pw = (requirePassword && !password.isEmpty) ? password : nil
        do {
            // Publish to the new slug first. If someone else owns that CloudKit record this throws
            // (permission denied) and we abort without touching the current link.
            let secret = PublicShareService.newManagementKey()
            try await publishSnapshot(id: newId, key: secret)
            let newKey = try await PublicShareService.shared.createShare(
                id: newId, surfaces: surfaces, enabled: true, expiresAt: p.publicShareExpiresAt, password: pw, key: secret)
            await PublicShareService.shared.deleteShare(id: oldId, manageKey: oldKey)
            await PublicShareService.shared.deletePublicSnapshot(recordName: oldId)
            Keychain.set(nil, for: passwordKey(oldId))
            if let pw { Keychain.set(pw, for: passwordKey(newId)) }
            p.publicShareId = newId; p.publicManageKey = newKey
            persistLinkToKeychain(id: newId, key: newKey)
            p.publicShareHasPassword = (pw != nil); p.publicShareUpdatedAt = .now
            context.saveLogging()
            customSlug = ""; slugStatus = .idle
            Log.sync.info("Public link changed to a custom slug")
        } catch {
            present(error)
        }
    }

    // MARK: What's visible

    private var visibilitySection: some View {
        Section {
            ForEach(PublicShareSurface.allCases) { surface in
                Toggle(isOn: surfaceBinding(surface)) {
                    Label(surface.label, systemImage: surface.icon)
                }
                .disabled(busy)
            }
        } header: {
            Text("What's visible")
        } footer: {
            Text("Choose which parts of your map the public page shows. Maplight shares only generalized illumination. Parks & Heritage shares marked catalog places without notes or photos.")
        }
    }

    private var lensesSection: some View {
        Section {
            ForEach(TravelStatus.allCases) { lens in
                Toggle(isOn: Binding(get: { lenses.contains(lens) }, set: { _ in toggleLens(lens) })) {
                    Label(lens.localizedTitle, systemImage: lens.systemImage)
                }
                .disabled(busy)
            }
        } header: {
            Text("Lenses")
        } footer: {
            Text("Which of your lenses (visited, lived, next) are included.")
        }
    }

    // MARK: Privacy

    private var privacySection: some View {
        Section {
            Toggle(isOn: Binding(get: { requirePassword }, set: { setRequirePassword($0) })) {
                Label("Require a password", systemImage: "lock")
            }
            .disabled(busy)
            if requirePassword {
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    #if !targetEnvironment(macCatalyst)
                    .textInputAutocapitalization(.never)
                    #endif
                Button {
                    Task { await save(republishPayload: false) }
                } label: {
                    Text("Update password")
                }
                .disabled(busy || password.isEmpty)
            }

            Menu {
                ForEach(PublicShareExpiry.allCases) { option in
                    Button { setExpiry(option) } label: { Text(option.label) }
                }
            } label: {
                HStack {
                    Label("Link expires", systemImage: "clock")
                    Spacer()
                    expiryLabel.foregroundStyle(.secondary)
                }
            }
            .disabled(busy)

            Button(role: .destructive) {
                toggleMaster(false)
            } label: {
                Label("Stop sharing", systemImage: "xmark.circle")
            }
            .disabled(busy)
        } header: {
            Text("Privacy")
        } footer: {
            Text("A password is required to open the link. The link stops working after it expires. Stopping removes the published map and disables the link.")
        }
    }

    // MARK: Bindings + small helpers

    private func surfaceBinding(_ surface: PublicShareSurface) -> Binding<Bool> {
        Binding(
            get: { surfaces.contains(surface) },
            set: { on in
                if on { surfaces.insert(surface) }
                else if surfaces.count > 1 { surfaces.remove(surface) }   // keep at least one
                Task { await save(republishPayload: surface.requiresPayloadRepublish) }
            })
    }

    private func toggleLens(_ lens: TravelStatus) {
        if lenses.contains(lens) {
            if lenses.count > 1 { lenses.remove(lens) }   // keep at least one
        } else {
            lenses.insert(lens)
        }
        Task { await save(republishPayload: true) }
    }

    private var expiryLabel: Text {
        guard let date = profile?.publicShareExpiresAt else { return Text("Never") }
        return Text(date, format: .dateTime.month(.abbreviated).day().year())
    }

    private func qrImage(for id: String) -> UIImage? {
        guard let link = PublicMapLink.url(for: id) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.absoluteString.utf8)
        guard let out = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: State load / persist

    private func loadFromProfile() {
        guard !loaded, let p = profile else { return }
        loaded = true
        // Durability: if the Profile lost the manage key (a dropped CloudKit field, a reinstall), restore
        // the link identity from the iCloud Keychain so the user keeps their custom link + can manage it.
        if (p.publicManageKey ?? "").isEmpty,
           let kcKey = Keychain.get(PublicShareService.recoveryManageKey, synced: true), !kcKey.isEmpty,
           let kcId = Keychain.get(PublicShareService.recoveryShareIDKey, synced: true), !kcId.isEmpty {
            p.publicShareId = kcId
            p.publicManageKey = kcKey
            context.saveLogging()
            Log.sync.info("Restored public link identity from iCloud Keychain")
        }
        isOn = p.isPublicShareOn
        surfaces = PublicShareSurface.set(fromCSV: p.publicShareSurfaces)
        lenses = lensSet(fromCSV: p.publicShareLenses)
        requirePassword = p.publicShareHasPassword
        if let id = p.publicShareId, p.publicShareHasPassword {
            password = Keychain.get(passwordKey(id)) ?? ""
        }
    }

    private func lensSet(fromCSV csv: String?) -> Set<TravelStatus> {
        guard let csv, !csv.isEmpty else { return Set(TravelStatus.allCases) }
        let parsed = csv.split(separator: ",").compactMap { TravelStatus(rawValue: String($0)) }
        return parsed.isEmpty ? Set(TravelStatus.allCases) : Set(parsed)
    }

    private func lensCSV(_ set: Set<TravelStatus>) -> String {
        TravelStatus.allCases.filter(set.contains).map(\.rawValue).joined(separator: ",")
    }

    private func passwordKey(_ id: String) -> String { PublicShareService.passwordKey(for: id) }

    /// Mirror the link identity into the synced Keychain (survives reinstalls + syncs across devices).
    private func persistLinkToKeychain(id: String, key: String) {
        Keychain.set(id, for: PublicShareService.recoveryShareIDKey, synced: true)
        Keychain.set(key, for: PublicShareService.recoveryManageKey, synced: true)
    }
    private func clearLinkKeychain() {
        PublicShareService.clearRecoveryCredentials(for: profile?.publicShareId)
    }

    // MARK: Actions

    private func toggleMaster(_ on: Bool) {
        if on { Task { await enable() } }
        else { Task { await disable() } }
    }

    private func setRequirePassword(_ on: Bool) {
        requirePassword = on
        if !on { password = "" }
        // Turning the requirement off applies immediately; turning it on waits for a typed password
        // + the "Update password" button (so we never publish an empty password).
        if !on { Task { await save(republishPayload: false) } }
    }

    private func setExpiry(_ option: PublicShareExpiry) {
        let date = option.date(from: .now)
        profile?.publicShareExpiresAt = date
        Task { await save(republishPayload: false) }
    }

    /// First-time enable: mint an id, publish the snapshot + preview, register the link state.
    @MainActor
    private func enable() async {
        guard let p = profile, !busy else { return }
        busy = true; statusText = "Publishing your map…"
        defer { busy = false; statusText = nil }

        let id = p.publicShareId ?? PublicShareService.newShareId()
        do {
            let secret = PublicShareService.newManagementKey()
            try await publishSnapshot(id: id, key: secret)
            let pw = (requirePassword && !password.isEmpty) ? password : nil
            let key = try await PublicShareService.shared.createShare(
                id: id, surfaces: surfaces, enabled: true,
                expiresAt: p.publicShareExpiresAt, password: pw, key: secret)
            // Persist the link identity + settings on the (synced, private) Profile.
            p.publicShareId = id
            p.publicManageKey = key
            p.isPublicShareOn = true
            p.publicShareSurfaces = PublicShareSurface.csv(surfaces)
            p.publicShareLenses = lensCSV(lenses)
            p.publicShareHasPassword = (pw != nil)
            p.publicShareUpdatedAt = .now
            if let pw { Keychain.set(pw, for: passwordKey(id)) }
            persistLinkToKeychain(id: id, key: key)
            context.saveLogging()
            isOn = true
            requirePassword = (pw != nil)
            Log.sync.info("Public sharing enabled")
        } catch {
            // Never delete a pre-existing record if the registration response was lost.
            if p.publicShareId == nil { await PublicShareService.shared.deletePublicSnapshot(recordName: id) }
            isOn = false
            present(error)
        }
    }

    /// Master off: tear everything down so the link dies immediately.
    @MainActor
    private func disable() async {
        guard let p = profile, !busy else { return }
        busy = true; statusText = "Turning off…"
        defer { busy = false; statusText = nil }
        if let id = p.publicShareId {
            let profileKey = p.publicManageKey.flatMap { $0.isEmpty ? nil : $0 }
            let key = profileKey ?? Keychain.get(PublicShareService.recoveryManageKey, synced: true)
            guard let key, !key.isEmpty,
                  await PublicShareService.shared.deleteShare(id: id, manageKey: key) else {
                present(PublicShareError.badResponse)
                return
            }
            guard await PublicShareService.shared.deletePublicSnapshot(recordName: id) else {
                present(PublicShareError.badResponse)
                return
            }
            Keychain.set(nil, for: passwordKey(id))
        }
        p.publicShareId = nil
        p.publicManageKey = nil
        p.isPublicShareOn = false
        p.publicShareHasPassword = false
        p.publicShareExpiresAt = nil
        p.publicShareUpdatedAt = .now
        clearLinkKeychain()
        context.saveLogging()
        isOn = false
        password = ""
        requirePassword = false
        Log.sync.info("Public sharing disabled")
    }

    /// A settings change while sharing is on: optionally rebuild the published snapshot (when the
    /// lens selection changed), then update the link state on mapsake.app.
    @MainActor
    private func save(republishPayload: Bool) async {
        guard isOn, let p = profile, let id = p.publicShareId, let key = p.publicManageKey, !busy else { return }
        busy = true; statusText = republishPayload ? "Updating your map…" : "Saving…"
        defer { busy = false; statusText = nil }
        do {
            // Migrate older plaintext snapshots before applying access changes.
            if republishPayload || !key.hasPrefix("v2.") { try await publishSnapshot(id: id, key: key) }
            let action = passwordAction(currentlyHasPassword: p.publicShareHasPassword)
            let pw = action == .set ? password : nil
            try await PublicShareService.shared.updateShare(
                id: id, manageKey: key, enabled: true, surfaces: surfaces,
                expiresAt: p.publicShareExpiresAt, passwordAction: action, password: pw)
            p.publicShareSurfaces = PublicShareSurface.csv(surfaces)
            p.publicShareLenses = lensCSV(lenses)
            switch action {
            case .set: p.publicShareHasPassword = true; Keychain.set(password, for: passwordKey(id))
            case .clear: p.publicShareHasPassword = false; Keychain.set(nil, for: passwordKey(id))
            case .keep: break
            }
            p.publicShareUpdatedAt = .now
            context.saveLogging()
            Log.sync.info("Public link settings saved")
        } catch {
            present(error)
        }
    }

    /// Decide what to do with the password on an update: clear it when the toggle is off, set it when
    /// the toggle is on and a (changed/new) password is typed, otherwise leave it untouched.
    private func passwordAction(currentlyHasPassword: Bool) -> PublicShareService.PasswordAction {
        if !requirePassword { return currentlyHasPassword ? .clear : .keep }
        if !password.isEmpty { return .set }
        return .keep
    }

    /// Build the payload + preview and publish the CloudKit record (off-main encode is inside the service).
    @MainActor
    private func publishSnapshot(id: String, key: String) async throws {
        let avatar = (profile?.avatarData).flatMap { ProfileEditView.downscaledJPEG($0, maxDimension: 256) ?? $0 }
        let payload = PublicMapPayload.build(from: marks, appState: appState, profile: profile,
                                             avatar: avatar, lenses: lenses,
                                             includeMaplight: surfaces.contains(.maplight),
                                             includeFeaturedDestinations: surfaces.contains(.parks))
        let preview = surfaces.isDisjoint(with: [.atlas, .map]) ? Data() : PublicPreviewRenderer.renderJPEG(marks: marks, appState: appState, lenses: lenses)
        try await PublicShareService.shared.publishPublicSnapshot(payload, previewJPEG: preview, recordName: id, key: key, surfaces: surfaces)
    }

    private func present(_ error: Error) {
        Log.sync.error("Public sharing error")
        if let ck = error as? CKError {
            errorMessage = String(localized: "Couldn't reach iCloud (error \(ck.errorCode)). Make sure you're signed into iCloud, then try again.")
        } else {
            errorMessage = error.localizedDescription
        }
    }
}
