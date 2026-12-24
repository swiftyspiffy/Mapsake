//
//  AddFriendView.swift
//  Mapsake
//
//  Add a friend without sending a link: discover each other Nearby (Multipeer) or show / scan a QR
//  code. Both reuse the one-time invite token + the normal accept flow (RootView.acceptInvite via
//  AppState.pendingInviteToken). AirDrop is still available via the existing share sheet.
//

import SwiftUI
import SwiftData
import CoreImage.CIFilterBuiltins
import CloudKit
import OSLog
#if !targetEnvironment(macCatalyst)
import VisionKit
import Vision
#endif

struct AddFriendView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @StateObject private var nearby = NearbyFriendService()

    @State private var myLink: URL?
    @State private var creating = true
    @State private var showScanner = false
    @State private var error: String?

    private var accent: Color { appState.accent }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    nearbySection
                    Divider()
                    qrSection
                }
                .padding()
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("Add a friend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .task { await ensureLink() }
            .onDisappear { nearby.stop() }
            #if !targetEnvironment(macCatalyst)
            .sheet(isPresented: $showScanner) { QRScannerView { handleScanned($0) } }
            #endif
            .alert("Couldn't reach iCloud", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
        }
    }

    private var nearbySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Nearby", systemImage: "dot.radiowaves.left.and.right").font(.headline)
            Text("Both of you open this screen and you'll be added to each other automatically.")
                .font(.caption).foregroundStyle(.secondary)
            switch nearby.phase {
            case .idle:
                Button { startNearby() } label: {
                    Label("Find friends nearby", systemImage: "antenna.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Theme.controlTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(Theme.controlForeground)
                }
                .buttonStyle(.pressableSoft).disabled(myLink == nil)
            case .searching:
                HStack(spacing: 10) { ProgressView(); Text("Searching for nearby friends…") }
            case .connecting:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Connecting to \(nearby.peerName ?? String(localized: "a friend"))…")
                }
            case .exchanged:
                Label("Added. Find them in your Friends list.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var qrSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("QR code", systemImage: "qrcode").font(.headline)
            if let img = qrImage {
                Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 200, height: 200)
                    .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .frame(maxWidth: .infinity)
                Text("Have a friend scan this, or scan theirs.").font(.caption).foregroundStyle(.secondary)
            } else if creating {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }
            #if !targetEnvironment(macCatalyst)
            Button { showScanner = true } label: {
                Label("Scan a friend's code", systemImage: "qrcode.viewfinder")
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.pressableSoft)
            #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var qrImage: UIImage? {
        guard let myLink else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(myLink.absoluteString.utf8)
        guard let out = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func ensureLink() async {
        creating = true; defer { creating = false }
        // Nearby/QR links are scanned on the spot, so a short default validity is plenty.
        do { myLink = try await FriendSharing.createInviteLink(marks: marks, profile: marks.profile, context: context, duration: InviteDuration.default.seconds) }
        catch {
            self.error = (error as? CKError).map { "Couldn't reach iCloud (error \($0.errorCode)). Sign into iCloud and try again." }
                ?? error.localizedDescription
        }
    }

    private func startNearby() {
        guard let token = myLink.flatMap({ FriendLink.code(from: $0) }) else { return }
        nearby.start(myToken: token, myName: marks.profile?.displayName ?? String(localized: "Me")) { peerToken in
            appState.pendingInviteToken = peerToken
        }
    }

    private func handleScanned(_ scanned: String) {
        showScanner = false
        let token = URL(string: scanned).flatMap { FriendLink.code(from: $0) } ?? scanned
        appState.pendingInviteToken = token
        dismiss()
    }
}

#if !targetEnvironment(macCatalyst)
/// A live QR scanner (VisionKit). Device-only; the Simulator has no camera.
struct QRScannerView: UIViewControllerRepresentable {
    let onScan: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                           qualityLevel: .balanced, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }
    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onScan: (String) -> Void
        init(onScan: @escaping (String) -> Void) { self.onScan = onScan }
        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for item in addedItems {
                if case let .barcode(b) = item, let value = b.payloadStringValue {
                    onScan(value); return
                }
            }
        }
    }
}
#endif
