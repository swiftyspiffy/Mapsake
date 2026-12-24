//
//  ActivityView.swift
//  Mapsake
//
//  Thin UIActivityViewController wrapper for sharing exported files.
//

import SwiftUI
import UIKit

/// An identifiable URL so we can drive a share sheet via `.sheet(item:)`.
struct ShareableFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    var cleanupManagedURLs = true
    var onComplete: ((Bool) -> Void)? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        let urls = cleanupManagedURLs ? items.compactMap { $0 as? URL }.filter(TemporaryFileStore.isManaged) : []
        controller.completionWithItemsHandler = { _, completed, _, _ in
            if cleanupManagedURLs {
                for url in urls { TemporaryFileStore.remove(url) }
            }
            onComplete?(completed)
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
