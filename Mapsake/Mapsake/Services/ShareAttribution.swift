//
//  ShareAttribution.swift
//  Mapsake
//
//  Privacy-safe download links attached to exported Mapsake keepsakes. The short website route
//  redirects to the App Store and preserves only the originating share surface as a campaign.
//

import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Synchronization
import UIKit

nonisolated enum ShareCampaign: String {
    case passport
    case reel
    case rewind
    case constellation
    case travelDNA = "travel-dna"
    case tripCapsule = "trip-capsule"
}

nonisolated enum ShareAttribution {
    static func downloadURL(_ campaign: ShareCampaign) -> URL {
        URL(string: "https://mapsake.app/d/\(campaign.rawValue)")!
    }

    static func activityItems(_ item: Any, campaign: ShareCampaign) -> [Any] {
        [item, downloadURL(campaign)]
    }
}

/// High-contrast, offline QR codes for exported keepsakes. The encoded URL contains only the
/// share surface campaign; it never contains a person's travel data or identity.
nonisolated enum ShareQRCode {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])
    private struct Key: Hashable {
        let url: URL
        let dimension: CGFloat
    }
    private struct Images {
        var values: [Key: UIImage] = [:]
        var bytes = 0
    }
    private static let images = Mutex(Images())
    private static let maximumCachedBytes = 4 * 1_024 * 1_024

    static func image(for campaign: ShareCampaign, dimension: CGFloat = 256) -> UIImage? {
        image(for: ShareAttribution.downloadURL(campaign), dimension: dimension)
    }

    static func image(for url: URL, dimension: CGFloat = 256) -> UIImage? {
        guard dimension.isFinite, dimension > 0, dimension <= 4_096 else { return nil }
        let key = Key(url: url, dimension: dimension)
        // Cards repeatedly ask for the same campaign code during layout/scrolling. Serialize the
        // small first render as well as cache lookup so concurrent exports cannot stampede Core Image.
        // This cache is display-only, bounded to 16 images / 4 MiB, and never written to disk.
        return images.withLock { cache in
            if let image = cache.values[key] { return image }
            guard let image = Log.measure("share.qrCold", { render(url, dimension: dimension) }),
                  let cg = image.cgImage else { return nil }
            let cost = cg.bytesPerRow * cg.height
            if cost <= maximumCachedBytes {
                if cache.values.count >= 16 || cache.bytes + cost > maximumCachedBytes {
                    cache = Images()
                }
                cache.values[key] = image
                cache.bytes += cost
            }
            return image
        }
    }

    private static func render(_ url: URL, dimension: CGFloat) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent.integral
        let scale = max(1, floor(dimension / extent.width))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// A legible final frame for videos shared into feeds where the accompanying URL may be hidden.
/// It intentionally contains no personal stats: the user's map owns the story; this frame only
/// gives viewers a way to make their own.
nonisolated enum ShareEndFrame {
    static func image(size: CGSize, campaign: ShareCampaign, accent: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let cg = renderer.cgContext
            let colors = [
                UIColor(red: 0.035, green: 0.045, blue: 0.075, alpha: 1).cgColor,
                UIColor.black.cgColor,
            ]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors as CFArray, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero,
                                      end: CGPoint(x: 0, y: size.height), options: [])
            }

            cg.setFillColor(accent.withAlphaComponent(0.14).cgColor)
            cg.fillEllipse(in: CGRect(x: size.width * 0.16, y: size.height * 0.15,
                                      width: size.width * 0.68, height: size.width * 0.68))

            let headline = NSAttributedString(string: String(localized: "Make your own travel map"), attributes: [
                .font: UIFont.systemFont(ofSize: 72, weight: .bold),
                .foregroundColor: UIColor.white,
            ])
            drawCentered(headline, width: size.width, y: 350)
            let subhead = NSAttributedString(string: String(localized: "Free. Private. Built from your photos."), attributes: [
                .font: UIFont.systemFont(ofSize: 34, weight: .medium),
                .foregroundColor: UIColor.white.withAlphaComponent(0.68),
            ])
            drawCentered(subhead, width: size.width, y: 460)

            let qrSide = min(size.width * 0.42, 440)
            let qrRect = CGRect(x: (size.width - qrSide) / 2, y: 650, width: qrSide, height: qrSide)
            let quiet = qrRect.insetBy(dx: -28, dy: -28)
            let quietPath = UIBezierPath(roundedRect: quiet, cornerRadius: 36)
            UIColor.white.setFill()
            quietPath.fill()
            ShareQRCode.image(for: campaign, dimension: qrSide)?.draw(in: qrRect)

            let scan = NSAttributedString(string: String(localized: "Scan to get Mapsake"), attributes: [
                .font: UIFont.systemFont(ofSize: 32, weight: .semibold),
                .foregroundColor: UIColor.white,
            ])
            drawCentered(scan, width: size.width, y: quiet.maxY + 60)
            let url = NSAttributedString(string: "mapsake.app", attributes: [
                .font: UIFont.monospacedSystemFont(ofSize: 28, weight: .medium),
                .foregroundColor: accent,
                .kern: 1.5,
            ])
            drawCentered(url, width: size.width, y: quiet.maxY + 112)

            let brand = NSMutableAttributedString(string: "Mapsake", attributes: [
                .font: UIFont.systemFont(ofSize: 44, weight: .semibold),
                .foregroundColor: UIColor.white,
            ])
            brand.append(NSAttributedString(string: ".", attributes: [
                .font: UIFont.systemFont(ofSize: 44, weight: .semibold),
                .foregroundColor: accent,
            ]))
            drawCentered(brand, width: size.width, y: size.height - 150)
        }
    }

    private static func drawCentered(_ string: NSAttributedString, width: CGFloat, y: CGFloat) {
        let measured = string.size()
        string.draw(at: CGPoint(x: (width - measured.width) / 2, y: y))
    }
}
