//
//  FeedbackView.swift
//  Mapsake
//
//  Send the developer a bug report, feature request, or note — optionally with
//  screenshots/recordings and recent app logs. Submitting POSTs to mapsake.app
//  (the one network call in an otherwise offline app; a footer note discloses it).
//

import SwiftUI
import PhotosUI
import SwiftData
import UniformTypeIdentifiers
import OSLog

struct FeedbackView: View {
    private let origin: FeedbackDiagnosticOrigin
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(MarkController.self) private var marks
    @AppStorage(MovementFeature.defaultsKey) private var movementEnabled = MovementFeature.defaultEnabled

    enum Category: String, CaseIterable, Identifiable {
        case bug = "Bug / Error"
        case feature = "Feature Request"
        case gamesSuggestion = "Games Suggestion"
        case passportNFC = "Passport NFC Feedback"
        case thermal = "Phone Getting Hot"
        case other = "Other"
        var id: String { rawValue }
        /// UI label; the rawValue stays the API wire value FeedbackService.submit sends.
        var label: LocalizedStringKey {
            switch self {
            case .bug: "Bug / Error"
            case .feature: "Feature Request"
            case .gamesSuggestion: "Games Suggestion"
            case .passportNFC: "Passport NFC Feedback"
            case .thermal: "Phone Getting Hot"
            case .other: "Other"
            }
        }
    }

    /// Which file is being prepared, shown as a stage in the sending overlay.
    enum SendStage {
        case idle, photos, countryDiag, passportTripsDiag, friendsDiag, iCloudDiag, movement, performance, logs, sending
        var label: LocalizedStringKey {
            switch self {
            case .idle, .sending: "Sending"
            case .photos: "Preparing photos and videos"
            case .countryDiag: "Preparing country diagnostics"
            case .passportTripsDiag: "Preparing Passport and Trips diagnostics"
            case .friendsDiag: "Preparing friends diagnostics"
            case .iCloudDiag: "Preparing iCloud sync diagnostics"
            case .movement: "Preparing detailed Movement data"
            case .performance: "Preparing performance diagnostics"
            case .logs: "Preparing logs"
            }
        }
    }

    @State private var category: Category = .bug
    @State private var message = ""
    @State private var contact = ""
    @State private var includeLogs = false
    @State private var includeICloudDiag = false
    @State private var includeMapDiag = false
    @State private var includePassportTripsDiag = false
    @State private var includeFriendsDiag = false
    @State private var includeStorageDiag = false
    @State private var includeMovementData = false
    @State private var movementDays = 7
    @State private var storageReport: StorageDiagnostics.Report?
    @State private var storageAttachment: Data?
    @State private var picks: [PhotosPickerItem] = []
    @State private var sending = false
    @State private var stage: SendStage = .idle   // which file is being prepared (sending overlay)
    @State private var progress: Double = 0
    @State private var completedSteps = 0
    @State private var totalSteps = 1
    @State private var pendingUploads: [FeedbackService.PendingUploadSummary] = []
    @State private var sentOK = false
    @State private var resultText: String?
    @State private var showResult = false
    @State private var confirmDetailedStorage = false
    @State private var detailedResume: FeedbackService.PendingUploadSummary?

    init(preselectICloudDiagnostics: Bool = false, preselectedCategory: Category? = nil,
         origin: FeedbackDiagnosticOrigin = .standard) {
        self.origin = origin
        _includeStorageDiag = State(initialValue: origin.includesDetailedStorage)
        _includeICloudDiag = State(initialValue: preselectICloudDiagnostics)
        _category = State(initialValue: preselectedCategory ?? .bug)
    }

    private var canSend: Bool {
        !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending
            && (!includeStorageDiag || storageAttachment != nil)
    }
    private var visiblePendingUploads: [FeedbackService.PendingUploadSummary] {
        pendingUploads.filter { movementEnabled || !$0.requiresMovementDataConsent }
    }

    static func shouldIncludePerformance(category: Category, includeLogs: Bool) -> Bool {
        includeLogs || category == .thermal
    }

    private var includePerformance: Bool {
        Self.shouldIncludePerformance(category: category, includeLogs: includeLogs)
    }

