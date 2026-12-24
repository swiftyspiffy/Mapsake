//
//  BrandLogos.swift
//  Mapsake
//
import SwiftUI
import UIKit

/// Import and sharing actions are usable with or without optional service artwork.
struct ServiceIcon: View {
    let name: String

    init(_ name: String) {
        self.name = name
    }

    static func symbol(for name: String) -> String {
        switch name {
        case "logo_airbnb": "house.fill"
        case "logo_apple_calendar", "logo_google_calendar": "calendar"
        case "logo_discord": "bubble.left.and.bubble.right.fill"
        case "logo_expedia": "bed.double.fill"
        case "logo_files": "folder.fill"
        case "logo_flightradar24": "antenna.radiowaves.left.and.right"
        case "logo_flighty": "airplane"
        case "logo_foreflight": "location.north.fill"
        case "logo_github": "chevron.left.forwardslash.chevron.right"
        case "logo_immich": "photo.stack"
        case "logo_nomadlist": "globe"
        case "logo_photos": "photo.on.rectangle.angled"
        case "logo_polarsteps": "figure.walk"
        case "logo_skratch": "map.fill"
        case "logo_tripit": "ticket.fill"
        case "logo_tripsy": "suitcase.fill"
        case "logo_twitch": "play.rectangle.fill"
        case "logo_visited": "mappin.and.ellipse"
        case "logo_x": "at"
        case "logo_yandex_disk": "icloud.fill"
        default: "square.and.arrow.down"
        }
    }

    var body: some View {
        Group {
            if let artwork = UIImage(named: name) {
                Image(uiImage: artwork).resizable().scaledToFit()
            } else {
                Image(systemName: Self.symbol(for: name)).resizable().scaledToFit().padding(2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The Instagram glyph: the signature warm-to-violet gradient squircle with a white camera
/// outline (rounded square + lens circle + flash dot).
struct InstagramLogo: View {
    var size: CGFloat = 52
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: [
                    Color(red: 0.99, green: 0.69, blue: 0.31),
                    Color(red: 0.91, green: 0.26, blue: 0.39),
                    Color(red: 0.51, green: 0.23, blue: 0.85)],
                    startPoint: .bottomLeading, endPoint: .topTrailing))
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(.white, lineWidth: size * 0.07)
                .frame(width: size * 0.56, height: size * 0.56)
            Circle().strokeBorder(.white, lineWidth: size * 0.07)
                .frame(width: size * 0.30, height: size * 0.30)
            Circle().fill(.white)
                .frame(width: size * 0.075, height: size * 0.075)
                .offset(x: size * 0.165, y: -size * 0.165)
        }
        .frame(width: size, height: size)
    }
}

/// The Google Drive mark: the tricolor triangle in Google's blue / green / yellow. A clean vector
/// recreation (we don't bundle a trademarked PNG): an upward triangle split from a shared inner
/// point into three faces, blue on the left, green across the bottom, yellow on the right, matching
/// the logo's colour layout.
struct GoogleDriveLogo: View {
    var size: CGFloat = 30
    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width, h = sz.height
            let blue = Color(red: 0.16, green: 0.49, blue: 0.96)   // #2684FC
            let green = Color(red: 0.0, green: 0.68, blue: 0.31)   // #00AC47
            let yellow = Color(red: 1.0, green: 0.73, blue: 0.0)   // #FFBA00
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
            func tri(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Path {
                var path = Path(); path.move(to: a); path.addLine(to: b); path.addLine(to: c); path.closeSubpath(); return path
            }
            // Triangle vertices + the inner point the three faces meet at (just below centre, so the
            // bottom green face reads as a band rather than a large wedge).
            let apex = p(0.50, 0.13), bl = p(0.06, 0.87), br = p(0.94, 0.87), mid = p(0.50, 0.60)
            ctx.fill(tri(apex, bl, mid), with: .color(blue))     // left face
            ctx.fill(tri(bl, br, mid), with: .color(green))      // bottom face
            ctx.fill(tri(br, apex, mid), with: .color(yellow))   // right face
        }
        .frame(width: size, height: size)
    }
}

/// The Apple Messages glyph: a white speech bubble on the green gradient squircle.
struct MessagesLogo: View {
    var size: CGFloat = 52
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: [
                    Color(red: 0.40, green: 0.96, blue: 0.38),
                    Color(red: 0.18, green: 0.80, blue: 0.27)],
                    startPoint: .top, endPoint: .bottom))
            Image(systemName: "bubble.left.fill")
                .font(.system(size: size * 0.46, weight: .bold))
                .foregroundStyle(.white)
                .offset(y: size * 0.01)
        }
        .frame(width: size, height: size)
    }
}
