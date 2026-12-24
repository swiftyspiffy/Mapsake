//
//  ImageEditView.swift
//  Mapsake
//
//  A rotate + freeform-crop + censor-blur editor shown after the user takes or picks a photo (used by the
//  stamp scanner, the passport-page scanner, and re-editing a saved stamp). The user can rotate in 90 degree
//  steps, straighten with a dial, pinch-zoom + pan, drag a crop rectangle, and paint a blur over sensitive
//  details to censor them before sharing. Returns the edited image. iOS / iPadOS / Mac (no camera, but can
//  crop/censor a picked photo); not tvOS / App Clip.
//

#if !os(tvOS) && !APPCLIP
import SwiftUI
import UIKit
import CoreImage

struct ImageEditView: View {
    var onCancel: () -> Void
    var onDone: (UIImage) -> Void

    @Environment(AppState.self) private var appState
    @State private var working: UIImage
    /// Crop rectangle, normalized 0...1 within the displayed image.
    @State private var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// Fine "straighten" angle in degrees (the 90 deg steps are baked into `working`); the image rotates
    /// live behind a fixed crop frame and is zoomed to keep the frame filled, like the Photos editor.
    @State private var fineAngle: Double = 0
    /// Pinch zoom (>= 1) and pan (a fraction of the fitted frame), so the user can frame within the crop.
    @State private var userScale: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var gestureBaseScale: CGFloat?
    @State private var gestureBasePan: CGSize?

    // Censor blur brush. Strokes are normalized (0...1 in image space, like `crop`); radius is a fraction
    // of the image width. `blurredPreview` is a regenerable fully-blurred copy shown through the brush mask.
    @State private var brushMode = false
    @State private var strokes: [BrushStroke] = []
    @State private var currentStroke: BrushStroke?
    @State private var brushRadius: CGFloat = 0.05
    @State private var blurredPreview: UIImage?

    private var accent: Color { appState.accent }
    private let handle: CGFloat = 26
    private let minFraction: CGFloat = 0.12
    private let maxZoom: CGFloat = 8

    struct BrushStroke: Identifiable { let id = UUID(); var points: [CGPoint]; var radius: CGFloat }

