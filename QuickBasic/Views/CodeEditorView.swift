import SwiftUI
import UIKit

enum SourceCursor {
    static func position(in text: String, location: Int) -> (line: Int, column: Int) {
        let nsText = text as NSString
        let safeLocation = min(max(0, location), nsText.length)
        guard safeLocation > 0 else { return (1, 1) }

        var line = 1
        for index in 0..<safeLocation where nsText.character(at: index) == unichar(0x000A) {
            line += 1
        }

        let lineStart = nsText.lineRange(for: NSRange(location: safeLocation, length: 0)).location
        let column = safeLocation - lineStart + 1
        return (line, column)
    }
}

enum EditorTypography {
    static func lineHeight(for font: UIFont) -> CGFloat {
        ceil(font.lineHeight)
    }
}

/// Typing help that follows QuickBASIC habits.
enum EditorAssist {
    /// The spaces a new line starts with, copied from the line that was split.
    static func indentation(in text: NSString, at location: Int) -> String {
        let line = text.lineRange(for: NSRange(location: min(location, text.length), length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: location - line.location))
        return String(before.prefix { $0 == " " || $0 == "\t" })
    }
}

struct CodeEditorView: View {
    @ObservedObject var viewModel: IDEViewModel
    @AppStorage(EditorFontSize.storageKey) private var fontSize = EditorFontSize.automatic
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        BasicTextEditor(
            text: $viewModel.sourceCode,
            command: $viewModel.editorCommand,
            fontSize: EditorFontSize.resolved(fontSize, compact: LayoutMetrics.isCompact(horizontalSizeClass)),
            isEditable: !viewModel.isRunning,
            marks: LineMarks(
                breakpoints: viewModel.breakpoints,
                errorLine: viewModel.lastErrorLine,
                pausedLine: viewModel.pausedLine
            ),
            onSelectionChange: { line, column in
                if viewModel.cursorLine != line { viewModel.cursorLine = line }
                if viewModel.cursorColumn != column { viewModel.cursorColumn = column }
            },
            onEditingChange: { viewModel.isEditingSource = $0 },
            onToggleBreakpoint: { viewModel.toggleBreakpoint(at: $0) },
            onAction: { viewModel.handleShortcut($0) }
        )
        .background(QBTheme.editorBackground)
    }
}

enum EditorFontSize {
    static let storageKey = "tabletbasic.editorFontSize"
    /// Picks a size that suits the window.
    static let automatic = 0.0
    private static let range = 10.0...28.0

    static func resolved(_ stored: Double, compact: Bool) -> Double {
        stored == automatic ? (compact ? 14 : 16) : min(max(stored, range.lowerBound), range.upperBound)
    }

    static func change(by step: Double, compact: Bool, defaults: UserDefaults = .standard) {
        let current = resolved(defaults.double(forKey: storageKey), compact: compact)
        defaults.set(min(max(current + step, range.lowerBound), range.upperBound), forKey: storageKey)
    }
}

/// Lines the gutter points out.
struct LineMarks: Equatable {
    var breakpoints: Set<Int> = []
    var errorLine: Int?
    var pausedLine: Int?
}

