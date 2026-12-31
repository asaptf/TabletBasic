import SwiftUI

/// The cyan line at the bottom: function keys you can tap, messages, and the cursor position.
struct StatusBarView: View {
    @ObservedObject var viewModel: IDEViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isError: Bool { viewModel.canJumpToError }

    var body: some View {
        HStack(spacing: 10) {
            if viewModel.statusMessage.isEmpty || viewModel.statusMessage == "Ready" {
                functionKeys
                Spacer(minLength: 0)
            } else {
                message
            }

            if viewModel.isRunning {
                Text("Running").fixedSize()
            }
            Text("\(viewModel.cursorLine):\(viewModel.cursorColumn)")
                .fixedSize()
                .accessibilityLabel("Line \(viewModel.cursorLine), column \(viewModel.cursorColumn)")
                .accessibilityIdentifier("cursorPosition")
        }
        .font(QBTheme.monoSmall)
        .foregroundStyle(QBTheme.statusText)
        .padding(.horizontal, 8)
        .frame(minHeight: 30)
        .background(QBTheme.statusBackground)
    }

    private var functionKeys: some View {
        HStack(spacing: 2) {
            key("F1=Help", .help)
            key("F5=Run", viewModel.isPaused ? .continueRun : .run)
            if !LayoutMetrics.isCompact(horizontalSizeClass) {
                key("F6=Output", .toggleOutput)
                key("F8=Step", .step)
                key("F9=Breakpoint", .toggleBreakpoint)
            }
        }
    }

    private func key(_ title: String, _ action: IDEAction) -> some View {
        Button("<\(title)>") { viewModel.handleShortcut(action) }
            .buttonStyle(StatusKeyStyle())
    }

    @ViewBuilder
    private var message: some View {
        if isError {
            Button { viewModel.jumpToError() } label: { messageText }
                .buttonStyle(.plain)
                .accessibilityHint("Goes to the line with the error")
                .accessibilityIdentifier("statusMessage")
        } else {
            messageText.accessibilityIdentifier("statusMessage")
        }
    }

    private var messageText: some View {
        Text(viewModel.statusMessage)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .multilineTextAlignment(.leading)
            .foregroundStyle(isError ? .white : QBTheme.statusText)
            .padding(.horizontal, isError ? 6 : 0)
            .padding(.vertical, 3)
            .background(isError ? QBTheme.errorBackground : .clear)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StatusKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fixedSize()
            .foregroundStyle(configuration.isPressed ? QBTheme.menuBarActiveText : QBTheme.statusText)
            .padding(.horizontal, 3)
            .frame(minHeight: 30)
            .background(configuration.isPressed ? QBTheme.menuBarActiveBackground : .clear)
            .contentShape(Rectangle())
    }
}
