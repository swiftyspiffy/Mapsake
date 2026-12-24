//
//  HelixView.swift
//  Mapsake
//
//  The Travel DNA hero visual: a custom-drawn double helix whose shape is driven by the trait
//  scores. Ported 1:1 from the design prototype's drawHelix() canvas algorithm ("Aurora" style):
//  two sine strands in a vertical gradient of the trait colors, per-band amplitude that bulges
//  with trait extremity, and one slider-style rung pair per trait (track + score fill + glowing
//  node dot). Static pose (phase 1.35) on cards and shares; the dedicated screen animates.
//

import SwiftUI

/// Everything one helix draw needs. Value type so cards/shares can snapshot a fixed pose.
nonisolated struct HelixSpec {
    var colors: [Color]                       // one per present trait, top to bottom
    var scores: [Double]                      // aligned with colors
    var phase: Double = 1.35                  // static pose used on cards + shares
    var progress: Double = 1                  // 0..1 draw-in (top to bottom)
    var dim = false                           // forming state: gray, faint
    var turns: Double = 2.1
    var pad: CGFloat = 16
    var amp: CGFloat? = nil                   // nil = min(width * 0.22, 80)
    var scale: CGFloat = 1                    // the prototype's `f` multiplier
    var labels: [(name: String, lean: String)]? = nil   // dedicated screen only

    static let formingGray = Color(red: 0x8C / 255, green: 0x91 / 255, blue: 0x9B / 255)
}

/// One static draw of the helix. Wrap in `TimelineView` (see `LiveHelixView`) to animate.
struct HelixCanvas: View {
    let spec: HelixSpec

    var body: some View {
        Canvas(rendersAsynchronously: false) { ctx, size in
            Self.draw(&ctx, size: size, spec: spec)
        }
        .accessibilityHidden(true)   // decorative; the trait bars carry the data
    }

    // MARK: Drawing (ported from the prototype's drawHelix)

