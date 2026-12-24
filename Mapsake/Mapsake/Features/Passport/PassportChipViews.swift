//
//  PassportChipViews.swift
//  Mapsake
//
//  Opt-in, offline ePassport chip scan and Passport Era keepsakes.
//

#if !os(tvOS) && !APPCLIP
import SwiftUI
import UIKit
import OSLog
import CoreTransferable
import UniformTypeIdentifiers

struct PassportChipSection: View {
    @Environment(MarkController.self) private var marks
    @State private var vault = PassportChipVault()
    @State private var showScanner = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label("Passport chip", systemImage: "wave.3.right.circle.fill")
                    .font(.headline)
                Spacer()
                if vault.loaded {
                    Button { showScanner = true } label: {
                        Image(systemName: "plus.circle.fill").font(.title3)
                    }
                    .accessibilityLabel("Scan another passport chip")
                }
            }

            if !vault.loaded, vault.errorMessage == nil {
                HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 18)
            } else if let error = vault.errorMessage, !vault.loaded {
                Label(error, systemImage: "lock.trianglebadge.exclamationmark")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if vault.records.isEmpty {
                emptyCard
            } else {
                ForEach(vault.records) { record in
                    NavigationLink {
                        PassportChipDetailView(record: record, vault: vault)
                            .environment(marks)
                    } label: {
                        PassportChipRow(record: record)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .task { vault.load() }
        .fullScreenCover(isPresented: $showScanner) {
            PassportChipScanFlow(vault: vault)
                .environment(marks)
        }
        .alert("Private passport vault", isPresented: Binding(
            get: { vault.loaded && vault.errorMessage != nil },
            set: { if !$0 { vault.errorMessage = nil } }
        )) { Button("OK") {} } message: { Text(vault.errorMessage ?? "") }
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Turn your passport chip into a private travel keepsake.")
                .font(.title3.bold())
            Text("Read its identity and portrait offline, inspect the chip's security checks, and see the travel era covered by that passport.")
                .font(.subheadline).foregroundStyle(.secondary)
            Label("Opt-in · offline · device-only", systemImage: "lock.shield.fill")
                .font(.caption.bold()).foregroundStyle(.green)
            Button { showScanner = true } label: {
                Label("Scan passport chip", systemImage: "wave.3.right")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
                    .background(Theme.controlTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(Theme.controlForeground)
            }
            .buttonStyle(.pressable)
            .accessibilityHint("Opens the private offline passport chip reader")
        }
    }
}

private struct PassportChipRow: View {
    let record: PassportChipRecord

    var body: some View {
        HStack(spacing: 14) {
            PassportPortrait(data: record.portraitJPEG, size: CGSize(width: 58, height: 72))
            VStack(alignment: .leading, spacing: 4) {
                Text(record.displayName.isEmpty ? String(localized: "Passport") : record.displayName)
                    .font(.headline).lineLimit(1)
                Text(countryLine).font(.subheadline).foregroundStyle(.secondary)
                Text("Expires \(record.dateOfExpiration.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(expiryColor)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var countryLine: String {
        guard let iso = record.issuingISO2 else { return String(localized: "Electronic passport") }
        return "\(countryFlag(iso)) \(Locale.current.localizedString(forRegionCode: iso) ?? iso) · \(record.maskedDocumentNumber)"
    }
    private var expiryColor: Color { record.dateOfExpiration < .now ? .red : .secondary }
}

private struct PassportPortrait: View {
    let data: Data?
    let size: CGSize

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.rectangle")
                    .resizable().scaledToFit().padding(12).foregroundStyle(.secondary)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(Color.secondary.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityLabel(data == nil ? "No passport portrait" : "Passport portrait")
    }
}

private enum PassportScanRetention: String, CaseIterable, Identifiable {
    case viewOnce, save
    var id: String { rawValue }
    var title: LocalizedStringKey { self == .viewOnce ? "View once" : "Save private keepsake" }
}

private enum PassportSystemScanAction {
    case mrzCamera, chip
}

struct PassportChipScanFlow: View {
    @AppStorage("settings.accessibility.haptics") private var hapticsEnabled = true
    @Environment(\.dismiss) private var dismiss
    @Environment(MarkController.self) private var marks
    let vault: PassportChipVault

    @State private var consent = false
    @State private var passportNumber = ""
    @State private var dateOfBirth = Calendar.current.date(byAdding: .year, value: -30, to: .now) ?? .now
    @State private var dateOfExpiration = Calendar.current.date(byAdding: .year, value: 5, to: .now) ?? .now
    @State private var showCamera = false
    @State private var issuingISO2: String?
    @State private var readingImage = false
    @State private var readingChip = false
    @State private var record: PassportChipRecord?
    @State private var retention: PassportScanRetention = .viewOnce
    @State private var errorMessage: String?
    @State private var capturedAccess: PassportChipCapturedAccess?
    @State private var pendingSystemAction: PassportSystemScanAction?
    @State private var showImmediateLockWarning = false
    @State private var immediateLockWarningAcknowledged = false
    @State private var protectedSystemActivityReason: String?

    var body: some View {
        NavigationStack {
            Group {
                if let record {
                    PassportChipReviewView(record: record, retention: $retention) { savedRecord in
                        if retention == .save, !vault.add(savedRecord) { return }
                        dismiss()
                    }
                    .environment(marks)
                } else {
                    Form {
                        privacySection
                        accessSection
                        readSection
                    }
                    .scrollContentBackground(.hidden)
                    .background(Theme.background)
                    .navigationTitle("Read passport chip")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } } }
                }
            }
        }
        #if !targetEnvironment(macCatalyst)
        .fullScreenCover(isPresented: $showCamera) {
            StampCameraPicker { image in
                showCamera = false
                guard let image else {
                    endProtectedSystemActivity()
                    return
                }
                Task {
                    await readMRZ(image)
                    endProtectedSystemActivity()
                }
            }
            .ignoresSafeArea()
        }
        #endif
        .confirmationDialog("App Lock is set to Immediately", isPresented: $showImmediateLockWarning,
                            titleVisibility: .visible) {
            Button("Continue passport scan") {
                guard let action = pendingSystemAction else { return }
                pendingSystemAction = nil
                immediateLockWarningAcknowledged = true
                start(action)
            }
            Button("Cancel", role: .cancel) { pendingSystemAction = nil }
        } message: {
            Text("Apple's camera and NFC reader briefly make Mapsake inactive. App Lock will pause only while this passport scan is open. Switching to another app still locks Mapsake.")
        }
        .alert("Passport chip", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("OK") {} } message: { Text(errorMessage ?? "") }
        .interactiveDismissDisabled(readingChip)
        .onDisappear {
            if !showCamera && !readingChip { endProtectedSystemActivity() }
        }
    }

    private var privacySection: some View {
        Section {
            Label("Nothing is uploaded. The NFC read happens directly between this iPhone and your passport.", systemImage: "iphone.and.arrow.forward")
            Label("The access key and full MRZ are discarded as soon as the read finishes.", systemImage: "key.slash")
            Label("View once by default, or explicitly save an encrypted keepsake only on this device.", systemImage: "lock.iphone")
            Toggle("I understand and want to continue", isOn: $consent)
                .fontWeight(.semibold)
        } header: { Text("Private and offline") }
    }

    private var accessSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("Find the two passport code lines", systemImage: "doc.text.viewfinder")
                    .font(.subheadline.bold())
                Text("Open the passport to the page with your photo. At the very bottom are two long lines made from letters, numbers, and < symbols.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(verbatim: "P<USAEXAMPLE<<TRAVELER<<<<<<<<\nA12345678<USA900101<X300101<")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                Text("Fit both complete lines inside the camera frame. These lines are called the machine-readable zone, or MRZ.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            #if !targetEnvironment(macCatalyst)
            Button { request(.mrzCamera) } label: {
                Label(readingImage ? "Reading passport code…" : "Scan passport code lines", systemImage: "viewfinder")
            }
            .disabled(!consent || readingImage || readingChip)
            #endif
            TextField("Passport number", text: $passportNumber)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                .privacySensitive()
            DatePicker("Date of birth", selection: $dateOfBirth, displayedComponents: .date)
                .privacySensitive()
            DatePicker("Expiration date", selection: $dateOfExpiration, displayedComponents: .date)
                .privacySensitive()
        } header: { Text("Chip access details") }
          footer: { Text("These three printed fields unlock the contactless chip. Review them carefully. One wrong character prevents the read.") }
    }

    private var readSection: some View {
        Section {
            Button { request(.chip) } label: {
                HStack {
                    Spacer()
                    if readingChip { ProgressView().padding(.trailing, 6) }
                    Label(readingChip ? "Reading passport…" : "Hold iPhone to passport", systemImage: "wave.3.right")
                        .font(.headline)
                    Spacer()
                }
            }
            .disabled(!consent || readingChip || readingImage || passportNumber.isEmpty || !PassportChipReader.isAvailable)
            if !PassportChipReader.isAvailable {
                Text("Passport NFC reading requires a supported physical iPhone. You can view saved keepsakes on this device, but scanning isn't available here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let issuingISO2 {
                Text("\(Locale.current.localizedString(forRegionCode: issuingISO2) ?? issuingISO2) passports vary by issue year. Start on the cover or identity page marked with the contactless-chip symbol, then move the phone slowly if iOS hasn't detected it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } footer: { Text("Remove the phone case if the connection is unreliable, place the top edge of the iPhone on the chip page, and keep both still until completion.") }
    }

    private func readMRZ(_ image: UIImage) async {
        readingImage = true
        defer { readingImage = false }
        let tokens = await StampScanService.recognizeText(in: image, languageCorrection: false)
        let parsed = PassportMRZParser.parse(tokens: tokens)
        if let number = parsed.passportNumber { passportNumber = number }
        issuingISO2 = parsed.issuingISO2
        if let birth = parsed.dateOfBirth { dateOfBirth = birth }
        if let expiry = parsed.dateOfExpiration { dateOfExpiration = expiry }
        if let number = parsed.passportNumber,
           let birth = parsed.dateOfBirth,
           let expiration = parsed.dateOfExpiration,
           let exactMRZKey = parsed.mrzAccessKey {
            capturedAccess = PassportChipCapturedAccess(
                access: PassportChipAccess(passportNumber: number, dateOfBirth: birth,
                                           dateOfExpiration: expiration),
                exactMRZKey: exactMRZKey)
        } else {
            capturedAccess = nil
        }
        // `image` and OCR tokens fall out of scope here. They are never saved to Photos or disk.
        if parsed.mrzAccessChecksPassed == false {
            errorMessage = String(localized: "The MRZ check digits didn't match. We filled the fields, but compare every character and date with the printed passport before reading the chip.")
        } else if parsed.passportNumber == nil || parsed.dateOfBirth == nil || parsed.dateOfExpiration == nil {
            errorMessage = String(localized: "We filled what we could read. Check all three fields against the passport before continuing.")
        }
    }

    private func readChip() async {
        beginProtectedSystemActivity(reason: "passport chip reader")
        readingChip = true
        defer {
            readingChip = false
            endProtectedSystemActivity()
        }
        do {
            let access = PassportChipAccess(passportNumber: passportNumber, dateOfBirth: dateOfBirth,
                                            dateOfExpiration: dateOfExpiration)
            record = try await PassportChipReader.read(access: access, capturedAccess: capturedAccess)
            if hapticsEnabled {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            // Destroy the user-entered access material as soon as the NFC result exists.
            passportNumber = ""
            dateOfBirth = .distantPast
            dateOfExpiration = .distantPast
            capturedAccess = nil
        } catch {
            if hapticsEnabled {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
            errorMessage = error.localizedDescription
        }
    }

    private func request(_ action: PassportSystemScanAction) {
        if AppLockController.shared.requiresPassportScanWarning
            && !immediateLockWarningAcknowledged {
            pendingSystemAction = action
            showImmediateLockWarning = true
        } else {
            start(action)
        }
    }

    private func start(_ action: PassportSystemScanAction) {
        switch action {
        case .mrzCamera:
            beginProtectedSystemActivity(reason: "passport MRZ camera")
            showCamera = true
        case .chip:
            Task { await readChip() }
        }
    }

    private func beginProtectedSystemActivity(reason: String) {
        guard protectedSystemActivityReason == nil else { return }
        protectedSystemActivityReason = reason
        AppLockController.shared.beginProtectedSystemActivity(reason: reason)
    }

    private func endProtectedSystemActivity() {
        guard let reason = protectedSystemActivityReason else { return }
        protectedSystemActivityReason = nil
        AppLockController.shared.endProtectedSystemActivity(reason: reason)
    }
}

private struct PassportChipReviewView: View {
    @Environment(MarkController.self) private var marks
    let record: PassportChipRecord
    @Binding var retention: PassportScanRetention
    let complete: (PassportChipRecord) -> Void
    @State private var summary: PassportEraSummary?
    @State private var saveChoices = PassportChipSaveChoices()

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                PassportDigitalCard(record: record)
                Picker("After closing", selection: $retention) {
                    ForEach(PassportScanRetention.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(retention == .viewOnce
                     ? String(localized: "Nothing from this scan will be saved when you close it.")
                     : String(localized: "An encrypted keepsake will be stored only on this device. It won't appear in iCloud, backups, exports, friends, widgets, or public maps."))
                    .font(.caption).foregroundStyle(.secondary)
                if retention == .save { savedFields }
                PassportEraView(record: record, summary: summary)
                PassportSecurityView(security: record.security)
                Button { complete(record.retaining(saveChoices)) } label: {
                    Text(retention == .save
                         ? String(localized: "Save private keepsake")
                         : String(localized: "Done without saving"))
                        .font(.headline).frame(maxWidth: .infinity).padding()
                        .background(Theme.controlTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(Theme.controlForeground)
                }
                .buttonStyle(.pressable)
            }
            .padding()
        }
        .background(Theme.background)
        .navigationTitle("Passport chip")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            summary = PassportEraSummary.build(record: record, marks: marks.marks,
                                                photos: PhotoMetadataStore.load(),
                                                savedTrips: SavedTripStore.shared.trips)
        }
    }

    private var savedFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose what to keep").font(.headline)
            Toggle("Official portrait", isOn: $saveChoices.portrait)
            Toggle("Name", isOn: $saveChoices.name)
            Toggle("Last four document characters", isOn: $saveChoices.documentSuffix)
            Toggle("Date of birth", isOn: $saveChoices.birthDate)
            Toggle("Sex marker", isOn: $saveChoices.gender)
            Text("Issuing country, issue/expiration dates, Passport Era statistics, and security results are kept for the keepsake. Full document number, MRZ, address, phone, signature, personal number, and chip identifiers are never kept.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .privacySensitive()
    }
}

struct PassportChipDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(MarkController.self) private var marks
    let record: PassportChipRecord
    let vault: PassportChipVault
    @State private var summary: PassportEraSummary?
    @State private var confirmDelete = false
    @State private var showFeedback = false
    @State private var censoredShareItem: PassportCensoredShareItem?
    @State private var censoredSharePreview: Image?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                PassportDigitalCard(record: record)
                PassportEraView(record: record, summary: summary)
                PassportSecurityView(security: record.security)
                Button { showFeedback = true } label: {
                    Label("Passport NFC feedback", systemImage: "bubble.left.and.exclamationmark.bubble.right")
                        .font(.headline).frame(maxWidth: .infinity).padding()
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.pressableSoft)
                if let censoredShareItem, let censoredSharePreview {
                    ShareLink(item: censoredShareItem,
                              preview: SharePreview("Censored passport", image: censoredSharePreview)) {
                        Label("Share censored passport", systemImage: "square.and.arrow.up")
                            .font(.headline).frame(maxWidth: .infinity).padding()
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.pressableSoft)
                } else {
                    HStack { Spacer(); ProgressView(); Spacer() }
                        .padding()
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Text("The shared image includes the fields you chose to save, and shows only the final four characters of the passport number. It never includes the MRZ, full passport number, or chip data. Review the image before sharing.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Delete private keepsake", systemImage: "trash")
                }
            }
            .padding()
        }
        .background(Theme.background)
        .navigationTitle("Passport Era")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            summary = PassportEraSummary.build(record: record, marks: marks.marks,
                                                photos: PhotoMetadataStore.load(),
                                                savedTrips: SavedTripStore.shared.trips)
            renderCensoredShareImage()
        }
        .sheet(isPresented: $showFeedback) {
            FeedbackView(preselectedCategory: .passportNFC)
                .environment(marks)
        }
        .confirmationDialog("Delete this private passport keepsake?", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete keepsake", role: .destructive) {
                if vault.delete(record.id) { dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This permanently removes the encrypted record and portrait from this device. It does not change any travel data.") }
    }

    @MainActor
    private func renderCensoredShareImage() {
        let content = PassportCensoredShareContent(record: record)
        let renderer = ImageRenderer(
            content: PassportCensoredShareCard(content: content).frame(width: 390))
        renderer.scale = 3
        guard let image = renderer.uiImage, let pngData = image.pngData() else {
            Log.app.error("Could not render censored passport share image")
            return
        }
        censoredShareItem = PassportCensoredShareItem(pngData: pngData)
        censoredSharePreview = Image(uiImage: image)
        Log.app.info("Rendered censored passport share image")
    }
}

struct PassportCensoredShareItem: Transferable, Sendable {
    static let contentType = UTType.png
    let pngData: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: contentType) { item in item.pngData }
    }
}

private struct PassportDigitalCard: View {
    let record: PassportChipRecord

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ELECTRONIC PASSPORT").font(.caption.bold()).tracking(1.5)
                    if let iso = record.issuingISO2 {
                        Text("\(countryFlag(iso)) \(Locale.current.localizedString(forRegionCode: iso) ?? iso)")
                            .font(.title2.bold())
                    }
                }
                Spacer()
                Image(systemName: "wave.3.right").font(.largeTitle)
            }
            HStack(alignment: .top, spacing: 16) {
                PassportPortrait(data: record.portraitJPEG, size: CGSize(width: 92, height: 118))
                VStack(alignment: .leading, spacing: 9) {
                    cardField("Name", record.displayName.isEmpty ? String(localized: "Not provided") : record.displayName)
                    cardField("Document", record.maskedDocumentNumber)
                    cardField("Birth date", record.dateOfBirth?.formatted(date: .abbreviated, time: .omitted) ?? String(localized: "Not provided"))
                    cardField("Expires", record.dateOfExpiration.formatted(date: .abbreviated, time: .omitted))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(20)
        .foregroundStyle(.white)
        .background(
            LinearGradient(colors: [Color.indigo.opacity(0.95), Color.blue.opacity(0.72), Color.teal.opacity(0.72)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "globe.americas.fill").font(.system(size: 110)).opacity(0.08).padding(-8)
        }
        .privacySensitive()
        .accessibilityElement(children: .combine)
    }

    private func cardField(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).opacity(0.7)
            Text(value).font(.caption.bold()).lineLimit(2)
        }
    }
}

