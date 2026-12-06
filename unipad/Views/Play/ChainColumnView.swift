import SwiftUI

struct ChainBarView: View {
    let axis: Axis
    let chainIndices: [Int]
    let chainColors: [Color]
    let chainItems: [ChannelManager.Item?]
    let visibleChainIndices: Set<Int>
    let cellSize: CGFloat
    let selectedChain: Int
    let theme: ThemeResourcesProtocol
    var inputResetVersion: Int = 0
    var soundPreparation: (state: SoundPreparation, chainCount: Int)? = nil
    let onChainTap: (Int) -> Void

    var body: some View {
        let buttons = ForEach(chainIndices, id: \.self) { index in
            if visibleChainIndices.contains(index) {
                ChainButtonView(
                    color: index < chainColors.count ? chainColors[index] : .clear,
                    chainItem: index < chainItems.count ? chainItems[index] : nil,
                    theme: theme,
                    inputResetVersion: inputResetVersion,
                    isChain: index >= PlayViewModel.chainIndexOffset,
                    // Circles 0-7 are function keys, not chains; tapping one in Pro Light Mode used
                    // to select chain 1 (Android attaches no listener to them).
                    onTap: { if index >= PlayViewModel.chainIndexOffset { onChainTap(index - PlayViewModel.chainIndexOffset) } }
                )
                .frame(width: cellSize, height: cellSize)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier(index < PlayViewModel.chainIndexOffset
                    ? "playFunction.\(index + 1)" : "playChain.\(index - PlayViewModel.chainIndexOffset + 1)")
                .accessibilityLabel(Text(chainLabel(index)))
                // Selection follows the model when chain colors refresh the view.
                .accessibilityAddTraits(index >= PlayViewModel.chainIndexOffset
                    && index == selectedChain + PlayViewModel.chainIndexOffset ? .isSelected : [])
                .accessibilityAddTraits(index >= PlayViewModel.chainIndexOffset ? .isButton : [])
                // Function lights are not actionable chain buttons. Keep their identifiers
                // available for layout checks without announcing a button action.
                .accessibilityRemoveTraits(index < PlayViewModel.chainIndexOffset ? .isButton : [])
            } else {
                Color.clear
                    .frame(width: cellSize, height: cellSize)
            }
        }

        switch axis {
        case .vertical:
            VStack(spacing: 0) { buttons }
                .frame(width: cellSize, height: cellSize * CGFloat(chainIndices.count))
        case .horizontal:
            HStack(spacing: 0) { buttons }
                .frame(width: cellSize * CGFloat(chainIndices.count), height: cellSize)
        }
    }
    private func chainLabel(_ index: Int) -> String {
        guard index >= PlayViewModel.chainIndexOffset, let soundPreparation,
              index - PlayViewModel.chainIndexOffset < soundPreparation.chainCount else {
            return "\(index < PlayViewModel.chainIndexOffset ? index + 1 : index - PlayViewModel.chainIndexOffset + 1)"
        }
        let chain = index - PlayViewModel.chainIndexOffset
        return String(localized: "sound_preparation_chain \(chain + 1) \(soundPreparation.state.percent(chain: chain))")
    }

}

private struct ChainButtonView: View {
    let color: Color
    let chainItem: ChannelManager.Item?
    let theme: ThemeResourcesProtocol
    let inputResetVersion: Int
    let isChain: Bool
    let onTap: () -> Void

    var body: some View {
        if isChain {
            content.accessibilityAction { onTap() }
        } else {
            content
        }
    }

    private var content: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            ZStack {
                // Background (btn image in chainLed mode)
                if theme.isChainLed, let btn = theme.btn {
                    Image(platformImage: btn)
                        .resizable()
                        .frame(width: size - 2, height: size - 2)
                }

                // LED color overlay (chainLed mode only)
                if theme.isChainLed, color != .clear {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(color)
                        .frame(width: size - 2, height: size - 2)
                }

                // Phantom overlay (chainled image)
                if theme.isChainLed, let chainled = theme.chainled {
                    Image(platformImage: chainled)
                        .resizable()
                        .frame(width: size - 2, height: size - 2)
                } else if !theme.isChainLed, let chainImage = chainImageForDrawableMode() {
                    Image(platformImage: chainImage)
                        .resizable()
                        .frame(width: size - 2, height: size - 2)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .overlay {
                if isChain {
                    MultiTouchView(
                        gridOrigin: .zero,
                        cellWidth: geometry.size.width,
                        cellHeight: geometry.size.height,
                        rows: 1,
                        columns: 1,
                        inputResetVersion: inputResetVersion,
                        onPadTouch: { _, _, isDown, _ in if isDown { onTap() } }
                    )
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func chainImageForDrawableMode() -> PlatformImage? {
        guard let item = chainItem else { return theme.chain }
        switch item.channel {
        case .guide:
            return theme.chainGuide ?? theme.chain
        case .chain:
            return theme.chainSelected ?? theme.chain
        default:
            return theme.chain
        }
    }
}