private struct BasicTextEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var command: EditorCommand
    let fontSize: Double
    let isEditable: Bool
    let marks: LineMarks
    let onSelectionChange: (Int, Int) -> Void
    let onEditingChange: (Bool) -> Void
    let onToggleBreakpoint: (Int) -> Void
    let onAction: (IDEAction) -> Void

    var font: UIFont { .monospacedSystemFont(ofSize: fontSize, weight: .regular) }
    var lineHeight: CGFloat { EditorTypography.lineHeight(for: font) }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> EditorContainerView {
        let view = EditorContainerView()
        view.textView.delegate = context.coordinator
        view.textView.onAction = { [coordinator = context.coordinator] in coordinator.parent.onAction($0) }
        view.gutter.onTapLine = { [coordinator = context.coordinator] in coordinator.parent.onToggleBreakpoint($0) }
        context.coordinator.view = view
        context.coordinator.show(text, selection: NSRange(location: 0, length: 0))
        return view
    }

    func updateUIView(_ view: EditorContainerView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        let textView = view.textView

        if textView.isEditable != isEditable { textView.isEditable = isEditable }
        view.gutter.marks = marks

        if textView.text != text || coordinator.shownFontSize != fontSize {
            let selection = text.isEmpty ? NSRange(location: 0, length: 0) : textView.selectedRange
            coordinator.show(text, selection: selection)
        }

        if command != .idle {
            coordinator.perform(command)
            DispatchQueue.main.async { command = .idle }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: BasicTextEditor
        weak var view: EditorContainerView?
        private(set) var shownFontSize = 0.0
        /// The line being typed. Its keywords turn to capitals when the cursor leaves it.
        private var editedLine: Int?
        private var isRestyling = false

        init(parent: BasicTextEditor) {
            self.parent = parent
        }

        func show(_ text: String, selection: NSRange) {
            editedLine = nil
            restyle(text, selection: selection)
            reportSelection()
        }

        private func restyle(_ text: String, selection: NSRange) {
            guard let view else { return }
            isRestyling = true
            defer { isRestyling = false }
            let textView = view.textView
            let styled = BasicSyntaxHighlighter.attributedString(
                from: text,
                font: parent.font,
                lineHeight: parent.lineHeight
            )
            let offset = textView.contentOffset
            textView.attributedText = styled
            textView.typingAttributes = BasicSyntaxHighlighter.baseAttributes(
                font: parent.font,
                lineHeight: parent.lineHeight
            )
            shownFontSize = parent.fontSize
            textView.example.font = parent.font
            textView.example.isHidden = !text.isEmpty

            let length = (text as NSString).length
            let location = min(selection.location, length)
            textView.selectedRange = NSRange(location: location, length: min(selection.length, length - location))
            textView.contentOffset = offset
            view.gutter.font = parent.font
            view.gutter.updateLines(of: text)
            view.setNeedsLayout()
        }

        func perform(_ command: EditorCommand) {
            guard let textView = view?.textView else { return }
            let current = textView.text ?? ""
            switch command {
            case .idle:
                return
            case .select(let range):
                let length = (current as NSString).length
                let location = min(range.location, length)
                textView.selectedRange = NSRange(location: location, length: min(range.length, length - location))
            case .goToLine(let line):
                textView.selectedRange = SourceFind.utf16Range(ofLine: line, in: current)
            }
            textView.scrollRangeToVisible(textView.selectedRange)
            reportSelection()
        }

        private func reportSelection() {
            guard let view else { return }
            let position = SourceCursor.position(
                in: view.textView.text ?? "",
                location: view.textView.selectedRange.location
            )
            view.gutter.activeLine = position.line
            parent.onSelectionChange(position.line, position.column)
        }

        // MARK: UITextViewDelegate

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == "\n" {
                let indentation = EditorAssist.indentation(in: textView.text as NSString, at: range.location)
                guard !indentation.isEmpty else { return true }
                textView.insertText("\n" + indentation)
                return false
            }
            if text == "\t" {
                textView.insertText("    ")
                return false
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            // Wait for the input method to finish composing before touching the text.
            guard textView.markedTextRange == nil else { return }
            var text = textView.text ?? ""
            let selection = textView.selectedRange
            let line = SourceCursor.position(in: text, location: selection.location).line
            if let finished = editedLine, finished != line {
                text = BasicSyntaxHighlighter.capitalizingKeywords(in: text, line: finished)
            }
            editedLine = line
            restyle(text, selection: selection)
            parent.text = text
            reportSelection()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isRestyling, textView.markedTextRange == nil else { return }
            reportSelection()
            let text = textView.text ?? ""
            let line = SourceCursor.position(in: text, location: textView.selectedRange.location).line
            // A change of text also moves the cursor; textViewDidChange handles that case.
            guard let finished = editedLine, finished != line, text == parent.text else { return }
            editedLine = nil
            capitalize(line: finished, of: text)
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            parent.onEditingChange(true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            parent.onEditingChange(false)
            guard let finished = editedLine else { return }
            editedLine = nil
            capitalize(line: finished, of: textView.text ?? "")
        }

        private func capitalize(line: Int, of text: String) {
            let capitalized = BasicSyntaxHighlighter.capitalizingKeywords(in: text, line: line)
            guard capitalized != text, let textView = view?.textView else { return }
            restyle(capitalized, selection: textView.selectedRange)
            parent.text = capitalized
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            view?.gutter.setNeedsDisplay()
        }
    }
}

/// The text view with its line numbers.
private final class EditorContainerView: UIView {
    let textView = CodeTextView()
    let gutter = LineNumberGutter()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(QBTheme.editorBackground)
        gutter.textView = textView
        addSubview(textView)
        addSubview(gutter)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = min(gutter.preferredWidth, bounds.width)
        gutter.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        textView.frame = CGRect(x: width, y: 0, width: bounds.width - width, height: bounds.height)
        gutter.setNeedsDisplay()
    }
}