struct PassportCensoredShareCard: View {
    let content: PassportCensoredShareContent

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("CENSORED PASSPORT COPY")
                        .font(.caption.bold()).tracking(1.4).opacity(0.78)
                    if let iso = content.issuingISO2 {
                        Text("\(countryFlag(iso)) \(Locale.current.localizedString(forRegionCode: iso) ?? iso)")
                            .font(.title2.bold())
                    } else {
                        Text("Electronic passport").font(.title2.bold())
                    }
                }
                Spacer()
                Image(systemName: "wave.3.right.circle.fill").font(.largeTitle)
            }

            HStack(alignment: .top, spacing: 18) {
                PassportPortrait(data: content.portraitJPEG, size: CGSize(width: 108, height: 138))
                VStack(alignment: .leading, spacing: 12) {
                    field("Name", content.displayName.isEmpty ? String(localized: "Not saved") : content.displayName)
                    field("Passport number", content.maskedDocumentNumber)
                    field("Birth date", content.dateOfBirth?.formatted(date: .abbreviated, time: .omitted)
                          ?? String(localized: "Not saved"))
                    field("Expires", content.dateOfExpiration.formatted(date: .abbreviated, time: .omitted))
                }
                Spacer(minLength: 0)
            }

            HStack {
                Label("Full number and chip data removed", systemImage: "eye.slash.fill")
                    .font(.caption.bold()).opacity(0.78)
                Spacer()
                Text("Mapsake").font(.headline.bold())
            }
        }
        .padding(24)
        .foregroundStyle(.white)
        .background(
            LinearGradient(colors: [Color.indigo, Color.blue.opacity(0.88), Color.teal.opacity(0.82)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "globe.americas.fill").font(.system(size: 150)).opacity(0.07).padding(-12)
        }
    }

    private func field(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).opacity(0.68)
            Text(verbatim: value).font(.caption.bold()).lineLimit(2).minimumScaleFactor(0.7)
        }
    }
}

