import SwiftUI
import UIKit
import XCTest
@testable import unipad

/// The app follows the system text size up to the largest size reachable without Larger Text, and
/// draws the accessibility sizes at that size.
@MainActor
final class TextSizeCapTests: XCTestCase {
    func testTheCapIsTheLargestSizeWithoutLargerText() {
        XCTAssertEqual(TextSizeCap.largest, .xxxLarge)
        XCTAssertFalse(TextSizeCap.largest.isAccessibilitySize)
        XCTAssertEqual(TextSizeCap.largestCategory, .extraExtraExtraLarge)
    }

    /// Sizes up to the cap are left to the system; every larger one is drawn at the cap.
    func testOnlySizesAboveTheCapAreOverridden() {
        let followed: [UIContentSizeCategory] = [
            .unspecified, .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
        ]
        for size in followed {
            XCTAssertNil(TextSizeCap.override(for: size), size.rawValue)
        }
        let capped: [UIContentSizeCategory] = [
            .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
            .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
        ]
        for size in capped {
            XCTAssertEqual(TextSizeCap.override(for: size), .extraExtraExtraLarge, size.rawValue)
        }
    }
}