/// Draws a number next to the first row of every line, also when long lines wrap.
private final class LineNumberGutter: UIView {
    weak var textView: UITextView?
    var onTapLine: ((Int) -> Void)?
    var font = UIFont.monospacedSystemFont(ofSize: 15, weight: .regular)
    var marks = LineMarks() { didSet { if marks != oldValue { setNeedsDisplay() } } }
    var activeLine = 1 { didSet { if activeLine != oldValue { setNeedsDisplay() } } }
    private var lineStarts = [0]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(QBTheme.editorBackground)
        contentMode = .redraw
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        isAccessibilityElement = true
        accessibilityLabel = "Line numbers"
        accessibilityHint = "Tap a number to set a breakpoint"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var preferredWidth: CGFloat {
        let digits = max(3, String(lineStarts.count).count)
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        return ceil(digitWidth * CGFloat(digits)) + 16
    }

    func updateLines(of text: String) {
        lineStarts = [0]
        for (offset, unit) in text.utf16.enumerated() where unit == 10 {
            lineStarts.append(offset + 1)
        }
        setNeedsDisplay()
    }

    /// The first row of a line, in this view's coordinates.
    private func rowFrame(ofLine line: Int) -> CGRect? {
        guard let textView, lineStarts.indices.contains(line - 1) else { return nil }
        let manager = textView.layoutManager
        let start = lineStarts[line - 1]
        let row: CGRect
        if start < textView.textStorage.length {
            row = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: start), effectiveRange: nil)
        } else if !manager.extraLineFragmentRect.isEmpty {
            row = manager.extraLineFragmentRect
        } else {
            row = CGRect(x: 0, y: 0, width: 0, height: EditorTypography.lineHeight(for: font))
        }
        let y = row.minY + textView.textContainerInset.top - textView.contentOffset.y
        return CGRect(x: 0, y: y, width: bounds.width, height: row.height)
    }

    override func draw(_ rect: CGRect) {
        for line in 1...lineStarts.count {
            guard let row = rowFrame(ofLine: line), row.maxY >= 0 else { continue }
            if row.minY > bounds.height { break }
            draw(line, in: row)
        }
        UIColor(QBTheme.menuText.opacity(0.25)).setFill()
        UIRectFill(CGRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height))
    }

    private func draw(_ line: Int, in row: CGRect) {
        var color = UIColor(line == activeLine ? QBTheme.menuText : QBTheme.lineNumberText)
        var fill: UIColor?
        if line == marks.pausedLine {
            (fill, color) = (UIColor(QBTheme.yellow), .black)
        } else if line == marks.errorLine {
            (fill, color) = (UIColor(QBTheme.errorBackground), .white)
        } else if line == activeLine {
            fill = UIColor(QBTheme.selectionHighlight)
        }
        if let fill {
            fill.setFill()
            UIRectFill(row)
        }
        if marks.breakpoints.contains(line) {
            UIColor(red: 1, green: 0.33, blue: 0.33, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: 2, y: row.midY - 3.5, width: 7, height: 7)).fill()
        }
        let label = "\(line)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = label.size(withAttributes: attributes)
        label.draw(at: CGPoint(x: bounds.width - size.width - 6, y: row.midY - size.height / 2), withAttributes: attributes)
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let y = gesture.location(in: self).y
        for line in lineStarts.indices.reversed() {
            if let row = rowFrame(ofLine: line + 1), row.minY <= y {
                onTapLine?(line + 1)
                return
            }
        }
    }
}

private final class CodeTextView: UITextView {
    var onAction: ((IDEAction) -> Void)?
    /// Shown while the editor is empty.
    let example = UILabel()

    init() {
        // The gutter needs the row positions that only the classic layout manager offers.
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)

        backgroundColor = UIColor(QBTheme.editorBackground)
        tintColor = UIColor(QBTheme.yellow)
        keyboardAppearance = .dark
        autocorrectionType = .no
        autocapitalizationType = .none
        spellCheckingType = .no
        smartDashesType = .no
        smartQuotesType = .no
        smartInsertDeleteType = .no
        textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        keyboardDismissMode = .interactive
        alwaysBounceVertical = true
        accessibilityIdentifier = "sourceEditor"

