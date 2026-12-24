import SwiftUI
import Vision
import CoreML
import ImageIO

nonisolated enum ConstellationSaliency {
    /// The photo's attention focal point as a zoom anchor, so match cuts align subject-on-
    /// subject. Center is the graceful fallback.
    nonisolated static func anchor(_ cg: CGImage, orientation: CGImagePropertyOrientation = .up) async -> UnitPoint? {
        #if canImport(Vision)
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNGenerateAttentionBasedSaliencyImageRequest()
                #if targetEnvironment(simulator)
                if let cpu = MLComputeDevice.allComputeDevices.first(where: {
                    if case .cpu = $0 { return true } else { return false }
                }) {
                    request.setComputeDevice(cpu, for: .main)
                }
                #endif
                let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
                do { try handler.perform([request]) } catch {
                    cont.resume(returning: nil); return
                }
                guard let observation = request.results?.first,
                      let box = observation.salientObjects?.first?.boundingBox else {
                    cont.resume(returning: nil); return
                }
                // Vision's boxes are normalized with a bottom-left origin.
                cont.resume(returning: UnitPoint(x: box.midX, y: 1 - box.midY))
            }
        }
        #else
        return nil
        #endif
    }
}
