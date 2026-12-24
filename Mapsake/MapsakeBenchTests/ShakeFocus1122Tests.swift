import XCTest
import UIKit
@testable import Mapsake

#if os(iOS) && !targetEnvironment(macCatalyst)
@MainActor
final class ShakeFocus1122Tests: XCTestCase {
    func testShakeListenerDoesNotStealTextFieldOrTextViewFocusOnAppearance() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let originalWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true; originalWindow?.makeKey() }
        let listener = PerformanceSnapshotShakeListener.Controller(enabled: true, onShake: {})
        root.addChild(listener)
        root.view.addSubview(listener.view)
        listener.didMove(toParent: root)
        let inputs: [UIView] = [UITextField(), UITextView()]
        for input in inputs {
            input.frame = CGRect(x: 10, y: 80, width: 240, height: 60)
            root.view.addSubview(input)
            XCTAssertTrue(input.becomeFirstResponder())
            listener.viewDidAppear(false)
            XCTAssertTrue(input.isFirstResponder, "Opt-in shake diagnostics must not dismiss an editor")
            for _ in 0..<25 { listener.refreshFirstResponderIfAvailable() }
            XCTAssertTrue(input.isFirstResponder, "Repeated SwiftUI updates must preserve input focus")
            input.resignFirstResponder()
            input.removeFromSuperview()
        }
    }

    func testShakeListenerResumesAfterEditingWithoutTakingTheNextFieldsFocus() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let originalWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true; originalWindow?.makeKey() }
        var shakes = 0
        let listener = PerformanceSnapshotShakeListener.Controller(enabled: true, onShake: { shakes += 1 })
        root.addChild(listener)
        root.view.addSubview(listener.view)
        listener.didMove(toParent: root)
        let first = UITextField(frame: CGRect(x: 10, y: 80, width: 240, height: 60))
        let next = UITextView(frame: CGRect(x: 10, y: 150, width: 240, height: 60))
        root.view.addSubview(first)
        root.view.addSubview(next)
        XCTAssertTrue(first.becomeFirstResponder())
        XCTAssertTrue(next.becomeFirstResponder())
        await nextMainQueueTurn()
        XCTAssertTrue(next.isFirstResponder)
        next.resignFirstResponder()
        await nextMainQueueTurn()
        XCTAssertTrue(listener.isFirstResponder, "Shaking must work again after the editor closes")
        listener.motionEnded(.motionShake, with: nil)
        XCTAssertEqual(shakes, 1)
        listener.enabled = false
        listener.refreshFirstResponderIfAvailable()
        XCTAssertFalse(listener.isFirstResponder)
        listener.motionEnded(.motionShake, with: nil)
        XCTAssertEqual(shakes, 1, "Disabled diagnostics must not capture or upload")
    }

    func testShakeFocusChecksRemainBoundedForLargeViewHierarchies() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let originalWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true; originalWindow?.makeKey() }
        let listener = PerformanceSnapshotShakeListener.Controller(enabled: true, onShake: {})
        root.addChild(listener)
        root.view.addSubview(listener.view)
        listener.didMove(toParent: root)
        for _ in 0..<1_000 { root.view.addSubview(UIView()) }
        let field = UITextField(frame: CGRect(x: 10, y: 80, width: 240, height: 60))
        root.view.addSubview(field)
        XCTAssertTrue(field.becomeFirstResponder())
        Bench.measure("diagnostics.shakeFocus@small", tier: .small, iterations: 10) {
            for _ in 0..<100 { listener.refreshFirstResponderIfAvailable() }
        }
        XCTAssertTrue(field.isFirstResponder)
    }

    private func nextMainQueueTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
#endif
