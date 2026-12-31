import SwiftUI
import QBEngine

struct LearningView: View {
    @ObservedObject var viewModel: IDEViewModel
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @SwiftUI.Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedLesson: Lesson?

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedLesson) {
                Section {
                    ForEach(LessonCatalog.all) { lesson in
                        NavigationLink(value: lesson) {
                            LessonRow(
                                lesson: lesson,
                                isSolved: viewModel.solvedIDs.contains(lesson.id),
                                isOpened: viewModel.openedIDs.contains(lesson.id)
                            )
                        }
                        .listRowBackground(rowBackground(isSelected: lesson == selectedLesson))
                    }
                } header: {
                    ProgressHeader(solved: viewModel.solvedIDs.count, total: LessonCatalog.all.count)
                }
            }
            .scrollContentBackground(.hidden)
            .background(QBTheme.background)
            .navigationTitle("Learning Guide")
            .navigationBarTitleDisplayMode(.inline)
            .dosNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        } detail: {
            if let lesson = selectedLesson {
                LessonDetailView(lesson: lesson, viewModel: viewModel)
                    .id(lesson.id)
                    .dosNavigationBar()
            } else {
                ContentUnavailableView(
                    AppBranding.guideTitle,
                    systemImage: "book",
                    description: Text("Select a chapter to begin learning.")
                )
                .background(QBTheme.background)
            }
        }
        .tint(QBTheme.yellow)
        .largeSheet()
        .onAppear(perform: selectInitialLesson)
        .onChange(of: horizontalSizeClass) { _, _ in selectInitialLesson() }
    }

    private func rowBackground(isSelected: Bool) -> Color {
        isSelected && !LayoutMetrics.isCompact(horizontalSizeClass)
            ? QBTheme.statusBackground.opacity(0.55)
            : QBTheme.immediateBackground
    }

    private func selectInitialLesson() {
        if let id = viewModel.guideLessonID {
            viewModel.guideLessonID = nil
            selectedLesson = LessonCatalog.all.first { $0.id == id }
        } else if selectedLesson == nil, !LayoutMetrics.isCompact(horizontalSizeClass) {
            selectedLesson = viewModel.activeLesson ?? viewModel.progress.nextLesson ?? LessonCatalog.all.first
        }
    }
}

/// Progress drawn with DOS block characters.
private struct ProgressHeader: View {
    let solved: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Solved \(solved) of \(total)")
            (Text(String(repeating: "█", count: solved)).foregroundColor(QBTheme.green)
                + Text(String(repeating: "░", count: max(0, total - solved))).foregroundColor(QBTheme.lineNumberText))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityHidden(true)
        }
        .font(QBTheme.monoSmall)
        .foregroundStyle(.white)
        .textCase(nil)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

private struct LessonRow: View {
    let lesson: Lesson
    let isSolved: Bool
    let isOpened: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(isSolved ? "√" : (isOpened ? "·" : " "))
                .font(QBTheme.monoTitle)
                .foregroundStyle(QBTheme.green)
                .frame(width: 12)
                .accessibilityLabel(isSolved ? "Solved" : (isOpened ? "Opened" : "New"))
            VStack(alignment: .leading, spacing: 3) {
                Text("Chapter \(lesson.chapter)")
                    .font(QBTheme.monoSmall)
                    .foregroundStyle(QBTheme.lineNumberText)
                Text(lesson.title)
                    .font(QBTheme.monoTitle)
                    .foregroundStyle(.white)
                Text(lesson.subtitle)
                    .font(.caption)
                    .foregroundStyle(QBTheme.lineNumberText)
            }
        }
        .padding(.vertical, 3)
    }
}

struct LessonDetailView: View {
    let lesson: Lesson
    @ObservedObject var viewModel: IDEViewModel
    @SwiftUI.Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var compactLayout: Bool { LayoutMetrics.isCompact(horizontalSizeClass) }
    private var isSolved: Bool { viewModel.solvedIDs.contains(lesson.id) }
    private var hasDraft: Bool { viewModel.progress.draft(for: lesson.id) != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("CHAPTER \(lesson.chapter)")
                        .font(QBTheme.monoSmall.weight(.semibold))
                        .foregroundStyle(QBTheme.barText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(QBTheme.barBackground)
                    Text(lesson.title)
                        .font(.system(.title2, design: .monospaced).bold())
                    Text(lesson.description)
                        .font(.body)
                        .padding(.top, 4)
                }

                exampleSection
                notesSection
                exerciseSection

                if !lesson.relatedSamples.isEmpty {
                    relatedSamplesSection
                }
            }
            .foregroundStyle(.white)
            .padding(compactLayout ? 16 : 24)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(QBTheme.background)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var exampleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Example")
            BasicCodePreview(code: lesson.exampleCode)
            HStack(spacing: 10) {
                Button("Run example") {
                    viewModel.loadLesson(lesson)
                    viewModel.runProgram()
                }
                .buttonStyle(DOSButtonStyle(kind: .go, expands: true))
                .accessibilityIdentifier("lessonRun")
                Button("Open in Editor") { viewModel.loadLesson(lesson) }
                    .buttonStyle(DOSButtonStyle(expands: true))
            }
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Good to know")
            ForEach(lesson.hints, id: \.self) { hint in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("■").font(.caption2).foregroundStyle(QBTheme.yellow).accessibilityHidden(true)
                    Text(hint).font(.callout)
                }
            }
        }
    }

    private var exerciseSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Exercise: \(lesson.exercise.title)")
                    .font(QBTheme.monoTitle)
                Spacer(minLength: 8)
                if isSolved {
                    Text("√ SOLVED")
                        .font(QBTheme.monoSmall.weight(.bold))
                        .foregroundStyle(QBTheme.successBackground)
                }
            }
            Text(lesson.exercise.task)
                .font(.callout)
            Button(isSolved ? "Open again" : (hasDraft ? "Continue exercise" : "Start exercise")) {
                viewModel.startExercise(lesson)
            }
            .buttonStyle(DOSButtonStyle(kind: .primary, expands: true))
            .accessibilityIdentifier("startExercise")
        }
        .foregroundStyle(QBTheme.dialogText)
        .padding(16)
        .background(QBTheme.dialogBackground)
        .overlay(Rectangle().strokeBorder(.black, lineWidth: 1))
        .background(Color.black.opacity(0.6).offset(x: 6, y: 6))
    }

    private var relatedSamplesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("More programs like this")
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(lesson.relatedSamples, id: \.self) { filename in
                    Button(filename) {
                        if let program = SampleProgramLibrary.all.first(where: { $0.filename == filename }) {
                            viewModel.loadSampleProgram(program)
                        }
                    }
                    .buttonStyle(DOSButtonStyle(expands: true))
                }
            }
        }
    }
}

private struct SectionTitle: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(QBTheme.monoTitle)
            .foregroundStyle(QBTheme.yellow)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Uses most of the iPad screen where the system allows it.
    @ViewBuilder
    func largeSheet() -> some View {
        if #available(iOS 18.0, *) {
            presentationSizing(.page)
        } else {
            self
        }
    }

    /// Matches a system navigation bar to the blue pages.
    func dosNavigationBar() -> some View {
        toolbarBackground(QBTheme.immediateBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}