    nonisolated static func draw(_ ctx: inout GraphicsContext, size: CGSize, spec: HelixSpec) {
        let cw = size.width, ch = size.height
        guard cw > 0, ch > 0, !spec.colors.isEmpty else { return }

        // Aurora style constants.
        let lw: CGFloat = 3.0          // strand line width
        let haloMul: CGFloat = 3.2     // halo pass width multiplier (0.13 alpha under-glow)
        let ra = 0.5                   // rung alpha base
        let rlw: CGFloat = 2           // rung line width base
        let dotR: CGFloat = 5
        let sa = 0.95                  // strand alpha base
        let glow: CGFloat = 14

        let f = spec.scale
        let top = spec.pad, bot = ch - spec.pad
        let span = bot - top
        guard span > 0 else { return }
        let cx = cw / 2
        let amp = spec.amp ?? min(cw * 0.22, 80)
        let k = spec.turns * 2 * .pi / Double(span)
        let ph = spec.phase
        let end = top + span * CGFloat(max(0, min(1, spec.progress)))
        let n = spec.colors.count
        let scores = spec.scores.count == n ? spec.scores : Array(repeating: 0.5, count: n)
        let dimM = spec.dim ? 0.4 : 1.0
        let rgb = spec.colors.map { TravelDNA.rgba(of: $0) }

        // Local strand amplitude: each trait owns a contiguous vertical band; extreme traits
        // bulge (x1.05), balanced traits stay slim (x0.55), lerped across band boundaries.
        func ampAt(_ yy: CGFloat) -> CGFloat {
            let u = Double((yy - top) / span) * Double(n) - 0.5
            let i0 = max(0, min(n - 1, Int(floor(u))))
            let i1 = min(n - 1, i0 + 1)
            let ft = max(0.0, min(1.0, u - Double(i0)))
            let sv = scores[i0] + (scores[i1] - scores[i0]) * ft
            return amp * CGFloat(0.55 + 0.5 * abs(sv - 0.5) * 2)
        }

        // The strand gradient color at a normalized height t (linear RGB between trait stops).
        func strandColor(_ t: Double, alpha: Double) -> Color {
            if spec.dim { return HelixSpec.formingGray.opacity(alpha) }
            guard n > 1 else { return spec.colors[0].opacity(alpha) }
            let pos = max(0, min(1, t)) * Double(n - 1)
            let i0 = min(n - 2, Int(floor(pos)))
            let ft = pos - Double(i0)
            let a = rgb[i0], b = rgb[i0 + 1]
            return Color(.sRGB,
                         red: a.r + (b.r - a.r) * ft,
                         green: a.g + (b.g - a.g) * ft,
                         blue: a.b + (b.b - a.b) * ft,
                         opacity: alpha)
        }

        // Rungs behind the strands: 2 per trait band, each a slider (faint full track, bright
        // fill of length = score from the left strand, node dot at the score point).
        let nR = n * 2
        for i in 0..<nR {
            let yy = top + (CGFloat(i) + 0.5) * span / CGFloat(nR)
            if yy > end { continue }
            let t = k * Double(yy - top) + ph
            let a1 = sin(t)
            let bandAmp = ampAt(yy)
            let x1 = cx + bandAmp * CGFloat(a1), x2 = cx - bandAmp * CGFloat(a1)
            let ti = i / 2
            let depth = abs(cos(t))
            let col = spec.dim ? HelixSpec.formingGray : spec.colors[ti]
            let s = scores[ti]

            var track = Path()
            track.move(to: CGPoint(x: x1, y: yy))
            track.addLine(to: CGPoint(x: x2, y: yy))
            ctx.stroke(track, with: .color(col.opacity(ra * 0.45 * dimM * (0.3 + 0.7 * depth))),
                       style: StrokeStyle(lineWidth: rlw * 0.8 * f, lineCap: .round))

            let xm = x1 + (x2 - x1) * CGFloat(s)
            var fill = Path()
            fill.move(to: CGPoint(x: x1, y: yy))
            fill.addLine(to: CGPoint(x: xm, y: yy))
            ctx.stroke(fill, with: .color(col.opacity(min(1, ra * 1.7) * dimM * (0.35 + 0.65 * depth))),
                       style: StrokeStyle(lineWidth: rlw * 1.7 * f, lineCap: .round))

            let dotAlpha = min(1, 0.55 + 0.55 * depth) * dimM
            let dotRect = CGRect(x: xm - dotR * f, y: yy - dotR * f, width: dotR * f * 2, height: dotR * f * 2)
            if !spec.dim {
                ctx.drawLayer { layer in
                    layer.addFilter(.shadow(color: col.opacity(dotAlpha), radius: glow * f * 0.45))
                    layer.fill(Path(ellipseIn: dotRect), with: .color(col.opacity(dotAlpha)))
                }
            } else {
                ctx.fill(Path(ellipseIn: dotRect), with: .color(col.opacity(dotAlpha)))
            }
        }

        // Two strands, drawn as short segments so alpha + width can track depth ((cos+1)/2)
        // to fake 3D rotation; the halo pass first (wide, faint) gives the aurora under-glow.
        for pass in (spec.dim ? [1] : [0, 1]) {
            for off in [0.0, Double.pi] {
                var prev: CGPoint?
                var yy = top
                while yy <= end + 0.01 {
                    let t = k * Double(yy - top) + ph + off
                    let px = cx + ampAt(yy) * CGFloat(sin(t))
                    let depth = (cos(t) + 1) / 2
                    if let prev {
                        let width = (pass == 0 ? lw * haloMul : lw) * f * CGFloat(0.55 + 0.6 * depth)
                        let alpha = (pass == 0 ? 0.13 : sa) * dimM * (0.2 + 0.8 * depth)
                        let tMid = Double(((yy + prev.y) / 2 - top) / span)
                        var seg = Path()
                        seg.move(to: prev)
                        seg.addLine(to: CGPoint(x: px, y: yy))
                        ctx.stroke(seg, with: .color(strandColor(tMid, alpha: alpha)),
                                   style: StrokeStyle(lineWidth: width, lineCap: .round))
                    }
                    prev = CGPoint(x: px, y: yy)
                    yy += 3
                }
            }
        }

        // Band labels (dedicated screen only): trait name at the left edge, lean value at the
        // right, in the trait color.
        if let labels = spec.labels {
            for (i, label) in labels.enumerated() where i < n {
                let yc = top + (CGFloat(i) + 0.5) * span / CGFloat(n)
                if yc > end { continue }
                let col = spec.colors[i].opacity(0.92 * dimM)
                ctx.draw(Text(verbatim: label.name.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(col),
                         at: CGPoint(x: 10, y: yc), anchor: .leading)
                ctx.draw(Text(verbatim: label.lean)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(col),
                         at: CGPoint(x: cw - 10, y: yc), anchor: .trailing)
            }
        }
    }
}

/// The animated hero helix: phase advances ~0.55 rad/s and the reveal draws in top-to-bottom
/// over ~1.3 s (cubic ease-out; forming caps at 66%). Respects Reduce Motion (static pose, full
/// draw) and pauses whenever the view leaves the screen.
struct LiveHelixView: View {
    var colors: [Color]
    var scores: [Double]
    var dim = false
    var turns: Double = 2.1
    var pad: CGFloat = 20
    var labels: [(name: String, lean: String)]? = nil
    /// When the staged reveal (re)started; drives the draw-in progress.
    var revealStart: Date
    /// Forming caps the draw at 66% of the height.
    var progressCap: Double = 1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false

    var body: some View {
        // SwiftUI. prefix: the app has its own `TimelineView` (the passport travel timeline).
        SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { timeline in
            let now = timeline.date
            let elapsed = max(0, now.timeIntervalSince(revealStart))
            let raw = min(1, elapsed / (reduceMotion ? 0.6 : 1.3))
            let eased = 1 - pow(1 - raw, 3)
            HelixCanvas(spec: HelixSpec(
                colors: colors, scores: scores,
                phase: reduceMotion ? 1.35 : elapsed * 0.55 + 1.35,
                progress: min(progressCap, reduceMotion ? 1 : eased),
                dim: dim, turns: turns, pad: pad, labels: labels))
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private var paused: Bool {
        if !visible || scenePhase != .active { return true }
        // Under Reduce Motion the pose is static; stop ticking once the draw-in has finished.
        return reduceMotion && Date.now.timeIntervalSince(revealStart) > 1
    }
}
