import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The largest text size the app draws. Text sizes up to it are followed as set; the larger
/// accessibility sizes draw the app at this size. The system setting itself is never changed.
enum TextSizeCap {
    /// The largest size reachable without Larger Text turned on: body text 23 points instead of 17.
    static let largest: DynamicTypeSize = .xxxLarge

    #if canImport(UIKit)
    static var largestCategory: UIContentSizeCategory { UIContentSizeCategory(largest) }

    /// The size the app's scene is set to draw at when the system is at `system`, or nil where the
    /// system's own size is drawn as it is.
    static func override(for system: UIContentSizeCategory) -> UIContentSizeCategory? {
        system > largestCategory ? largestCategory : nil
    }
    #endif
}

extension View {
    /// Caps the text size of the window this view is in and of every other window of its scene.
    /// Alerts and menus are drawn by the system in windows of their own, which take their text size
    /// from the scene, not from this view's window or SwiftUI's environment. Apply it once, to a
    /// view as large as its window.
    @ViewBuilder
    func cappingTextSize() -> some View {
        #if os(iOS)
        dynamicTypeSize(...TextSizeCap.largest)
            .background(WindowObserver { window in
                if window.maximumContentSizeCategory != TextSizeCap.largestCategory {
                    window.maximumContentSizeCategory = TextSizeCap.largestCategory
                }
                if let scene = window.windowScene { SceneTextSizeCap.cap(scene) }
            })
        #else
        dynamicTypeSize(...TextSizeCap.largest)
        #endif
    }
}

#if os(iOS)
/// Sets each scene's text size to the cap while the system's is larger, and leaves the system's
/// size to the scene again once it is at or below the cap.
enum SceneTextSizeCap {
    private static let scenes = NSHashTable<UIWindowScene>.weakObjects()
    private static var observer: NSObjectProtocol?

    static func cap(_ scene: UIWindowScene) {
        if !scenes.contains(scene) { scenes.add(scene) }
        update(scene)
        guard observer == nil else { return }
        // Posted when the size is changed in Settings or Control Center while the app runs.
        observer = NotificationCenter.default.addObserver(
            forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                for scene in scenes.allObjects { update(scene) }
            }
        }
    }

    private static func update(_ scene: UIWindowScene) {
        let traits = scene.traitOverrides
        if let size = TextSizeCap.override(for: UIApplication.shared.preferredContentSizeCategory) {
            if !traits.contains(UITraitPreferredContentSizeCategory.self) || traits.preferredContentSizeCategory != size {
                scene.traitOverrides.preferredContentSizeCategory = size
            }
        } else if traits.contains(UITraitPreferredContentSizeCategory.self) {
            scene.traitOverrides.remove(UITraitPreferredContentSizeCategory.self)
        }
    }
}
#endif