private struct PassportEraView: View {
    let record: PassportChipRecord
    let summary: PassportEraSummary?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Passport Era", systemImage: "timeline.selection")
                .font(.title3.bold())
            eraTimeline
            metrics
            expiryNotice
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var eraTimeline: some View {
        let issue = summary?.start ?? record.dateOfIssue ?? record.scannedAt
        let estimated = summary?.startIsEstimated ?? (record.dateOfIssue == nil)
        return HStack {
            timelineDate("Issued", issue, estimated: estimated)
            Rectangle().frame(height: 2).foregroundStyle(.secondary.opacity(0.35))
            timelineDate("Expires", record.dateOfExpiration, estimated: false)
        }
    }

    @ViewBuilder private var metrics: some View {
            if let summary {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))], spacing: 10) {
                metric(summary.countries, "Countries", "flag.2.crossed")
                metric(summary.regions, "Regions", "map")
                metric(summary.cities, "Cities", "building.2")
                metric(summary.airports, "Airports", "airplane")
                metric(summary.parksAndHeritage, "Parks & heritage", "leaf")
                metric(summary.travelDays, "Travel days", "calendar")
                metric(summary.photos, "Photos", "photo.on.rectangle")
            }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            if let trips = summary?.trips, !trips.isEmpty {
                Divider()
                Text("Trips in this passport era").font(.subheadline.bold())
                ForEach(trips.prefix(8)) { trip in
                    HStack(spacing: 10) {
                        Image(systemName: "airplane.departure").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(trip.title).font(.subheadline.bold()).lineLimit(1)
                            Text(tripDateLine(trip)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(trip.stopCount) stops").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if trips.count > 8 {
                    Text("And \(trips.count - 8) more trips").font(.caption).foregroundStyle(.secondary)
                }
            }
    }

    private func tripDateLine(_ trip: PassportEraTrip) -> String {
        let start = trip.startDate?.formatted(date: .abbreviated, time: .omitted)
        let end = trip.endDate?.formatted(date: .abbreviated, time: .omitted)
        if let start, let end, start != end { return "\(start) – \(end)" }
        return start ?? end ?? String(localized: "Dates from its saved stops")
    }

    private func timelineDate(_ label: LocalizedStringKey, _ date: Date, estimated: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(date.formatted(.dateTime.month(.abbreviated).year())).font(.subheadline.bold())
            if estimated { Text("estimated").font(.caption2).foregroundStyle(.secondary) }
        }
    }

    private func metric(_ value: Int, _ label: LocalizedStringKey, _ icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(.secondary)
            Text(value, format: .number).font(.title3.bold())
            Text(label).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 74)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var expiryNotice: some View {
        let months = Calendar.current.dateComponents([.month], from: .now, to: record.dateOfExpiration).month ?? 0
        if record.dateOfExpiration < .now {
            Label("This passport has expired. Its era remains part of your private travel history.", systemImage: "clock.badge.exclamationmark")
                .font(.caption).foregroundStyle(.orange)
        } else if months <= 6 {
            Label("Renewal window: many destinations expect six months of passport validity.", systemImage: "bell.badge")
                .font(.caption).foregroundStyle(.orange)
        }
    }
}

