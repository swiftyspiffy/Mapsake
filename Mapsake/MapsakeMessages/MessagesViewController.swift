//
//  MessagesViewController.swift
//  MapsakeMessages
//
//  The native iMessage app. Two modes via a segmented control: "Cards" (tap a travel card to add
//  it to the message) and "Stickers" (peel + drag your country flags, plus a map sticker). All from
//  the App-Group snapshot the app already writes for the widgets.
//

import UIKit
import SwiftUI
import Messages

final class MessagesViewController: MSMessagesAppViewController {
    private var snapshot = MessagesSnapshot.empty
    private let segmented = UISegmentedControl(items: ["Cards", "Stickers"])
    private let container = UIView()
    private weak var currentChild: UIViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        snapshot = MessagesStore.load()
        setupChrome()
        showCards()
    }

    override func willBecomeActive(with conversation: MSConversation) {
        super.willBecomeActive(with: conversation)
        let fresh = MessagesStore.load()
        snapshot = fresh
        // Rebuild whichever mode is showing with the latest data.
        if segmented.selectedSegmentIndex == 0 { showCards() } else { showStickers() }
    }

    // MARK: Chrome

    private func setupChrome() {
        segmented.selectedSegmentIndex = 0
        segmented.translatesAutoresizingMaskIntoConstraints = false
        segmented.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)
        container.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(segmented)
        view.addSubview(container)
        NSLayoutConstraint.activate([
            segmented.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            segmented.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            segmented.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.7),
            container.topAnchor.constraint(equalTo: segmented.bottomAnchor, constant: 8),
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    @objc private func segmentChanged() {
        segmented.selectedSegmentIndex == 0 ? showCards() : showStickers()
    }

    private func swap(to child: UIViewController) {
        currentChild?.willMove(toParent: nil)
        currentChild?.view.removeFromSuperview()
        currentChild?.removeFromParent()
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(child.view)
        NSLayoutConstraint.activate([
            child.view.topAnchor.constraint(equalTo: container.topAnchor),
            child.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            child.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            child.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        child.didMove(toParent: self)
        currentChild = child
    }

    // MARK: Modes

    private func showCards() {
        let view = MessageCardsView(snapshot: snapshot) { [weak self] image in self?.insert(image) }
        swap(to: UIHostingController(rootView: view))
    }

    private func showStickers() {
        let browser = StickerBrowserViewController(stickerSize: .regular)
        browser.stickers = StickerFactory.stickers(for: snapshot)
        swap(to: browser)
    }

    // MARK: Insert a card image

    private func insert(_ image: UIImage) {
        guard let conversation = activeConversation, let png = image.pngData() else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-card-\(UUID().uuidString).png")
        do {
            try png.write(to: url)
            conversation.insertAttachment(url, withAlternateFilename: "My travel map.png") { error in
                if let error { NSLog("MapsakeMessages insert error: \(error.localizedDescription)") }
            }
            requestPresentationStyle(.compact)
        } catch {
            NSLog("MapsakeMessages write error: \(error.localizedDescription)")
        }
    }
}

// MARK: - Sticker browser

final class StickerBrowserViewController: MSStickerBrowserViewController {
    var stickers: [MSSticker] = []
    override func numberOfStickers(in stickerBrowserView: MSStickerBrowserView) -> Int { stickers.count }
    override func stickerBrowserView(_ stickerBrowserView: MSStickerBrowserView, stickerAt index: Int) -> MSSticker {
        stickers[index]
    }
}

// MARK: - Sticker generation

enum StickerFactory {
    /// A personalized sticker set, peel-and-send: the user's actual filled world map (combined +
    /// visited), bold stat badges, and a passport-style ink stamp per visited country. Far more
    /// interesting than bare flag emoji. Each is rendered from a SwiftUI view to a cached PNG.
    /// (Flags inside the stamps still show tofu in the Simulator; correct on device.)
    @MainActor
    static func stickers(for snapshot: MessagesSnapshot) -> [MSSticker] {
        var out: [MSSticker] = []
        // Cache directory keyed by the snapshot content: while the user's map/colors are unchanged,
        // every PNG is reused from disk instead of re-rendering up to ~64 stickers (0.5-2.5s) on
        // each willBecomeActive.
        // Swift's Hasher is deliberately randomized between processes, which defeated the old
        // cross-launch cache. Hash the complete sorted JSON with stable FNV-1a instead, including
        // newer clocks, Next, achievements, trips, Maplight, and Parks & Heritage.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = (try? encoder.encode(snapshot)) ?? Data()
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in bytes {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        let sig = String(hash, radix: 36)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mapsake-stickers-\(sig)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let visited = snapshot.countries("visited")
        let lived = snapshot.countries("lived")
        let next = snapshot.countries("next")
        let accent = snapshot.color()

        // 1) Map stickers: the user's actual filled world map (the personalized, non-flag hero).
        let total = Set(visited).union(lived).union(next).count
        if total > 0 {
            if let s = sticker(MapStickerTile(fills: MapFills.combined(snapshot), caption: "\(total) countries", accent: accent),
                               width: 340, height: 250, name: "map-combined", desc: "My travel map", dir: dir) { out.append(s) }
            if !visited.isEmpty, let st = snapshot.worldStat() {
                if let s = sticker(MapStickerTile(fills: MapFills.lens(snapshot, "visited"), caption: "\(st.percent)% of the world", accent: accent),
                                   width: 340, height: 250, name: "map-visited", desc: "Where I've been", dir: dir) { out.append(s) }
            }
        }

        // 2) Stat badges.
        if let st = snapshot.worldStat() {
            if let s = sticker(StatBadge(value: "\(st.count)", label: "countries", accent: accent),
                               width: 220, height: 200, name: "badge-count", desc: "\(st.count) countries", dir: dir) { out.append(s) }
            if let s = sticker(StatBadge(value: "\(st.percent)%", label: "of the world", accent: accent),
                               width: 220, height: 200, name: "badge-pct", desc: "\(st.percent)% of the world", dir: dir) { out.append(s) }
        }

        if let destination = snapshot.nextDestinations?.first {
            let label = "next: \(destination.countryName)"
            if let s = sticker(
                StatBadge(value: flagEmoji(destination.countryISO2), label: label,
                          accent: snapshot.color("next")),
                width: 220, height: 200, name: "next-\(destination.countryISO2)",
                desc: label, dir: dir
            ) { out.append(s) }
        }
        if let maplight = snapshot.maplight {
            let value = String(format: "%.2f%%", maplight.landPercent)
            if let s = sticker(
                StatBadge(value: value, label: "Maplight", accent: .orange),
                width: 220, height: 200, name: "maplight", desc: "Maplight \(value)", dir: dir
            ) { out.append(s) }
        }
        if let achievements = snapshot.achievements {
            if let s = sticker(
                StatBadge(value: "\(achievements.unlocked)", label: "achievements", accent: accent),
                width: 220, height: 200, name: "achievements",
                desc: "\(achievements.unlocked) achievements", dir: dir
            ) { out.append(s) }
        }

        // 3) A passport-style ink stamp per visited country (capped).
        for iso in visited.sorted().prefix(60) {
            if let s = sticker(PassportStamp(iso: iso, accent: accent),
                               width: 220, height: 220, name: "stamp-\(iso)", desc: iso, dir: dir) { out.append(s) }
        }
        return out
    }

    @MainActor
    private static func sticker<V: View>(_ view: V, width: CGFloat, height: CGFloat,
                                         name: String, desc: String, dir: URL) -> MSSticker? {
        let url = dir.appendingPathComponent("\(name).png")
        // Already rendered for this snapshot signature: reuse the PNG, skip render/encode/write.
        if FileManager.default.fileExists(atPath: url.path) {
            return try? MSSticker(contentsOfFileURL: url, localizedDescription: desc)
        }
        let renderer = ImageRenderer(content: view.frame(width: width, height: height))
        renderer.scale = 3
        guard let image = renderer.uiImage, let png = image.pngData() else { return nil }
        guard (try? png.write(to: url)) != nil else { return nil }
        return try? MSSticker(contentsOfFileURL: url, localizedDescription: desc)
    }
}