        example.text = "Type here, for example: PRINT \"Hello\""
        example.textColor = UIColor(QBTheme.lineNumberText.opacity(0.75))
        example.adjustsFontSizeToFitWidth = true
        example.isAccessibilityElement = false
        addSubview(example)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = textContainerInset
        example.frame = CGRect(
            x: inset.left + 4,
            y: inset.top,
            width: max(0, bounds.width - inset.left - inset.right - 4),
            height: EditorTypography.lineHeight(for: example.font)
        )
    }

    // MARK: Symbol keys above the iPhone keyboard

    private lazy var symbolKeys = SymbolKeyRow(
        onKey: { [weak self] in self?.insertText($0) },
        onDismiss: { [weak self] in self?.resignFirstResponder() }
    )

    override var inputAccessoryView: UIView? {
        get { traitCollection.horizontalSizeClass == .compact ? symbolKeys : nil }
        set {}
    }

    // MARK: Hardware keyboard

    private static let shortcuts: [(input: String, modifiers: UIKeyModifierFlags, action: IDEAction)] = [
        (UIKeyCommand.f1, [], .help),
        (UIKeyCommand.f5, [], .run),
        (UIKeyCommand.f6, [], .toggleOutput),
        (UIKeyCommand.f8, [], .step),
        (UIKeyCommand.f9, [], .toggleBreakpoint),
        ("r", .command, .run),
        (".", .command, .stop),
        ("n", .command, .newFile),
        ("o", .command, .openFile),
        ("s", .command, .saveFile),
        ("s", [.command, .shift], .saveAsFile),
        ("f", .command, .find),
        ("g", .command, .findNext),
        ("l", .command, .goToLine),
        ("z", .command, .undo),
        ("z", [.command, .shift], .redo)
    ]

    override var keyCommands: [UIKeyCommand]? {
        Self.shortcuts.map { shortcut in
            let command = UIKeyCommand(
                input: shortcut.input,
                modifierFlags: shortcut.modifiers,
                action: #selector(performShortcut)
            )
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    @objc private func performShortcut(_ command: UIKeyCommand) {
        let match = Self.shortcuts.first { $0.input == command.input && $0.modifiers == command.modifierFlags }
        if let match { onAction?(match.action) }
    }
}

/// Characters BASIC needs all the time and the iPhone keyboard hides on other pages.
private final class SymbolKeyRow: UIInputView {
    private static let symbols = ["\"", "=", "(", ")", "$", "%", ",", ";", ":", "+", "-", "*", "/", "<", ">", "'", "#", "^"]

    init(onKey: @escaping (String) -> Void, onDismiss: @escaping () -> Void) {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 46), inputViewStyle: .keyboard)
        allowsSelfSizing = false

        let keys = UIStackView(arrangedSubviews: Self.symbols.map { symbol in
            Self.key(title: symbol, label: nil) { onKey(symbol) }
        })
        keys.spacing = 6
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        let done = Self.key(title: "▼", label: "Hide keyboard", action: onDismiss)

        for view in [keys, scroll, done] { view.translatesAutoresizingMaskIntoConstraints = false }
        scroll.addSubview(keys)
        addSubview(scroll)
        addSubview(done)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: done.leadingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            scroll.heightAnchor.constraint(equalToConstant: 38),
            keys.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            keys.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            keys.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            keys.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            keys.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            done.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -6),
            done.topAnchor.constraint(equalTo: scroll.topAnchor),
            done.heightAnchor.constraint(equalTo: scroll.heightAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func key(title: String, label: String?, action: @escaping () -> Void) -> UIButton {
        var style = UIButton.Configuration.filled()
        style.baseBackgroundColor = UIColor(QBTheme.barBackground)
        style.baseForegroundColor = .black
        style.cornerStyle = .fixed
        style.background.cornerRadius = 3
        style.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 11, bottom: 4, trailing: 11)
        style.attributedTitle = AttributedString(
            title,
            attributes: AttributeContainer([.font: UIFont.monospacedSystemFont(ofSize: 18, weight: .medium)])
        )
        let button = UIButton(configuration: style, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = label ?? title
        return button
    }
}
