#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import unipad

/// While the store is shown a running download is drawn in its row and not in the panel: the panel
/// looks the same however far the download is, and differs from before it only inside the dimmed
/// button. Drawn at a wide phone, the smallest phone, a near-square cover screen and the narrow window
/// that puts the panel under the list. `StoreDownloadsProgressTests` covers the rail.
@MainActor
struct StoreProgressPlaceTests {
    struct Screen: CustomTestStringConvertible {
        let name: String
        let size: CGSize
        var testDescription: String { name }
    }

    nonisolated static let screens = [
        Screen(name: "phone", size: CGSize(width: 750, height: 381)),
        Screen(name: "small-phone", size: CGSize(width: 667, height: 375)),
        Screen(name: "cover", size: CGSize(width: 640, height: 580)),
        Screen(name: "narrow", size: CGSize(width: 375, height: 700)),
    ]

    private enum State: String, CaseIterable {
        case idle, receiving, received, decoding, unknown

        @MainActor var item: StoreViewModel.StoreItem {
            var item = StoreViewModel.StoreItem(id: "a", title: "Downloading Pack", producerName: "Tests",
                                                fileSize: 32_505_856, downloadCount: 1234, isLED: true,
                                                isAutoPlay: true, downloaded: false, isToggle: true)
            guard self != .idle else { return item }
            item.downloading = true
            switch self {
            case .receiving: (item.receivedBytes, item.totalBytes) = (10, 100)
            case .received: (item.receivedBytes, item.totalBytes) = (90, 100)
            case .decoding: (item.installing, item.decodedSounds, item.soundsToDecode) = (true, 150, 227)
            case .idle, .unknown: break
            }
            return item
        }
    }

    /// One picture of the store tab, as RGBA bytes.
    private struct Picture {
        static let scale: CGFloat = 2
        let image: UIImage
        private let bytes: [UInt8]
        private let width: Int

        init(_ image: UIImage) throws {
            let source = try #require(image.cgImage)
            var bytes = [UInt8](repeating: 0, count: source.width * source.height * 4)
            let context = try #require(CGContext(data: &bytes, width: source.width, height: source.height,
                                                 bitsPerComponent: 8, bytesPerRow: source.width * 4,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
            self.image = image
            self.bytes = bytes
            width = source.width
        }

        /// The part of `area` that looks different in `other`, in points, or nil when none does.
        func difference(from other: Picture, in area: CGRect) -> CGRect? {
            var found = CGRect.null
            for y in Int(area.minY * Self.scale)..<Int(area.maxY * Self.scale) {
                for x in Int(area.minX * Self.scale)..<Int(area.maxX * Self.scale) {
                    let at = (y * width + x) * 4
                    guard (0..<3).contains(where: { abs(Int(bytes[at + $0]) - Int(other.bytes[at + $0])) > 2 }) else { continue }
                    found = found.union(CGRect(x: CGFloat(x) / Self.scale, y: CGFloat(y) / Self.scale,
                                               width: 1 / Self.scale, height: 1 / Self.scale))
                }
            }
            return found.isNull ? nil : found
        }
    }

    private func picture(of state: State, on screen: Screen, largeText: Bool) async throws -> Picture {
        let vm = StoreViewModel()
        vm.storeItems = [state.item] + (1...12).map {
            .init(id: "\($0)", title: "Pack \($0)", producerName: "Tests", downloadCount: 0,
                  isLED: true, isAutoPlay: false, downloaded: false)
        }
        let layout = MainLayout(width: screen.size.width)
        let root = StoreTabView(vm: vm, layout: layout, bottomInset: 0, scrollToTop: 0,
                                onPlay: { _ in }, onShowInLibrary: { _ in }, onImport: {})
            .frame(width: screen.size.width, height: screen.size.height)
            .background(AppColors.background1)
            .dynamicTypeSize(largeText ? TextSizeCap.largest : .large)
            .environment(\.colorScheme, .dark)
            .ignoresSafeArea()
        let window = try UIWindow.showing(root, frame: CGRect(origin: .zero, size: screen.size))
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        let format = UIGraphicsImageRendererFormat()
        format.scale = Picture.scale
        let image = UIGraphicsImageRenderer(size: screen.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        if let data = image.pngData() {
            Attachment.record(data, named: "\(screen.name)\(largeText ? "-large-text" : "")-\(state.rawValue).png")
        }
        return try Picture(image)
    }

    @Test(arguments: screens, [false, true])
    func aRunningDownloadIsDrawnOnlyInItsRow(screen: Screen, largeText: Bool) async throws {
        let layout = MainLayout(width: screen.size.width)
        // In the narrow window everything under the row, the panel included.
        let panel = layout.isNarrow
            ? CGRect(x: 0, y: 90, width: screen.size.width, height: screen.size.height - 90)
            : CGRect(x: screen.size.width - layout.padding - layout.panelWidth, y: 0,
                     width: layout.panelWidth, height: screen.size.height)
        let list = layout.isNarrow
            ? CGRect(x: 0, y: 0, width: screen.size.width, height: 90)
            : CGRect(x: 0, y: 0, width: panel.minX, height: 90)

        let idle = try await picture(of: .idle, on: screen, largeText: largeText)
        let receiving = try await picture(of: .receiving, on: screen, largeText: largeText)
        let button = try #require(receiving.difference(from: idle, in: panel), "the button is not dimmed")
        // Its soft edge may reach half a point further on each side.
        #expect(button.width <= MainLayout.playButtonSize + 1 && button.height <= MainLayout.playButtonSize + 1,
                "more than the button changed in the panel: \(button)")
        #expect(button.width >= MainLayout.playButtonSize - 2 && button.height >= MainLayout.playButtonSize - 2,
                "the button is not the whole round button any more: \(button)")

        var previous = receiving
        for state in [State.received, .decoding, .unknown] {
            let next = try await picture(of: state, on: screen, largeText: largeText)
            #expect(next.difference(from: receiving, in: panel) == nil, "the panel shows \(state)")
            #expect(next.difference(from: previous, in: list) != nil, "the row does not show \(state)")
            previous = next
        }
    }
}
#endif