private struct PassportSecurityView: View {
    let security: PassportChipSecurity

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Chip checks", systemImage: "checkmark.shield.fill").font(.title3.bold())
            check("Secure chip access", detail: security.accessProtocol, passed: true)
            check("Data-group integrity", detail: security.dataIntegrityVerified ? String(localized: "Verified") : String(localized: "Not verified"),
                  passed: security.dataIntegrityVerified)
            check("Document signature", detail: security.documentSignatureVerified ? String(localized: "Verified on chip") : String(localized: "Not verified"),
                  passed: security.documentSignatureVerified)
            if let passed = security.activeAuthentication {
                check("Active authentication", detail: passed ? String(localized: "Passed") : String(localized: "Did not pass"), passed: passed)
            }
            if let passed = security.chipAuthentication {
                check("Chip authentication", detail: passed ? String(localized: "Passed") : String(localized: "Did not pass"), passed: passed)
            }
            if security.issuerTrustChecked, let trusted = security.issuerTrustVerified {
                check("Issuer trust chain", detail: trusted ? String(localized: "Verified by pinned trust bundle") : String(localized: "No trusted issuer match"), passed: trusted)
                Text("Issuer trust uses an offline, build-pinned country-signing certificate snapshot. Coverage varies by issuing country and document generation; a missing match does not by itself mean a passport is invalid.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Issuer trust wasn't available for this read. The other checks can confirm that signed chip data was unchanged, but do not by themselves claim the passport is genuine.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("Technical details") {
                Text(security.dataGroups.isEmpty ? String(localized: "No data-group list reported")
                     : security.dataGroups.joined(separator: " · "))
                    .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                Text("Optional address, phone, personal number, signature image, full MRZ, and chip identifiers are not retained by Mapsake.")
                    .font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                Text(PassportChipTrustStore.sourceVersion)
                    .font(.caption2.monospaced()).foregroundStyle(.tertiary).padding(.top, 4)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func check(_ label: LocalizedStringKey, detail: String, passed: Bool) -> some View {
        HStack {
            Image(systemName: passed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(passed ? .green : .orange)
            Text(label)
            Spacer()
            Text(verbatim: detail).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
