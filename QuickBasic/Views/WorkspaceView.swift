import SwiftUI

/// The editor above the output, with a bar between them that can be dragged.
struct WorkspaceView: View {
    @ObservedObject var viewModel: IDEViewModel
    let showsOutput: Bool
    /// The part of the height the output takes. Negative means the app decides.
    @AppStorage("tabletbasic.outputFraction") private var outputFraction = -1.0
    @State private var fractionAtDragStart: Double?

    var body: some View {
        GeometryReader { geometry in
            let available = max(0, geometry.size.height - (showsOutput ? LayoutMetrics.splitBarHeight : 0))
            let outputHeight = !showsOutput ? 0 : viewModel.isOutputExpanded
                ? available
                : LayoutMetrics.outputPaneHeight(
                    totalHeight: available,
                    hasGraphics: viewModel.picture != nil,
                    isEmpty: viewModel.picture == nil && viewModel.outputText.isEmpty && !viewModel.isRunning,
                    fraction: outputFraction
                )

            VStack(spacing: 0) {
                CodeEditorView(viewModel: viewModel)
                    .frame(height: available - outputHeight)
                    .clipped()
                    .accessibilityHidden(viewModel.isOutputExpanded)

                if showsOutput {
                    splitBar
                        .gesture(resizeGesture(available: available, currentHeight: outputHeight))
                        .onTapGesture(count: 2) { outputFraction = -1 }

                    RunOutputView(viewModel: viewModel)
                        .frame(height: outputHeight)
                }
            }
        }
    }

    private func resizeGesture(available: CGFloat, currentHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { drag in
                guard available > 0, !viewModel.isOutputExpanded else { return }
                let start = fractionAtDragStart ?? currentHeight / available
                fractionAtDragStart = start
                outputFraction = min(max(start - drag.translation.height / available, 0.1), 0.85)
            }
            .onEnded { _ in fractionAtDragStart = nil }
    }

    private var splitBar: some View {
        HStack(spacing: 14) {
            Text("OUTPUT")
                .fontWeight(.semibold)
            if viewModel.isRunning {
                Text(viewModel.isPaused ? "Paused" : "Running...")
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if viewModel.isRunning {
                Button("Stop") { viewModel.handleShortcut(.stop) }
                    .accessibilityIdentifier("stopProgram")
            }
            if viewModel.isOutputExpanded {
                Button("Back to code") { viewModel.handleShortcut(.returnToEditor) }
                    .accessibilityIdentifier("returnToEditor")
            } else {
                Button("Full screen") { viewModel.handleShortcut(.toggleOutput) }
                    .accessibilityIdentifier("expandOutput")
            }
        }
        .font(QBTheme.monoSmall)
        .foregroundStyle(QBTheme.barText)
        .buttonStyle(SplitBarButtonStyle())
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: LayoutMetrics.splitBarHeight)
        .background(QBTheme.barBackground)
        .overlay {
            if !viewModel.isOutputExpanded {
                Text("═══")
                    .font(QBTheme.monoSmall)
                    .foregroundStyle(QBTheme.barText.opacity(0.55))
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct SplitBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .foregroundStyle(configuration.isPressed ? QBTheme.menuBarActiveText : QBTheme.barText)
            .padding(.horizontal, 6)
            .frame(maxHeight: .infinity)
            .background(configuration.isPressed ? QBTheme.menuBarActiveBackground : .clear)
            .contentShape(Rectangle())
    }
}

private struct RunOutputView: View {
    @ObservedObject var viewModel: IDEViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// Enough to scroll back through, and still quick to lay out on every refresh.
    private static let shownCharacters = 20_000

    private var compactLayout: Bool {
        LayoutMetrics.isCompact(horizontalSizeClass)
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                if let picture = viewModel.picture {
                    GraphicsCanvasView(picture: picture)
                        .background(Color.black)
                }

                if viewModel.picture == nil || !viewModel.outputText.isEmpty {
                    text(minHeight: viewModel.picture == nil ? geometry.size.height : 0)
                        .frame(
                            maxHeight: LayoutMetrics.outputTextMaxHeight(
                                totalHeight: geometry.size.height,
                                hasGraphics: viewModel.picture != nil
                            )
                        )
                }

                if viewModel.isRunning, viewModel.readsKeys {
                    ProgramKeyRow { viewModel.injectKey($0) }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(QBTheme.background)
    }

    private func text(minHeight: CGFloat) -> some View {
        ScrollView {
            Text(viewModel.outputText.isEmpty ? " " : String(viewModel.outputText.suffix(Self.shownCharacters)))
                .accessibilityIdentifier("programOutput")
                .font(compactLayout ? QBTheme.monoSmall : QBTheme.monoFont)
                .foregroundStyle(QBTheme.editorText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, minHeight: max(0, minHeight - 16), alignment: .topLeading)
                .padding(8)
        }
        .defaultScrollAnchor(.bottom)
    }
}

/// Keys for programs that read INKEY$, for devices without a keyboard.
private struct ProgramKeyRow: View {
    let onKey: (String) -> Void

    private static let keys: [(title: String, label: String, value: String)] = [
        ("←", "Left", ProgramKey.left), ("↑", "Up", ProgramKey.up),
        ("↓", "Down", ProgramKey.down), ("→", "Right", ProgramKey.right),
        ("Space", "Space", " "), ("Enter", "Enter", "\r"), ("Q", "Q", "Q")
    ]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Self.keys, id: \.label) { key in
                Button(key.title) { onKey(key.value) }
                    .buttonStyle(DOSButtonStyle(expands: true))
                    .accessibilityLabel(key.label)
            }
        }
        .padding(6)
        .background(QBTheme.immediateBackground)
    }
}

/// What INKEY$ returns for keys without a character: CHR$(0) and the scan code, as on a PC.
enum ProgramKey {
    static let left = "\u{0}K"
    static let up = "\u{0}H"
    static let down = "\u{0}P"
    static let right = "\u{0}M"
}
