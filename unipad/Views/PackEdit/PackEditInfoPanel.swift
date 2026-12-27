import SwiftUI

struct PackEditInfoPanel: View {
    let vm: PackEditViewModel

    @FocusState private var focus: InfoField?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    PackEditTitle(title: String(localized: "pack_edit_tab_info"))
                    field(.title, String(localized: "title"))
                    field(.producer, String(localized: "producerName"))
                    field(.website, String(localized: "website"))
                    VStack(spacing: 0) {
                        fact("square.grid.3x3", String(localized: "MPP_padSize"), "\(vm.grid.rows) × \(vm.grid.columns)")
                        fact("link", String(localized: "MPP_chain"), "\(vm.grid.chains)")
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            // The panel is cut to what the keyboard leaves; the field typed in stays in view.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in show(focus, proxy) }
            .onChange(of: focus) { _, field in show(field, proxy) }
        }
    }

    private func show(_ field: InfoField?, _ proxy: ScrollViewProxy) {
        guard let field else { return }
        withAnimation { proxy.scrollTo(field, anchor: .bottom) }
    }

    private func field(_ field: InfoField, _ label: String) -> some View {
        PackEditInfoField(vm: vm, field: field, label: label, focus: $focus)
            .id(field)
    }

    private func fact(_ icon: String, _ name: String, _ value: String) -> some View {
        PackEditValueRow(icon: icon, name: name, value: value)
            .frame(minHeight: 34)
            .accessibilityElement(children: .combine)
    }
}

/// One line of text with its name, and what is wrong with it, above.
private struct PackEditInfoField: View {
    let vm: PackEditViewModel
    let field: InfoField
    let label: String
    var focus: FocusState<InfoField?>.Binding

    /// What is being typed may end in a space the file will not keep; an undo shows through as soon as
    /// the values differ.
    @State private var typed = ""

    private var value: String { vm.draft?.info[field] ?? "" }
    private var isFocused: Bool { focus.wrappedValue == field }
    private var isWrong: Bool { !vm.accepts(field) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // What is wrong stands above the field, where neither the keyboard nor the bottom row covers it.
            HStack(spacing: 8) {
                Text(label).foregroundStyle(AppColors.textPrimary)
                if isWrong {
                    Text(String(localized: field == .website ? "pack_edit_website_bad" : "pack_edit_value_missing"))
                        .foregroundStyle(AppColors.red)
                        .accessibilityIdentifier("editInfoError")
                }
            }
            .font(.caption)
            TextField("", text: Binding(
                get: { InfoDocument.clean(typed) == value ? typed : value },
                set: { new in
                    typed = new
                    vm.setInfo(field, new)
                }
            ))
            .focused(focus, equals: field)
            .font(.subheadline)
            .foregroundStyle(AppColors.white)
            .tint(AppColors.logoCyan)
            .submitLabel(.done)
            .keyboardType(field == .website ? .URL : .default)
            .textInputAutocapitalization(field == .website ? .never : nil)
            .autocorrectionDisabled()
            .padding(.horizontal, 12)
            .frame(minHeight: PackEditLayout.touch)
            .background(AppColors.darkSurfaceHigh, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if isWrong || isFocused {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(isWrong ? AppColors.red : AppColors.white, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { focus.wrappedValue = field }
            .accessibilityLabel(Text(label))
            .accessibilityIdentifier("editInfo.\(field.rawValue)")
        }
    }
}
