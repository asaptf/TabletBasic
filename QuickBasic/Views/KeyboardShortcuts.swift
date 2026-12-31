import SwiftUI

private enum FunctionKey {
    static let f1 = "\u{F704}"
    static let f5 = "\u{F708}"
    static let f6 = "\u{F709}"
    static let f8 = "\u{F70B}"
    static let f9 = "\u{F70C}"
}

struct KeyboardShortcutsModifier: ViewModifier {
    @ObservedObject var viewModel: IDEViewModel

    func body(content: Content) -> some View {
        content
            .onKeyPress(phases: .down) { press in
                // The editor has its own key commands, and everything else is typing.
                guard !viewModel.isEditingSource else { return .ignored }
                // Forward printable keys to INKEY$ while a program is running
                if viewModel.isRunning, !viewModel.showInputPrompt,
                   press.modifiers.isDisjoint(with: [.command, .control]) {
                    let arrows: [KeyEquivalent: String] = [
                        .leftArrow: ProgramKey.left, .rightArrow: ProgramKey.right,
                        .upArrow: ProgramKey.up, .downArrow: ProgramKey.down
                    ]
                    if let key = arrows[press.key] ?? (press.key == .return ? "\r" : nil) {
                        viewModel.injectKey(key)
                        return .handled
                    }
                    let chars = press.characters
                    if !chars.isEmpty && chars.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 127 }) {
                        viewModel.injectKey(chars)
                        return .handled
                    }
                }
                switch press.characters {
                case FunctionKey.f1:
                    viewModel.handleShortcut(.help)
                    return .handled
                case FunctionKey.f5:
                    if viewModel.isPaused {
                        viewModel.handleShortcut(.continueRun)
                    } else {
                        viewModel.handleShortcut(.run)
                    }
                    return .handled
                case FunctionKey.f6:
                    viewModel.handleShortcut(.toggleOutput)
                    return .handled
                case FunctionKey.f8:
                    viewModel.handleShortcut(.step)
                    return .handled
                case FunctionKey.f9:
                    viewModel.handleShortcut(.toggleBreakpoint)
                    return .handled
                default:
                    break
                }
                if press.modifiers.contains(.command) || press.modifiers.contains(.control) {
                    if press.characters.lowercased() == "f" {
                        viewModel.handleShortcut(.find)
                        return .handled
                    }
                    if press.characters.lowercased() == "g" {
                        viewModel.handleShortcut(.findNext)
                        return .handled
                    }
                    if press.characters.lowercased() == "." || press.characters == "c" && press.modifiers.contains(.control) {
                        // Ctrl+C / Cmd+. style stop
                        if viewModel.isRunning {
                            viewModel.handleShortcut(.stop)
                            return .handled
                        }
                    }
                }
                return .ignored
            }
            .onKeyPress(.return, phases: .down) { _ in
                guard viewModel.showWelcome else { return .ignored }
                viewModel.handleShortcut(.dismissWelcomeToGuide)
                return .handled
            }
            .onKeyPress(.escape, phases: .down) { _ in
                if viewModel.showWelcome {
                    viewModel.handleShortcut(.dismissWelcome)
                } else if viewModel.showFindDialog || viewModel.showGoToLineDialog {
                    viewModel.showFindDialog = false
                    viewModel.showGoToLineDialog = false
                } else if viewModel.isRunning {
                    viewModel.handleShortcut(.stop)
                } else if viewModel.showRunOutput {
                    viewModel.handleShortcut(.returnToEditor)
                } else {
                    return .ignored
                }
                return .handled
            }
    }
}

extension View {
    func qbKeyboardShortcuts(viewModel: IDEViewModel) -> some View {
        modifier(KeyboardShortcutsModifier(viewModel: viewModel))
    }
}