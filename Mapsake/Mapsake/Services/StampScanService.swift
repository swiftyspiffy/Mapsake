//
//  StampScanService.swift
//  Mapsake
//
//  On-device OCR for a passport stamp image (Apple Vision). This is an ASSIST: passport stamps
//  are wildly varied and often faded/overlapping/rotated, so we extract whatever text we can and
//  hand it to StampMatcher, which proposes countries the user confirms with a tap. It never auto-
//  commits. All on-device (no network, no third party), matching the app's privacy stance.
//

import Foundation
import CoreGraphics
import OSLog
#if canImport(Vision)
import Vision
#endif
#if canImport(UIKit)
import UIKit
#endif

/// One recognized line of text plus its normalized bounding box (Vision's bottom-left origin),
/// kept so the later full-page scan can crop a region around a matched token.
struct RecognizedToken: Sendable {
    let text: String
    let box: CGRect
    /// Vision's confidence for the chosen line. Tests and non-Vision parsers default to certainty.
    let confidence: Float

    init(text: String, box: CGRect, confidence: Float = 1) {
        self.text = text
        self.box = box
        self.confidence = min(1, max(0, confidence))
    }
}

enum StampScanService {
    static let recognitionLanguages = [
        "en-US", "de-DE", "es-ES", "fr-FR", "it-IT", "ja-JP", "ko-KR",
        "pt-PT", "ru-RU", "uk-UA", "zh-Hans",
        "fi-FI", "bg-BG",
    ]

    /// Recognize text on a stamp / document image, off the main thread. Returns the recognized lines;
    /// empty on failure (the flow then falls back to the manual picker). `languageCorrection` is left on
    /// for prose like stamps, but turned OFF for passport scans so the machine-readable zone (a run of
    /// letters, digits, and `<`) is not "corrected" into words.
    static func recognizeText(in image: ThumbnailImage, languageCorrection: Bool = true) async -> [RecognizedToken] {
        #if canImport(Vision) && canImport(UIKit)
        guard let cg = image.cgImage else {
            Log.stamps.error("OCR: image has no CGImage")
            return []
        }
        let orientation = cgOrientation(image.imageOrientation)
        return await withCheckedContinuation { (cont: CheckedContinuation<[RecognizedToken], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest { req, _ in
                    let obs = (req.results as? [VNRecognizedTextObservation]) ?? []
                    let tokens: [RecognizedToken] = obs.compactMap { o in
                        guard let top = o.topCandidates(1).first else { return nil }
                        return RecognizedToken(
                            text: top.string, box: o.boundingBox, confidence: top.confidence
                        )
                    }
                    Log.stamps.info("OCR recognized \(tokens.count, privacy: .public) line(s)")
                    cont.resume(returning: tokens)
                }
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = languageCorrection
                // Vision's available languages vary by OS. Request the supported intersection so
                // adding an app language cannot make an otherwise valid OCR request fail.
                let supported = Set((try? request.supportedRecognitionLanguages()) ?? [])
                let languages = recognitionLanguages.filter { supported.contains($0) }
                if !languages.isEmpty { request.recognitionLanguages = languages }
                Log.stamps.debug("OCR configured \(languages.count, privacy: .public) supported languages")
                let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
                do { try handler.perform([request]) }
                catch {
                    Log.stamps.error("OCR perform failed: \(error.localizedDescription, privacy: .public)")
                    cont.resume(returning: [])
                }
            }
        }
        #else
        return []
        #endif
    }

    #if canImport(UIKit)
    /// Map a UIImage orientation to the Core Graphics orientation Vision expects, so a photo shot in
    /// any orientation is read upright.
    private static func cgOrientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch o {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
    #endif
}
