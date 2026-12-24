//
//  ShareViewController.swift
//  MapsakeShare
//
//  A thin Share Extension: capture what was shared (a backup/export file, a web/Maps URL, or text)
//  into the App-Group "share inbox", then finish. The main app drains the inbox on next launch and
//  runs the real work (the animated backup import, or reverse-geocoding a Maps pin to mark it), so
//  all SwiftData writes stay in the app process. See Services/ShareInbox.swift on the app side.
//

import UIKit
import SwiftUI
import UniformTypeIdentifiers

@Observable
@MainActor
private final class ShareCaptureState {
    enum Phase { case preparing, saved, empty }
    var phase: Phase = .preparing
    var count = 0
}

private struct ShareCaptureView: View {
    @Bindable var state: ShareCaptureState

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(Color.accentColor.opacity(0.16)).frame(width: 74, height: 74)
                switch state.phase {
                case .preparing:
                    ProgressView().controlSize(.large)
                case .saved:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 44)).foregroundStyle(.green)
                case .empty:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 38)).foregroundStyle(.orange)
                }
            }
            Text("Mapsake").font(.title2.weight(.bold))
            Group {
                switch state.phase {
                case .preparing:
                    Text("Preparing shared travel data…")
                case .saved:
                    Text("Saved \(state.count) item(s) for review")
                case .empty:
                    Text("No supported travel data was found")
                }
            }
            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text("Open Mapsake to review every place before anything is added.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
    }
}

final class ShareViewController: UIViewController {
    private let groupID = "group.org.example.Mapsake"
    private let captureState = ShareCaptureState()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let host = UIHostingController(rootView: ShareCaptureView(state: captureState))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        Task { await capture() }
    }

    private func capture() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem])?.flatMap { $0.attachments ?? [] } ?? []
        var entries: [[String: String]] = []
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                if let url = await loadURL(p, UTType.fileURL.identifier), let saved = copyToContainer(url) {
                    entries.append(["kind": "file", "value": saved])
                }
            } else if p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                if let url = await loadURL(p, UTType.url.identifier) {
                    entries.append(["kind": "url", "value": url.absoluteString])
                }
            } else if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                if let text = await loadText(p), !text.isEmpty {
                    entries.append(["kind": "text", "value": text])
                }
            }
        }
        if !entries.isEmpty, let defaults = UserDefaults(suiteName: groupID) {
            var inbox = (defaults.array(forKey: "share.inbox") as? [[String: String]]) ?? []
            inbox.append(contentsOf: entries)
            defaults.set(inbox, forKey: "share.inbox")
        }
        captureState.count = entries.count
        captureState.phase = entries.isEmpty ? .empty : .saved
        // Let the confirmation render instead of dismissing on the same frame as the last provider.
        try? await Task.sleep(for: .milliseconds(entries.isEmpty ? 900 : 500))
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }

    private func loadURL(_ provider: NSItemProvider, _ type: String) async -> URL? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
                cont.resume(returning: item as? URL)
            }
        }
    }

    private func loadText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                cont.resume(returning: item as? String)
            }
        }
    }

    /// Copy a shared file into the App-Group container so the app can read it after the extension exits.
    private func copyToContainer(_ src: URL) -> String? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else { return nil }
        let dir = container.appendingPathComponent("ShareInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(UUID().uuidString + "-" + src.lastPathComponent)
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        do { try FileManager.default.copyItem(at: src, to: dest); return dest.path }
        catch { return nil }
    }
}
