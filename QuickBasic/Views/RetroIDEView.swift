import SwiftUI
import UniformTypeIdentifiers

struct RetroIDEView: View {
    @ObservedObject var viewModel: IDEViewModel
    @FocusState private var workspaceFocused: Bool
    @State private var isMenuOpen = false

    var body: some View {
        GeometryReader { container in
            let isTypingInTightSpace = viewModel.isEditingSource
                && !viewModel.isOutputExpanded
                && container.size.height < LayoutMetrics.fullLayoutMinimumHeight

            VStack(spacing: 0) {
                DOSMenuBar(viewModel: viewModel, isMenuOpen: $isMenuOpen, containerSize: container.size)
                    .zIndex(isMenuOpen ? 100 : 0)

                if viewModel.activeLesson != nil, !viewModel.showWelcome, !viewModel.isOutputExpanded {
                    ExerciseBar(viewModel: viewModel, maximumHeight: container.size.height * 0.4)
                }

                ZStack {
                    QBTheme.background

                    if viewModel.showWelcome {
                        WelcomeDialogView(viewModel: viewModel)
                    } else {
                        WorkspaceView(viewModel: viewModel, showsOutput: !isTypingInTightSpace)
                            // Takes the keyboard while a program runs, so INKEY$ can read it.
                            .focusable(viewModel.isRunning)
                            .focused($workspaceFocused)
                            .focusEffectDisabled()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    if isMenuOpen {
                        Color.black.opacity(0.001)
                            .onTapGesture { isMenuOpen = false }
                    }
                }
                .overlay {
                    if viewModel.showFindDialog {
                        FindDialogView(viewModel: viewModel)
                    } else if viewModel.showGoToLineDialog {
                        GoToLineDialogView(viewModel: viewModel)
                    }
                }

                if !isTypingInTightSpace {
                    ImmediateWindowView(text: $viewModel.immediateInput) {
                        viewModel.handleShortcut(.runImmediate)
                    }
                    // The welcome dialog takes the Return key.
                    .allowsHitTesting(!viewModel.showWelcome)
                }

                StatusBarView(viewModel: viewModel)
            }
            .overlay {
                if viewModel.showInputPrompt {
                    InputPromptOverlay(viewModel: viewModel)
                }
            }
        }
        .background(QBTheme.background)
        .onChange(of: viewModel.isRunning) { _, isRunning in
            workspaceFocused = isRunning
        }
        .qbKeyboardShortcuts(viewModel: viewModel)
        .sheet(isPresented: $viewModel.showHelp) {
            HelpView()
        }
        .sheet(isPresented: $viewModel.showSurvivalGuide) {
            LearningView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showProgramLibrary) {
            ProgramLibraryView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showAbout) {
            AboutView()
        }
        .sheet(isPresented: $viewModel.showFindPanel) {
            FindPanelView(viewModel: viewModel)
        }
        .fileImporter(
            isPresented: $viewModel.showOpenFilePicker,
            allowedContentTypes: [.basicProgram, .plainText],
            allowsMultipleSelection: false
        ) { result in
            viewModel.handleImportedFiles(result)
        }
        .fileExporter(
            isPresented: $viewModel.showSaveFilePicker,
            document: viewModel.exportDocument,
            contentTypes: [.basicProgram, .plainText],
            defaultFilename: viewModel.defaultSaveFilename
        ) { result in
            viewModel.handleExportedFile(result)
        }
    }
}

private struct InputPromptOverlay: View {
    @ObservedObject var viewModel: IDEViewModel
    @FocusState private var fieldFocused: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var compactLayout: Bool {
        LayoutMetrics.isCompact(horizontalSizeClass)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                Text(viewModel.inputPromptText)
                    .font(QBTheme.dialogFont)
                    .accessibilityIdentifier("inputPrompt")

                TextField("", text: $viewModel.inputPromptValue)
                    .font(QBTheme.dialogFont)
                    .foregroundStyle(QBTheme.dialogText)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(Color.white)
                    .overlay(
                        Rectangle()
                            .stroke(QBTheme.dialogBorder, lineWidth: 1)
                    )
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($fieldFocused)
                    .accessibilityIdentifier("inputPromptField")
                    .onSubmit { viewModel.submitInputPrompt() }

                HStack(spacing: 24) {
                    Button("Stop") {
                        viewModel.stopProgram()
                    }
                    .accessibilityIdentifier("inputPromptStop")

                    Button("OK") {
                        viewModel.submitInputPrompt()
                    }
                    .accessibilityIdentifier("inputPromptOK")
                }
                .buttonStyle(DOSButtonStyle())
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(QBTheme.dialogText)
            .padding(.horizontal, compactLayout ? 16 : 24)
            .padding(.vertical, compactLayout ? 14 : 18)
            .background(QBTheme.dialogBackground)
            .overlay(
                Rectangle()
                    .stroke(QBTheme.dialogBorder, lineWidth: 2)
            )
            .frame(maxWidth: LayoutMetrics.welcomeMaxWidth(compact: compactLayout))
            .padding(.horizontal, compactLayout ? 12 : 24)
        }
        .onAppear { fieldFocused = true }
    }
}

private struct FindPanelView: View {
    @ObservedObject var viewModel: IDEViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Find") {
                    TextField("Find", text: $viewModel.findQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("findQuery")
                    TextField("Replace with", text: $viewModel.findReplaceText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if !viewModel.findStatus.isEmpty {
                    Text(viewModel.findStatus)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Find")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Find Next") { viewModel.findNext() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Replace") { viewModel.replaceNext() }
                }
            }
        }
    }
}
