#if os(iOS)
import SwiftUI
import UIKit

/// Reports that a finger came down anywhere in the window, without taking part in handling the touch.
struct WindowTouchObserver: UIViewRepresentable {
    let onTouch: () -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.recognizer.onTouch = onTouch
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: ObserverView, context: Context) {
        view.recognizer.onTouch = onTouch
    }

    final class ObserverView: UIView {
        let recognizer = TouchRecognizer()

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            recognizer.view?.removeGestureRecognizer(recognizer)
            newWindow?.addGestureRecognizer(recognizer)
        }
    }

    /// Never recognizes, so it neither delays, cancels nor excludes another gesture.
    final class TouchRecognizer: UIGestureRecognizer {
        var onTouch: (() -> Void)?

        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            state = .failed
            onTouch?()
        }
    }
}
#endif
