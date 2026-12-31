import SwiftUI

struct WelcomeDialogView: View {
    @ObservedObject var viewModel: IDEViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var compactLayout: Bool {
        LayoutMetrics.isCompact(horizontalSizeClass)
    }

    private var learningTitle: String {
        guard let next = viewModel.progress.nextLesson else { return "Learning Guide" }
        return viewModel.solvedIDs.isEmpty ? "Start learning" : "Continue learning: chapter \(next.chapter)"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text("Welcome to")
                Text(AppBranding.fullTitle)
                    .fontWeight(.bold)
                Text(AppBranding.copyright)
                    .foregroundStyle(QBTheme.dialogText.opacity(0.75))

                VStack(spacing: 10) {
                    Button(learningTitle) { viewModel.handleShortcut(.dismissWelcomeToGuide) }
                        .buttonStyle(DOSButtonStyle(kind: .primary, expands: true))
                        .accessibilityIdentifier("welcomeLearn")
                    Button(viewModel.continuesProgram ? "Continue \(viewModel.documentName)" : "Open the editor") {
                        viewModel.handleShortcut(.dismissWelcome)
                    }
                    .accessibilityIdentifier("welcomeDismiss")
                    Button("Watch TORUS.BAS") { viewModel.playSample("TORUS.BAS") }
                        .accessibilityIdentifier("welcomeDemo")
                    Button("Browse sample programs") {
                        viewModel.handleShortcut(.openSamples)
                    }
                    .accessibilityIdentifier("welcomeSamples")
                }
                .buttonStyle(DOSButtonStyle(expands: true))
                .padding(.top, 14)

                if !compactLayout {
                    Text("Enter=Learn   Esc=Editor")
                        .font(QBTheme.monoSmall)
                        .foregroundStyle(QBTheme.dialogText.opacity(0.75))
                        .padding(.top, 8)
                }
            }
            .font(QBTheme.dialogFont)
            .multilineTextAlignment(.center)
            .foregroundStyle(QBTheme.dialogText)
            .padding(compactLayout ? 18 : 28)
            .background(QBTheme.dialogBackground)
            .overlay(Rectangle().strokeBorder(QBTheme.dialogBorder, lineWidth: 1).padding(5))
            .overlay(Rectangle().strokeBorder(QBTheme.dialogBorder, lineWidth: 1))
            .background(Color.black.opacity(0.6).offset(x: 8, y: 8))
            .frame(maxWidth: LayoutMetrics.welcomeMaxWidth(compact: compactLayout))
            .padding(20)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical, alignment: .center) { height, _ in height }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(QBTheme.background)
    }
}