    private var detailsPrompt: LocalizedStringKey {
        category == .thermal
            ? "Tell us what you were doing when your phone became warm…"
            : "Describe the bug or your idea…"
    }

    var body: some View {
        if HostedServices.enabled {
            content
        } else {
            ContentUnavailableView("Unavailable in this build", systemImage: "network.slash")
        }
    }

    private var content: some View {
        Form {
            if origin.includesDetailedStorage {
                Section {
                    Label("Detailed storage feedback", systemImage: "doc.text.magnifyingglass")
                    Text("This entry point includes original filenames, relative paths, sizes, dates, permissions, and file identifiers. Names can reveal personal information. File contents, photos, and credentials are not included. Turn off storage diagnostics to exclude this report.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("feedback.detailedStorageNotice")
            }
            if !visiblePendingUploads.isEmpty {
                Section {
                    ForEach(visiblePendingUploads) { pending in
                        Button {
                            if pending.requiresDetailedStorageConsent || pending.requiresMovementDataConsent {
                                detailedResume = pending
                                confirmDetailedStorage = true
                            } else { Task { await resume(pending) } }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Resume interrupted feedback", systemImage: "arrow.clockwise.icloud")
                                    .font(.headline)
                                Text(pending.message).lineLimit(2).font(.caption).foregroundStyle(.secondary)
                                if pending.requiresMovementDataConsent {
                                    Text("Includes the original Movement attachment. Current toggles do not change this interrupted upload.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(sending)
                    }
                } footer: {
                    Text("Already uploaded components are kept and will not be sent again.")
                }
            }
            Section("Type") {
                Picker("Type", selection: $category) {
                    ForEach(Category.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("feedback.type")
            }

            Section("Details") {
                TextField(detailsPrompt, text: $message, axis: .vertical)
                    .lineLimit(4...10)
                    .accessibilityIdentifier("feedback.details")
            }

            if category == .thermal {
                Section {
                    Label("Recent performance snapshot included", systemImage: "thermometer.high")
                        .accessibilityIdentifier("feedback.thermalNotice")
                } footer: {
                    Text("The performance snapshot includes recent CPU use, thermal state, battery level, memory, screen context, and frame timing. It does not include your locations, photos, passport details, travel records, or friends unless you separately enable another diagnostic option below.")
                }
            }

            Section {
                PhotosPicker(selection: $picks, maxSelectionCount: 5, matching: .any(of: [.images, .videos])) {
                    Label(picks.isEmpty ? "Attach photos or videos" : "\(picks.count) attached",
                          systemImage: "paperclip")
                }
                if !picks.isEmpty {
                    Button("Remove attachments", role: .destructive) { picks = [] }
                        .font(.caption)
                }
            } header: {
                Text("Attachments")
            } footer: {
                Text("Optional. Add screenshots or a screen recording (up to 5).")
            }

            Section {
                TextField("Email, Discord, or Telegram", text: $contact)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Contact (optional)")
            } footer: {
                Text("If you leave a way to reach you, the developer may follow up to discuss your feedback. Leave blank to stay anonymous.")
            }

            Section {
                Toggle(isOn: $includeLogs) {
                    Label("Include app logs", systemImage: "doc.text.magnifyingglass")
                }
                .accessibilityIdentifier("feedback.includeLogs")
            } footer: {
                Text("Attaches recent diagnostic logs, performance metrics, and your Image Database stats (photo index summary) to help track down issues.")
            }

            Section {
                Toggle(isOn: $includeStorageDiag) {
                    Label("Include storage diagnostics", systemImage: "externaldrive")
                }
                .accessibilityIdentifier("feedback.includeStorageDiagnostics")
                if includeStorageDiag {
                    if let report = storageReport {
                        LabeledContent("Device capacity", value: storageBytes(report.capacity?.totalBytes))
                        LabeledContent("Available storage", value: storageBytes(report.capacity?.availableBytes))
                        LabeledContent("App files measured", value: storageBytes(report.logicalBytes))
                            .accessibilityIdentifier("feedback.storageMeasured")
                        if !report.complete {
                            Label("Partial storage report", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.secondary)
                        }
                        if storageAttachment == nil {
                            Text("Storage report could not be prepared. Turn this option off and on to retry.")
                        }
                    } else {
                        ProgressView("Measuring storage")
                    }
                }
            } footer: {
                if origin.includesDetailedStorage {
                    Text("Includes every measured file, not just the largest files. Scans are limited to 50,000 entries, 10 seconds, and 24 MB of file metadata. Any limit or access error is marked as a partial report. Nothing is sent until you confirm Send feedback.")
                } else {
                    Text("Optional. Includes app and shared-container file sizes, cache and database sizes, file ages, and the device capacity and available storage shown above. Private filenames are hidden. No file contents, photos, travel records, or credentials are included, and no files are changed. Sent only with this feedback to diagnose storage issues.")
                }
            }

            Section {
                Toggle(isOn: $includeICloudDiag) {
                    Label("Include iCloud diagnostics", systemImage: "icloud")
                }
                .accessibilityIdentifier("feedback.includeICloudDiagnostics")
            } footer: {
                Text("This opt-in report includes raw iCloud and CloudKit identifiers, device and network details, sync events and errors, and the complete local records stored for syncing, including travel, Friends, and passport metadata. It never includes photos, passwords, API keys, authentication tokens, signing keys, or raw public-link management keys.")
            }

            Section {
                Toggle(isOn: $includeMapDiag) {
                    Label("Include country diagnostics", systemImage: "map")
                }
            } footer: {
                Text("Best for diagnosing why a country is or isn't showing. Adds a per-country breakdown of which of your photos put each country on the map, with each photo's location, date, and device, and which were filtered out and why. The photos themselves are never sent, only this location data.")
            }

            Section {
                Toggle(isOn: $includeFriendsDiag) {
                    Label("Include friends diagnostics", systemImage: "person.2")
                }
            } footer: {
                Text("Includes sharing status and checks whether your map and your friends’ maps are reachable in iCloud. Includes place names, but no photos or sharing codes.")
            }

            Section {
                Toggle(isOn: $includePassportTripsDiag) {
                    Label("Include Passport and Trips diagnostics", systemImage: "calendar.badge.clock")
                }
            } footer: {
                Text("Best for diagnosing missing places, flags, dates, or trips. Adds your place names, coordinates, country identifiers, visit dates, import source, and generated or saved trip grouping. Photos, trip notes, and credentials are never included.")
            }

            if movementEnabled {
                Section {
                    Toggle(isOn: $includeMovementData) {
                        Label("Include detailed Movement data", systemImage: "figure.walk")
                    }.accessibilityIdentifier("feedback.includeMovementData")
                    if includeMovementData {
                        Picker("Movement period", selection: $movementDays) {
                            Text("Last 24 hours").tag(1); Text("Last seven days").tag(7)
                            Text("Last 30 days").tag(30); Text("All saved history").tag(0)
                        }
                    }
                } footer: {
                    Text("Optional. Sends exact locations and timestamps for the selected period, device sources, transport estimates, accuracy, and saved corrections, preferences, and private place names to the developer. Existing deletions are respected. Photos and credentials are excluded. Nothing is prepared or sent until you confirm Send feedback.")
                }
            }

            Section {
                Button {
                    if (movementEnabled && includeMovementData) || (origin.includesDetailedStorage && includeStorageDiag) {
                        detailedResume = nil
                        confirmDetailedStorage = true
                    } else { Task { await send() } }
                } label: {
                    HStack {
                        Spacer()
                        if sending { ProgressView() } else { Text("Send feedback").fontWeight(.semibold) }
                        Spacer()
                    }
                }
                .disabled(!canSend)
                .accessibilityIdentifier("feedback.send")
                .mapsakeSensoryFeedback(.impact(weight: .medium), trigger: sending)
            } footer: {
                Text("Submitting sends your feedback to mapsake.app over the network.")
            }
        }
        .accessibilityIdentifier("feedback.form")
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Feedback")
        .navigationBarTitleDisplayMode(.inline)
        .alert(sensitiveTitle, isPresented: $confirmDetailedStorage) {
            Button("Send feedback") {
                if let pending = detailedResume { Task { await resume(pending, allowMovementData: pending.requiresMovementDataConsent) } }
                else { Task { await send() } }
            }
            Button("Cancel", role: .cancel) { detailedResume = nil }
        } message: {
            Text(sensitiveMessage)
        }
        .alert("Feedback", isPresented: $showResult) {
            Button("OK") { if sentOK { dismiss() } }
        } message: {
            Text(resultText ?? "")
        }
        .overlay {
            if sending { sendingOverlay.transition(.opacity) }
        }
        .animation(.easeInOut(duration: 0.2), value: sending)
        .animation(.easeInOut(duration: 0.15), value: stage)
        .onChange(of: movementEnabled) { _, enabled in
            if !enabled { includeMovementData = false; detailedResume = nil; confirmDetailedStorage = false }
        }
        .task { pendingUploads = FeedbackService.pendingUploads(origin: origin) }
        .task(id: includeStorageDiag) {
            storageReport = nil
            storageAttachment = nil
            guard includeStorageDiag else { return }
            let level = origin.storageDetailLevel
            let task = Task.detached(priority: .utility) {
                let report = StorageDiagnostics.captureDevice(detailLevel: level)
                return (report, try? report.encoded())
            }
            let result = await withTaskCancellationHandler {
                await task.value
            } onCancel: { task.cancel() }
            guard !Task.isCancelled, includeStorageDiag else { return }
            storageReport = result.0
            storageAttachment = result.1
        }
    }

    private var sensitiveTitle: String {
        (detailedResume?.requiresMovementDataConsent ?? includeMovementData)
            ? String(localized: "Send detailed Movement data?") : String(localized: "Send detailed storage report?")
    }
    private var sensitiveMessage: String {
        let movement = detailedResume?.requiresMovementDataConsent ?? includeMovementData
        let storage = detailedResume?.requiresDetailedStorageConsent ?? (origin.includesDetailedStorage && includeStorageDiag)
        if movement && storage {
            return String(localized: "Exact Movement locations, times, private place names, and original storage filenames and paths will be sent to the developer at mapsake.app. They can reveal your routines and personal information. Send only if you want to share these details for debugging.")
        }
        if movement {
            return String(localized: "Exact Movement locations, times, and saved private place names will be sent to the developer at mapsake.app. They can reveal your routines and personal information. Send only if you want to share these details for debugging.")
        }
        return String(localized: "Original filenames and relative paths will be sent to the developer at mapsake.app. They may reveal personal information. File contents are not sent.")
    }

    /// A blocking progress card while feedback is being prepared + uploaded, so a slow upload (a
    /// video can take a while) shows real progress instead of looking frozen.
    private var sendingOverlay: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "paperplane.fill")
                    .font(.largeTitle).foregroundStyle(.tint)
                Text("Sending feedback").font(.headline)
                ProgressView(
                    value: Double(completedSteps) + (stage == .sending ? progress : 0),
                    total: Double(max(1, totalSteps))
                )
                .progressViewStyle(.linear).tint(.accentColor).frame(width: 220)
                Text(stage.label).font(.subheadline).foregroundStyle(.secondary)
                Text("Step \(min(totalSteps, completedSteps + 1)) of \(totalSteps)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
            }
            .padding(28)
            .frame(maxWidth: 300)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(radius: 20)
        }
    }

    private func send() async {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        // Screenshot journeys exercise the consent dialog and cancel. They must never submit
        // their synthetic report if a driver misses the toggle or confirmation control.
        if ProcessInfo.processInfo.arguments.contains("-movementPreview") {
            preconditionFailure("Movement screenshot journeys must never submit feedback")
        }
        #endif
        let wantsMovementData = MovementFeature.isEnabled() && includeMovementData
        sending = true
        progress = 0
        completedSteps = 0
        totalSteps = 1
            + (picks.isEmpty ? 0 : 1)
            + (includeMapDiag ? 1 : 0)
            + (includePassportTripsDiag ? 1 : 0)
            + (includeFriendsDiag ? 1 : 0)
            + (includeICloudDiag ? 1 : 0)
            + (wantsMovementData ? 1 : 0)
            + (includePerformance ? 1 : 0)
            + (includeLogs ? 1 : 0)

        // Each dataset is prepared as its own stage (so the overlay can say which file it's on); only
        // steps that actually run set a stage, so a skipped one isn't shown.

        // 1. Photos & videos.
        var attachments: [FeedbackService.Attachment] = []
        if !picks.isEmpty {
            stage = .photos
            for (i, item) in picks.enumerated() {
                let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
                if isVideo {
                    // Load the clip as a file (not into RAM) and transcode it down before upload.
                    guard let picked = try? await item.loadTransferable(type: PickedVideo.self) else { continue }
                    defer { TemporaryFileStore.remove(picked.url) }
                    guard let data = await MediaCompression.compressedVideoData(at: picked.url) else { continue }
                    attachments.append(.init(data: data, filename: "attachment\(i).mp4", mime: "video/mp4"))
                } else {
                    guard let raw = try? await item.loadTransferable(type: Data.self) else { continue }
                    // Decode + downscale off-main: a 48MP original froze the Send flow for a beat.
                    let data = await Task.detached(priority: .userInitiated) { MediaCompression.downscaledJPEG(raw) }.value
                    attachments.append(.init(data: data, filename: "attachment\(i).jpg", mime: "image/jpeg"))
                }
            }
            completedSteps += 1
        }

        // 2. Country diagnostics (opt-in): snapshot the marks on the main actor, build the heavy
        // per-country/photo dataset OFF the main thread.
        var countryDiag = ""
        if includeMapDiag {
            stage = .countryDiag
            let markInfos: [CountryDiagnostics.MarkInfo] = marks.marks.compactMap { m in
                guard let iso = m.countryISO2.map(normalizedISO2), !iso.isEmpty else { return nil }
                return CountryDiagnostics.MarkInfo(iso2: iso, kind: m.kindRaw, status: m.statusRaw,
                                                   source: m.sourceRaw, name: m.name, start: m.startDate, end: m.endDate)
            }
            countryDiag = await Task.detached(priority: .userInitiated) {
                CountryDiagnostics.snapshotJSON(marks: markInfos)
            }.value
            completedSteps += 1
        }

        // 2a. Passport/Trips diagnostics (opt-in): a small structured snapshot of place records,
        // provenance, dates, country resolution inputs, and automatic/saved grouping.
        var passportTripsDiag = ""
        if includePassportTripsDiag {
            stage = .passportTripsDiag
            await Task.yield()
            passportTripsDiag = PassportTripsDiagnostics.snapshotJSON(marks: marks)
            completedSteps += 1
        }

        // 2b. Friends diagnostics (opt-in): local share/friend state plus a live CloudKit check (account
        // status, my published map, incoming requests, per-friend reachability). It's async (network), so
        // it runs on the main actor and awaits directly.
        var friendsDiag = ""
        if includeFriendsDiag {
            stage = .friendsDiag
            friendsDiag = await FriendsDiagnostics.snapshotJSON(marks: marks, context: modelContext)
            completedSteps += 1
        }

        // 2c. iCloud Sync diagnostics are an explicit opt-in available for every feedback type.
        var iCloudDiag = ""
        if includeICloudDiag {
            stage = .iCloudDiag
            iCloudDiag = await ICloudSyncDiagnostics.snapshotJSON(marks: marks, context: modelContext)
            completedSteps += 1
        }

        var movementURL: URL?
        defer { TemporaryFileStore.remove(movementURL) }
        if wantsMovementData && MovementFeature.isEnabled() {
            stage = .movement
            do {
                if MovementRecorder.shared.enabled { try MovementRecorder.shared.flush() }
                let now = Date.now
                let from = movementDays == 0 ? nil : now.addingTimeInterval(-Double(movementDays) * 86_400)
                let recorder = MovementRecorder.shared
                let diagnostics: [String: Any] = [
                    "reportKind": "mapsake.movement-feedback", "schemaVersion": 1,
                    "explicitUserConsent": true, "generatedAt": now.ISO8601Format(),
                    "periodDays": movementDays, "recordingEnabled": recorder.enabled,
                    "locationAuthorization": recorder.permission.rawValue,
                    "captureQuality": recorder.quality.rawValue, "captureStatus": recorder.status,
                    "lastObservation": recorder.lastObservation?.ISO8601Format() as Any? ?? NSNull(),
                    "pendingBatches": recorder.pendingBatches,
                    "captureDiagnostics": recorder.diagnosticSnapshot,
                    "watchPendingBatches": MovementCompanionStatus.shared.pending,
                    "watchRecordingEnabled": MovementCompanionStatus.shared.enabled,
                    "thermalState": ProcessInfo.processInfo.thermalState.rawValue,
                    "dashboardAppearance": (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(MovementDashboardPreferences.decode(UserDefaults.standard.data(forKey: MovementDashboardPreferences.defaultsKey) ?? MovementDashboardPreferences.defaultData)))) as Any? ?? NSNull(),
                ]
                let metadata = try JSONSerialization.data(withJSONObject: diagnostics, options: [.sortedKeys])
                movementURL = try await MovementExport.write(modelContext.container, format: .backup, from: from, to: now, diagnostics: metadata)
                completedSteps += 1
            } catch {
                Log.movement.error("Detailed Movement feedback preparation failed")
                sending = false; stage = .idle; sentOK = false
                resultText = String(localized: "Movement data could not be prepared. Nothing was sent. Try again or turn off this option.")
                showResult = true; return
            }
        }

        // 3. A thermal report always includes the privacy-bounded performance snapshot, even when
        // logs are off. Other feedback types retain the existing logs opt-in behavior.
        var performance = ""
        var logs = ""
        if includePerformance {
            stage = .performance
            await Task.yield()   // let the overlay show this stage before the (fast) synchronous snapshot
            performance = PerformanceMonitor.shared.snapshotJSON()
            completedSteps += 1
        }

        // 4. App/unified logs remain independently optional.
        if includeLogs {
            stage = .logs
            let device = FeedbackService.deviceInfo()   // main-actor, fast; the unified-log read is the slow part
            logs = await Task.detached(priority: .userInitiated) {
                FeedbackService.assembleLogs(
                    device: device,
                    imageDBText: PhotoMetadataStore.diagnosticsText()
                        + "\n\n" + MaplightDiagnostics.text())
            }.value
            completedSteps += 1
        }

        // 5. Send.
        stage = .sending
        let allowMovementData = MovementFeature.isEnabled() && wantsMovementData
        let outcome = await FeedbackService.submit(
            category: category.rawValue, message: message, contact: contact,
            attachments: attachments, logs: logs, performance: performance,
            countryDiagnostics: countryDiag, friendsDiagnostics: friendsDiag,
            iCloudDiagnostics: iCloudDiag, passportTripsDiagnostics: passportTripsDiag,
            storageDiagnostics: includeStorageDiag ? storageAttachment : nil,
            movementDiagnostics: allowMovementData ? movementURL : nil,
            allowMovementData: allowMovementData,
            origin: origin,
            onProgress: { p in progress = p }
        )
        sending = false
        stage = .idle
        sentOK = outcome.ok
        resultText = Self.resultMessage(for: outcome)
        pendingUploads = FeedbackService.pendingUploads(origin: origin)
        showResult = true
    }

    private func resume(_ pending: FeedbackService.PendingUploadSummary, allowMovementData: Bool = false) async {
        guard MovementFeature.isEnabled() || !pending.requiresMovementDataConsent else {
            Log.feature("movement.feedbackResume", "blocked", detail: "labs_disabled")
            return
        }
        sending = true
        stage = .sending
        progress = 0
        completedSteps = 0
        totalSteps = 1
        let outcome = await FeedbackService.resumePending(id: pending.id, origin: origin, allowMovementData: allowMovementData) { progress = $0 }
        sending = false
        stage = .idle
        sentOK = outcome.ok
        resultText = Self.resultMessage(for: outcome)
        pendingUploads = FeedbackService.pendingUploads(origin: origin)
        showResult = true
    }

    private func storageBytes(_ bytes: Int64?) -> String {
        guard let bytes else { return String(localized: "Unavailable") }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func resultMessage(for outcome: FeedbackService.Outcome) -> String {
        switch outcome {
        case .sent: String(localized: "Thanks! Your feedback was sent.")
        case .tooLarge: String(localized: "Your attachments are too large to upload. Try removing a video, or sending fewer or smaller files.")
        case .serverError: String(localized: "The feedback server had trouble saving this. Please try again in a little while.")
        case .unreachable: String(localized: "Couldn't reach the feedback server. Check your connection and try again.")
        }
    }
}

#Preview {
    NavigationStack { FeedbackView() }
        .preferredColorScheme(.dark)
}
