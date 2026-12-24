import SwiftUI
import CoreLocation

struct TVMaplightCanvas: View {
    let origins: [MaplightOrigin]
    let radius: MaplightRadius

    var body: some View {
        Canvas { context, size in
            let store = CountryGeometryStore.shared
            store.loadIfNeeded()
            let scale = min(size.width / 360, size.height / 180)
            let offX = (size.width - 360 * scale) / 2, offY = (size.height - 180 * scale) / 2
            func point(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
                CGPoint(
                    x: offX + (coordinate.longitude + 180) * scale,
                    y: offY + (90 - coordinate.latitude) * scale)
            }
            for polygons in store.ringsByISO2.values {
                for ring in polygons where ring.count > 2 {
                    var path = Path()
                    for (index, coordinate) in ring.enumerated() {
                        if index == 0 { path.move(to: point(coordinate)) }
                        else { path.addLine(to: point(coordinate)) }
                    }
                    path.closeSubpath()
                    context.fill(path, with: .color(Theme.mapLand))
                    context.stroke(path, with: .color(Theme.text.opacity(0.15)), lineWidth: 0.6)
                }
            }
            for origin in origins {
                let coordinate = origin.coordinate
                let center = point(CLLocationCoordinate2D(
                    latitude: coordinate.latitude, longitude: coordinate.longitude))
                // Equirectangular longitude distance depends on latitude. Do not inflate the
                // coverage radius to make the map glow; the shared engine's radius is geographic.
                let vertical = radius.kilometers / 111.2 * scale
                let horizontal = min(180 * scale, vertical / max(0.02, cos(coordinate.latitude * .pi / 180)))
                for wrap in [-1.0, 0, 1] {
                    let x = center.x + wrap * 360 * scale
                    let rect = CGRect(x: x - horizontal, y: center.y - vertical,
                                      width: horizontal * 2, height: vertical * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(.orange.opacity(0.8)))
                }
            }
        }
        .background(Theme.background)
    }
}
