import SwiftUI

/// The 16-color VGA look of QuickBASIC: gray bars, a blue page and a cyan status line.
enum QBTheme {
    // The blue page: editor, output and full-screen views
    static let background = Color(red: 0, green: 0, blue: 170 / 255)
    static let editorBackground = background
    static let immediateBackground = Color(red: 0, green: 0, blue: 128 / 255)
    static let selectionHighlight = Color(red: 0, green: 0, blue: 0.45)
    static let menuText = Color.white
    static let editorText = Color.white
    static let lineNumberText = Color(red: 0.7, green: 0.85, blue: 1.0)
    static let statusSecondaryText = lineNumberText

    // Gray bars and drop-down menus
    static let barBackground = Color(red: 0.72, green: 0.72, blue: 0.72)
    static let barText = Color.black
    static let menuBarActiveBackground = Color.black
    static let menuBarActiveText = Color.white
    static let dosMenuBackground = barBackground
    static let dosMenuText = Color.black
    static let dosMenuHighlightBackground = Color.black
    static let dosMenuHighlightText = Color.white
    static let dosMenuBorder = Color.black
    static let dosMenuDisabledText = Color(red: 0.36, green: 0.36, blue: 0.36)

    // Status line
    static let statusBackground = Color(red: 0, green: 170 / 255, blue: 170 / 255)
    static let statusText = Color.black

    // Dialogs
    static let dialogBackground = Color(red: 0.86, green: 0.86, blue: 0.86)
    static let dialogText = Color.black
    static let dialogBorder = Color.black

    // Signals
    static let yellow = Color(red: 1, green: 1, blue: 85 / 255)
    static let green = Color(red: 85 / 255, green: 1, blue: 85 / 255)
    static let errorBackground = Color(red: 170 / 255, green: 0, blue: 0)
    /// For an answer that is not right yet, which is not an error.
    static let retryBackground = Color(red: 1, green: 0.72, blue: 0.3)
    static let successBackground = Color(red: 0, green: 0.42, blue: 0)

    static let monoFont = Font.system(size: 15, weight: .regular, design: .monospaced)
    static let monoSmall = Font.system(size: 13, weight: .regular, design: .monospaced)
    static let monoMenu = Font.system(size: 14, weight: .regular, design: .monospaced)
    static let monoTitle = Font.system(size: 15, weight: .semibold, design: .monospaced)
    static let dialogFont = Font.system(size: 14, weight: .regular, design: .monospaced)
}

/// A flat button with the hard shadow of DOS dialogs. It sinks into the shadow when pressed.
struct DOSButtonStyle: ButtonStyle {
    enum Kind {
        case standard, primary, go, stop
    }

    var kind: Kind = .standard
    var expands = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(foreground)
            .padding(.horizontal, 12)
            .frame(maxWidth: expands ? .infinity : nil, minHeight: 36)
            .background(background)
            .overlay(Rectangle().strokeBorder(.black.opacity(0.75), lineWidth: 1))
            .offset(x: configuration.isPressed ? 2 : 0, y: configuration.isPressed ? 2 : 0)
            .background(Color.black.opacity(configuration.isPressed ? 0 : 0.75).offset(x: 3, y: 3))
            .padding(.trailing, 3)
            .padding(.bottom, 3)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
    }

    private var foreground: Color {
        switch kind {
        case .standard, .primary: .black
        case .go, .stop: .white
        }
    }

    private var background: Color {
        switch kind {
        case .standard: QBTheme.barBackground
        case .primary: QBTheme.yellow
        case .go: QBTheme.successBackground
        case .stop: QBTheme.errorBackground
        }
    }
}