    init(image: UIImage, onCancel: @escaping () -> Void, onDone: @escaping (UIImage) -> Void) {
        self.onCancel = onCancel
        self.onDone = onDone
        _working = State(initialValue: image.normalizedUp())
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let img = fittedRect(in: geo.size)
                    ZStack {
                        Group {
                            if brushMode {
                                imageStack(img).gesture(paintGesture(img))
                            } else {
                                imageStack(img).gesture(zoomGesture(img: img).simultaneously(with: panGesture(img: img)))
                            }
                        }
                        .position(x: img.midX, y: img.midY)
                        if !brushMode { cropOverlay(imageRect: img) }
                    }
                }
                .padding(16)
                if !brushMode {
                    RotationDial(degrees: $fineAngle, tint: accent)
                        .padding(.horizontal, 24)
                }
                toolbar
            }
            .background(Color.black.opacity(0.92).ignoresSafeArea())
            .environment(\.colorScheme, .dark)
            .navigationTitle("Adjust photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { onCancel() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Use photo") { apply() }.fontWeight(.semibold) }
            }
        }
    }

    private var toolbar: some View {
        VStack(spacing: 12) {
            if brushMode {
                HStack(spacing: 14) {
                    Image(systemName: "smallcircle.filled.circle").font(.footnote)
                    Slider(value: $brushRadius, in: 0.02...0.15)
                    Image(systemName: "smallcircle.filled.circle").font(.title3)
                    Button { if !strokes.isEmpty { strokes.removeLast() } } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(strokes.isEmpty).accessibilityLabel("Undo stroke")
                }
                .tint(Theme.controlTint).foregroundStyle(.white).padding(.horizontal, 24)
                Text("Paint over anything you want to hide before sharing.")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            HStack(spacing: 26) {
                Button { rotate(clockwise: false) } label: { Image(systemName: "rotate.left") }.disabled(brushMode)
                Button { rotate(clockwise: true) } label: { Image(systemName: "rotate.right") }.disabled(brushMode)
                Button { resetEdits() } label: { Image(systemName: "arrow.counterclockwise") }
                    .disabled(isReset && strokes.isEmpty).accessibilityLabel("Reset")
                Button { toggleBrush() } label: {
                    Image(systemName: brushMode ? "paintbrush.pointed.fill" : "paintbrush.pointed")
                        .padding(8)
                        .background(brushMode ? accent.opacity(0.25) : .clear, in: Circle())
                }
                .accessibilityLabel("Censor")
            }
            .font(.title2).tint(Theme.controlTint).padding(.vertical, 14)
        }
    }

    // MARK: Image + brush

    private func imageStack(_ img: CGRect) -> some View {
        ZStack {
            Image(uiImage: working).resizable().scaledToFit()
                .frame(width: img.width, height: img.height)
                .scaleEffect(coverScale(fineAngle * .pi / 180) * userScale)
                .rotationEffect(.degrees(fineAngle))
                .offset(x: pan.width * img.width, y: pan.height * img.height)
            if brushMode, let blurredPreview {
                Image(uiImage: blurredPreview).resizable().scaledToFit()
                    .frame(width: img.width, height: img.height)
                    .mask { brushMaskCanvas(img) }
                    .allowsHitTesting(false)
            }
        }
        .frame(width: img.width, height: img.height)
        .clipped()
        .contentShape(Rectangle())
    }

    private func brushMaskCanvas(_ img: CGRect) -> some View {
        Canvas { ctx, size in
            for stroke in strokes + (currentStroke.map { [$0] } ?? []) {
                guard let first = stroke.points.first else { continue }
                var path = Path()
                path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
                for p in stroke.points.dropFirst() {
                    path.addLine(to: CGPoint(x: p.x * size.width, y: p.y * size.height))
                }
                if stroke.points.count == 1 {
                    path.addLine(to: CGPoint(x: first.x * size.width + 0.5, y: first.y * size.height))
                }
                ctx.stroke(path, with: .color(.white),
                           style: StrokeStyle(lineWidth: stroke.radius * 2 * size.width, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: img.width, height: img.height)
    }

    private func paintGesture(_ img: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                let p = CGPoint(x: min(max(v.location.x / img.width, 0), 1),
                                y: min(max(v.location.y / img.height, 0), 1))
                if currentStroke == nil { currentStroke = BrushStroke(points: [p], radius: brushRadius) }
                else { currentStroke?.points.append(p) }
            }
            .onEnded { _ in
                if let s = currentStroke { strokes.append(s) }
                currentStroke = nil
            }
    }

    private func toggleBrush() {
        brushMode.toggle()
        if brushMode {
            withAnimation { userScale = 1; pan = .zero; fineAngle = 0 }
            if blurredPreview == nil { blurredPreview = working.censorBlurred() }
        }
    }

    private func resetEdits() {
        withAnimation { crop = CGRect(x: 0, y: 0, width: 1, height: 1); userScale = 1; pan = .zero }
        strokes = []
        currentStroke = nil
    }

    // MARK: Crop overlay

    private func cropOverlay(imageRect img: CGRect) -> some View {
        let rect = CGRect(x: img.minX + crop.minX * img.width, y: img.minY + crop.minY * img.height,
                          width: crop.width * img.width, height: crop.height * img.height)
        return ZStack {
            // Dim + frame are purely visual (non-interactive) so a touch in the interior pans the image;
            // only the corner handles below capture touches (to resize the crop).
            Rectangle().fill(Color.black.opacity(0.55))
                .cropPunchOut { Rectangle().frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY) }
                .allowsHitTesting(false)
            Rectangle().stroke(Color.white, lineWidth: 1.5)
                .frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)
            ForEach(Corner.allCases, id: \.self) { corner in
                Circle().fill(Color.white).frame(width: handle, height: handle)
                    .overlay(Circle().stroke(accent, lineWidth: 3))
                    .position(cornerPoint(corner, in: rect))
                    .gesture(cornerGesture(corner, img: img))
            }
        }
    }

    private enum Corner: CaseIterable { case tl, tr, bl, br }

    private func cornerPoint(_ c: Corner, in r: CGRect) -> CGPoint {
        switch c {
        case .tl: CGPoint(x: r.minX, y: r.minY)
        case .tr: CGPoint(x: r.maxX, y: r.minY)
        case .bl: CGPoint(x: r.minX, y: r.maxY)
        case .br: CGPoint(x: r.maxX, y: r.maxY)
        }
    }

    private func cornerGesture(_ c: Corner, img: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0).onChanged { value in
            let nx = clamp((value.location.x - img.minX) / img.width)
            let ny = clamp((value.location.y - img.minY) / img.height)
            var minX = crop.minX, minY = crop.minY, maxX = crop.maxX, maxY = crop.maxY
            switch c {
            case .tl: minX = min(nx, maxX - minFraction); minY = min(ny, maxY - minFraction)
            case .tr: maxX = max(nx, minX + minFraction); minY = min(ny, maxY - minFraction)
            case .bl: minX = min(nx, maxX - minFraction); maxY = max(ny, minY + minFraction)
            case .br: maxX = max(nx, minX + minFraction); maxY = max(ny, minY + minFraction)
            }
            crop = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
    }

    private var isReset: Bool {
        crop == CGRect(x: 0, y: 0, width: 1, height: 1) && userScale == 1 && pan == .zero
    }

    /// Pinch to zoom the image (1...maxZoom), re-clamping the pan so it can't expose empty edges.
    private func zoomGesture(img: CGRect) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let base = gestureBaseScale ?? userScale
                if gestureBaseScale == nil { gestureBaseScale = userScale }
                userScale = min(max(base * value.magnification, 1), maxZoom)
                pan = clampedPan(pan)
            }
            .onEnded { _ in gestureBaseScale = nil }
    }

    /// Drag to pan the image within the crop frame.
    private func panGesture(img: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let base = gestureBasePan ?? pan
                if gestureBasePan == nil { gestureBasePan = pan }
                let next = CGSize(width: base.width + value.translation.width / img.width,
                                  height: base.height + value.translation.height / img.height)
                pan = clampedPan(next)
            }
            .onEnded { _ in gestureBasePan = nil }
    }

    /// Keep the (rotation-cover-scaled, zoomed) image covering the crop frame: the image half-extent is
    /// `s/2` of the frame, so the pan can move at most `(s - 1)/2` before an edge would show.
    private func clampedPan(_ p: CGSize) -> CGSize {
        let s = coverScale(fineAngle * .pi / 180) * userScale
        let maxPan = max(0, (s - 1) / 2)
        return CGSize(width: min(max(p.width, -maxPan), maxPan),
                      height: min(max(p.height, -maxPan), maxPan))
    }


    private func clamp(_ v: CGFloat, max hi: CGFloat = 1) -> CGFloat { Swift.min(Swift.max(v, 0), hi) }

    // MARK: Geometry

    private func fittedRect(in size: CGSize) -> CGRect {
        let a = working.size.width / max(working.size.height, 1)
        let containerA = size.width / max(size.height, 1)
        let w: CGFloat, h: CGFloat
        if a > containerA { w = size.width; h = size.width / a } else { h = size.height; w = size.height * a }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// How much to zoom the image so that, rotated by `theta` (radians), it still fully covers its frame
    /// (no empty corners), keeping the crop frame filled the way the Photos editor does.
    private func coverScale(_ theta: Double) -> CGFloat {
        let c = abs(cos(theta)), s = abs(sin(theta))
        let w = working.size.width, h = max(working.size.height, 1)
        let r = max(h / w, w / h)
        return CGFloat(c) + r * CGFloat(s)
    }

    // MARK: Actions

    private func rotate(clockwise: Bool) {
        working = working.rotated90(clockwise: clockwise)
        crop = CGRect(x: 0, y: 0, width: 1, height: 1)
        userScale = 1
        pan = .zero
        // The censor strokes were painted in the pre-rotation orientation, so discard them.
        strokes = []
        currentStroke = nil
        blurredPreview = nil
    }

    private func apply() {
        // Censor first (in `working`'s normalized space), then crop/rotate/zoom composes on top unchanged.
        let base = (!strokes.isEmpty && blurredPreview != nil)
            ? working.censored(strokes: strokes, blurred: blurredPreview!)
            : working
        if isReset && fineAngle == 0 { onDone(base); return }
        onDone(base.baked(crop: crop, angleDegrees: fineAngle,
                          coverScale: coverScale(fineAngle * .pi / 180), userScale: userScale, pan: pan))
    }
}

