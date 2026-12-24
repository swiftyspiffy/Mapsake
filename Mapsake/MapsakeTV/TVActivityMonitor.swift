import SwiftUI
import UIKit

/// Observes activity without recognizing, cancelling, or consuming remote input.
struct TVActivityMonitor: UIViewRepresentable {
    var activity: () -> Void
    final class Sensor: UIGestureRecognizer {
        var activity: (() -> Void)?
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            activity?()
            state = .failed
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { activity?() }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { activity?() }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { activity?(); state = .failed }
        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    }
    final class Host: UIView {
        let sensor = Sensor()
        weak var attached: UIWindow?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            attached?.removeGestureRecognizer(sensor)
            attached = window
            sensor.cancelsTouchesInView = false
            sensor.delaysTouchesBegan = false
            sensor.delaysTouchesEnded = false
            window?.addGestureRecognizer(sensor)
        }
    }
    func makeUIView(context: Context) -> Host { Host() }
    func updateUIView(_ view: Host, context: Context) { view.sensor.activity = activity }
    static func dismantleUIView(_ view: Host, coordinator: ()) {
        view.attached?.removeGestureRecognizer(view.sensor)
        view.sensor.activity = nil
    }
}
