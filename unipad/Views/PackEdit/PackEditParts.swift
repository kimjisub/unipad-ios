import SwiftUI

/// Dims while pressed, and more while it cannot be pressed.
struct PackEditButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.6 : 1)
    }
}

struct PackEditTitle: View {
    let title: String
    var under: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.headline)
                .foregroundStyle(AppColors.white)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("editTitle")
            if let under {
                Text(under)
                    .font(.caption)
                    .foregroundStyle(AppColors.textPrimary)
                    .accessibilityIdentifier("editSubtitle")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An icon with a full touch area and its name for a screen reader.
struct PackEditIconButton: View {
    let icon: String
    let label: String
    let id: String
    var tint = AppColors.textPrimary
    var size: CGFloat = 19
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size))
                .foregroundStyle(tint)
                .frame(width: PackEditLayout.touch, height: PackEditLayout.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(PackEditButtonStyle())
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(id)
    }
}

/// A name on the left with its value on the right.
struct PackEditValueRow: View {
    let icon: String
    let name: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(name)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value)
                .foregroundStyle(AppColors.white)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .foregroundStyle(AppColors.textPrimary)
        .contentShape(Rectangle())
    }
}

extension View {
    /// The cyan bar of the one chosen row, as on the home screen's list.
    func packEditChosenBar(_ isChosen: Bool) -> some View {
        overlay(alignment: .leading) {
            if isChosen {
                GeometryReader { geometry in
                    Capsule().fill(AppColors.logoCyan)
                        .frame(width: 3, height: geometry.size.height * 0.6)
                        .frame(maxHeight: .infinity)
                }
                .allowsHitTesting(false)
            }
        }
    }

    /// Asks for a whole number in `range`; `other` is a choice beside a number, taken at once.
    func packEditNumberAlert(
        _ title: String, isPresented: Binding<Bool>, initial: Int, range: ClosedRange<Int>,
        other: (label: String, action: () -> Void)? = nil, onChoose: @escaping (Int) -> Void
    ) -> some View {
        modifier(PackEditNumberAlert(title: title, isPresented: isPresented, initial: initial, range: range, other: other, onChoose: onChoose))
    }
}

private struct PackEditNumberAlert: ViewModifier {
    let title: String
    @Binding var isPresented: Bool
    let initial: Int
    let range: ClosedRange<Int>
    let other: (label: String, action: () -> Void)?
    let onChoose: (Int) -> Void

    @State private var text = ""

    /// On iPad the number pad is a popover from the field, over the alert's own buttons, so the docked keyboard is used.
    private static var keyboard: UIKeyboardType {
        UIDevice.current.userInterfaceIdiom == .pad ? .numbersAndPunctuation : .numberPad
    }

    private var number: Int? {
        let digits = text.compactMap(\.wholeNumberValue)
        guard !text.isEmpty, digits.count == text.count, digits.count <= 7 else { return nil }
        let number = digits.reduce(0) { $0 * 10 + $1 }
        return range.contains(number) ? number : nil
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, isPresented in
                if isPresented { text = String(min(max(initial, range.lowerBound), range.upperBound)) }
            }
            .alert(title, isPresented: $isPresented) {
                TextField(title, text: $text)
                    .keyboardType(Self.keyboard)
                    .accessibilityIdentifier("editNumber")
                Button(String(localized: "apply")) { if let number { onChoose(number) } }
                    .disabled(number == nil)
                if let other { Button(other.label, action: other.action) }
                Button(String(localized: "cancel"), role: .cancel) {}
            }
    }
}