private extension UIImage {
    /// One shared CIContext for the censor blur (creating one per call is expensive).
    static let censorContext = CIContext()

    /// A fully Gaussian-blurred copy (downscaled first for speed; the blur hides the upscale on bake).
    /// Clamped before blurring so the edges don't go transparent.
    func censorBlurred() -> UIImage? {
        let src = downscaled(to: 1400)
        guard let ci = CIImage(image: src) else { return nil }
        let blurred = ci.clampedToExtent().applyingGaussianBlur(sigma: 13).cropped(to: ci.extent)
        guard let cg = UIImage.censorContext.createCGImage(blurred, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    func downscaled(to maxDim: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxDim else { return self }
        let f = maxDim / longest
        let newSize = CGSize(width: size.width * f, height: size.height * f)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: fmt).image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    /// Composite the blurred copy over this image, clipped to the painted brush strokes (normalized
    /// 0...1, radius a fraction of width). Operates in `.up` pixel space so it composes with `baked(...)`.
    func censored(strokes: [ImageEditView.BrushStroke], blurred: UIImage) -> UIImage {
        let up = normalizedUp()
        let w = up.size.width, h = up.size.height
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = up.scale
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { rctx in
            let ctx = rctx.cgContext
            up.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
            let clip = CGMutablePath()
            for stroke in strokes {
                guard let first = stroke.points.first else { continue }
                let line = CGMutablePath()
                line.move(to: CGPoint(x: first.x * w, y: first.y * h))
                for p in stroke.points.dropFirst() { line.addLine(to: CGPoint(x: p.x * w, y: p.y * h)) }
                if stroke.points.count == 1 { line.addLine(to: CGPoint(x: first.x * w + 0.5, y: first.y * h)) }
                clip.addPath(line.copy(strokingWithWidth: stroke.radius * 2 * w, lineCap: .round, lineJoin: .round, miterLimit: 10))
            }
            guard !clip.isEmpty else { return }
            ctx.addPath(clip); ctx.clip()
            blurred.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    /// Redraw with `.up` orientation so crop/rotate math operates on the pixels as displayed.
    func normalizedUp() -> UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat(); format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(in: CGRect(origin: .zero, size: size)) }
    }

    func rotated90(clockwise: Bool) -> UIImage {
        let newSize = CGSize(width: size.height, height: size.width)
        let format = UIGraphicsImageRendererFormat(); format.scale = scale
        return UIGraphicsImageRenderer(size: newSize, format: format).image { ctx in
            let c = ctx.cgContext
            c.translateBy(x: newSize.width / 2, y: newSize.height / 2)
            c.rotate(by: clockwise ? .pi / 2 : -.pi / 2)
            draw(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        }
    }

    /// Apply the straighten angle (degrees) + cover zoom + pinch zoom + pan + a normalized crop in one
    /// pass, mirroring the live preview (image scaled/rotated about its center, then panned, behind a
    /// fixed crop frame). `pan` is a fraction of the fitted frame; in image-pixel space that is pan * size.
    func baked(crop: CGRect, angleDegrees: Double, coverScale cover: CGFloat, userScale: CGFloat, pan: CGSize) -> UIImage {
        let up = normalizedUp()
        let w = up.size.width, h = up.size.height
        let outW = max(1, crop.width * w), outH = max(1, crop.height * h)
        let theta = angleDegrees * .pi / 180
        let s = cover * userScale
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = up.scale
        return UIGraphicsImageRenderer(size: CGSize(width: outW, height: outH), format: fmt).image { rctx in
            let ctx = rctx.cgContext
            // Compose, outermost first: shift crop top-left to the origin, apply the screen-space pan,
            // move to the image center, rotate, zoom, then draw the image centered on the origin.
            ctx.translateBy(x: -crop.minX * w, y: -crop.minY * h)
            ctx.translateBy(x: pan.width * w, y: pan.height * h)
            ctx.translateBy(x: w / 2, y: h / 2)
            ctx.rotate(by: theta)
            ctx.scaleBy(x: s, y: s)
            up.draw(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        }
    }
}

/// Punch a hole in a view using another view as the mask (for the dimmed-outside-crop effect).
private extension View {
    func cropPunchOut<Mask: View>(@ViewBuilder _ mask: () -> Mask) -> some View {
        self.mask {
            Rectangle().overlay(mask().blendMode(.destinationOut))
        }
    }
}
#endif
