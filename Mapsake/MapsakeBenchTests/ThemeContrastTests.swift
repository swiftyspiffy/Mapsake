import XCTest
import SwiftUI
import UIKit
@testable import Mapsake

@MainActor
final class ThemeContrastTests: XCTestCase {
    func testNativeSidebarWhiteLabelsContrastInBothAppearances() {
        for appearance in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: appearance)
            let fill = UIColor(Theme.sidebarSelectionTint).resolvedColor(with: traits)
            XCTAssertGreaterThanOrEqual(contrast(fill, .white), 4.5,
                "Native selected sidebar labels must not disappear on a white selection fill")
        }
    }

    func testOrdinaryNeutralButtonContrastRemainsUnchanged() {
        for appearance in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: appearance)
            let fill = UIColor(Theme.controlTint).resolvedColor(with: traits)
            let text = UIColor(Theme.controlForeground).resolvedColor(with: traits)
            XCTAssertGreaterThanOrEqual(contrast(fill, text), 4.5)
            if appearance == .dark {
                XCTAssertEqual(luminance(fill), 1, accuracy: 0.001,
                               "Fixing native chrome must not recolor ordinary white buttons")
            }
        }
    }

    func testUnselectedSidebarIconsRemainVisibleAgainstNativeBackground() {
        for appearance in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: appearance)
            let icon = UIColor(Theme.sidebarSelectionTint).resolvedColor(with: traits)
            let background = UIColor.secondarySystemBackground.resolvedColor(with: traits)
            XCTAssertGreaterThanOrEqual(contrast(icon, background), 3,
                "The selection tint also colors unselected native sidebar icons")
        }
    }

    private func contrast(_ lhs: UIColor, _ rhs: UIColor) -> Double {
        let a = luminance(lhs), b = luminance(rhs)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private func luminance(_ color: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a))
        XCTAssertEqual(a, 1)
        func linear(_ c: CGFloat) -> Double {
            let value = Double(c)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}
