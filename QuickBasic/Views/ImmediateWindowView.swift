import SwiftUI

struct ImmediateWindowView: View {
    @Binding var text: String
    let onExecute: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            Text(">")
                .font(QBTheme.monoFont)
                .foregroundStyle(QBTheme.editorText)
                .padding(.horizontal, 6)

            TextField(
                "",
                text: $text,
                prompt: Text("Type a command, for example ? 2 + 2").foregroundColor(QBTheme.lineNumberText.opacity(0.7))
            )
                .font(QBTheme.monoFont)
                .foregroundStyle(QBTheme.editorText)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($focused)
                .submitLabel(.go)
                .accessibilityLabel("Immediate command")
                .accessibilityIdentifier("immediateInput")
                .onSubmit(onExecute)
        }
        .frame(height: 36)
        .background(QBTheme.immediateBackground)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(QBTheme.menuText.opacity(0.35))
                .frame(height: 1)
        }
    }
}
