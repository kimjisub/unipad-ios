import SwiftUI

/// The back chevron of a screen that hides the navigation bar, where it is the only way out.
/// Its tappable area is grown to at least 44pt around the glyph while the negative padding
/// keeps the layout exactly where the glyph is. Beside the window controls of a resized
/// window the controls take the part of that area that lies over them, not the glyph.
struct ScreenHeaderBackButton: View {
    private static let hitOutset: CGFloat = 16

    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .foregroundStyle(AppColors.textPrimary)
                .padding(Self.hitOutset)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .padding(-Self.hitOutset)
        .padding(.trailing, 4)
        // The glyph's name, kept on the button wherever the screen is shown from.
        .accessibilityIdentifier("chevron.left")
    }
}

extension View {
    /// Keeps a header drawn at the top of a screen clear of the window controls iPadOS 26
    /// puts in a resized window's top leading corner, where a touch would reach them
    /// instead of the header. A window that fills the screen has no such controls and stays put,
    /// though on an upright iPad it reports the same corner as a resized one.
    @ViewBuilder
    func avoidingWindowControls() -> some View {
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            modifier(WindowControlsAvoidance())
        } else {
            self
        }
    }

    /// Moves a column that starts in a screen's top leading corner down below the window
    /// controls of a resized window, for content that would wrap or overflow if narrowed beside
    /// them. Apply it to a view whose top leading corner stays put, such as a whole column.
    @ViewBuilder
    func belowWindowControls() -> some View {
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            modifier(WindowControlsClearanceBelow())
        } else {
            self
        }
    }
}

extension View {
    /// Tells how far the window controls of a resized window reach down from this view's top leading
    /// corner, 0 without them. For content that lays itself out in absolute places.
    @ViewBuilder
    func reportingWindowControlsHeight(_ action: @escaping (CGFloat) -> Void) -> some View {
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            modifier(WindowControlsHeightReader(action: action))
        } else {
            self
        }
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct WindowControlsHeightReader: ViewModifier {
    let action: (CGFloat) -> Void
    @Environment(\.windowFillsScreen) private var windowFillsScreen
    @State private var corner = CGSize.zero

    private var height: CGFloat {
        !windowFillsScreen && corner.width >= BorderedCorner.smallestControlsWidth ? corner.height : 0
    }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.containerCornerInsets.topLeading } action: { corner = $0 }
            .onChange(of: height, initial: true) { action(height) }
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct WindowControlsClearanceBelow: ViewModifier {
    @Environment(\.windowFillsScreen) private var windowFillsScreen
    @State private var corner = CGSize.zero

    private var clearance: CGFloat {
        !windowFillsScreen && corner.width >= BorderedCorner.smallestControlsWidth ? corner.height : 0
    }

    func body(content: Content) -> some View {
        content
            .padding(.top, clearance)
            // Measured outside the padding, whose corner does not move with it.
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.containerCornerInsets.topLeading
            } action: { size in
                corner = size
            }
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct WindowControlsAvoidance: ViewModifier {
    /// The controls take touches past the corner the system reports for them.
    private static let touchMargin: CGFloat = 8

    @Environment(\.windowFillsScreen) private var windowFillsScreen
    @State private var corner = BorderedCorner()

    func body(content: Content) -> some View {
        content
            .padding(.leading, !windowFillsScreen && corner.bordersControls ? Self.touchMargin : 0)
            .containerCornerOffset(windowFillsScreen ? [] : .leading, sizeToFit: true)
            .onGeometryChange(for: BorderedCorner.self) { proxy in
                BorderedCorner(width: proxy.containerCornerInsets.topLeading.width,
                               leading: proxy.frame(in: .global).minX)
            } action: { measured in
                corner = measured
            }
    }
}

/// The part of the window's top leading corner a view reaches into, and where the view starts in
/// its window. A header beside the rail starts past most of the controls and reaches into only
/// their last few points, so the controls are told from a rounded corner by where the reported
/// corner ends in the window, not by how much of it the view covers.
nonisolated struct BorderedCorner: Equatable, Sendable {
    /// A window without controls reports its rounded corner, a few points wide, unless it stands
    /// upright; only the controls reach this.
    static let smallestControlsWidth: CGFloat = 20

    var width: CGFloat = 0
    var leading: CGFloat = 0

    var bordersControls: Bool {
        width > 0 && leading + width >= Self.smallestControlsWidth
    }
}
