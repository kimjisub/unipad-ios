import SwiftUI

struct SearchBar: View {
    @Binding var text: String
    var placeholder: String = "Search"
    var isFocused: FocusState<Bool>.Binding?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(AppColors.textSecondary)
                .font(.system(size: 16))

            if let isFocused {
                field.focused(isFocused)
            } else {
                field
            }

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AppColors.textSecondary)
                        .font(.system(size: 14))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppColors.darkSurfaceHigh)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var field: some View {
        TextField(placeholder, text: $text)
            .foregroundStyle(AppColors.textPrimary)
            .font(.subheadline)
    }
}
