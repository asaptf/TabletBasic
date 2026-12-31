import SwiftUI

/// The task of the open exercise, with its hints and the result of the last check.
struct ExerciseBar: View {
    @ObservedObject var viewModel: IDEViewModel
    let maximumHeight: CGFloat

    var body: some View {
        if let lesson = viewModel.activeLesson {
            let exercise = lesson.exercise
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("EXERCISE \(lesson.chapter): \(exercise.title)")
                        .font(QBTheme.monoTitle)
                    if viewModel.solvedIDs.contains(lesson.id) {
                        Text("√ SOLVED")
                            .font(QBTheme.monoSmall.weight(.bold))
                            .foregroundStyle(QBTheme.successBackground)
                    }
                    Spacer(minLength: 8)
                    Button {
                        viewModel.closeExercise()
                    } label: {
                        Text("[x]")
                            .font(QBTheme.monoTitle)
                            .frame(width: 44, height: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -12)
                    .accessibilityLabel("Close exercise")
                }

                ViewThatFits(in: .vertical) {
                    messages(exercise)
                    ScrollView { messages(exercise) }
                }

                buttons(exercise)
            }
            .foregroundStyle(QBTheme.dialogText)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxHeight: maximumHeight)
            .fixedSize(horizontal: false, vertical: true)
            .background(QBTheme.dialogBackground)
            .overlay(alignment: .bottom) { Rectangle().fill(.black).frame(height: 1) }
        }
    }

    private func messages(_ exercise: Exercise) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(exercise.task)
                .accessibilityIdentifier("exerciseTask")

            ForEach(Array(exercise.hints.prefix(viewModel.shownHints).enumerated()), id: \.offset) { index, hint in
                Text("Hint \(index + 1): \(hint)")
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.5)).frame(width: 2) }
            }

            if let result = viewModel.exerciseResult {
                Text(result.message)
                    .fontWeight(.semibold)
                    .foregroundStyle(result.passed || result.isError ? .white : .black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(background(of: result))
                    .accessibilityIdentifier("exerciseResult")
            }
        }
        .font(QBTheme.dialogFont)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func background(of result: ExerciseResult) -> Color {
        if result.passed { return QBTheme.successBackground }
        return result.isError ? QBTheme.errorBackground : QBTheme.retryBackground
    }

    private func buttons(_ exercise: Exercise) -> some View {
        HStack(spacing: 8) {
            if viewModel.exerciseResult?.passed == true {
                Button("Next chapter") { viewModel.openNextChapter() }
                    .buttonStyle(DOSButtonStyle(kind: .primary))
                    .accessibilityIdentifier("exerciseNext")
            } else {
                Button(viewModel.isChecking ? "Checking" : "Check") { viewModel.handleShortcut(.checkExercise) }
                    .buttonStyle(DOSButtonStyle(kind: .primary))
                    .disabled(viewModel.isChecking || viewModel.isRunning)
                    .accessibilityIdentifier("exerciseCheck")
                Button("Hint") { viewModel.showNextHint() }
                    .disabled(viewModel.shownHints >= exercise.hints.count)
                    .accessibilityIdentifier("exerciseHint")
            }
            Button("Start over") { viewModel.resetExercise() }
                .accessibilityIdentifier("exerciseReset")
            Spacer(minLength: 0)
        }
        .buttonStyle(DOSButtonStyle())
    }
}
