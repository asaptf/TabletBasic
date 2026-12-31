import SwiftUI
import QBEngine

struct ProgramLibraryView: View {
    @ObservedObject var viewModel: IDEViewModel
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @SwiftUI.Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedProgram: SampleProgram?
    @State private var searchText = ""

    private var displayedPrograms: [(ProgramCategory, [SampleProgram])] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return SampleProgramLibrary.grouped() }
        return SampleProgramLibrary.grouped().compactMap { category, programs in
            let filtered = programs.filter {
                $0.filename.lowercased().contains(query) || $0.title.lowercased().contains(query)
                    || $0.description.lowercased().contains(query)
            }
            return filtered.isEmpty ? nil : (category, filtered)
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedProgram) {
                ForEach(displayedPrograms, id: \.0) { category, programs in
                    Section {
                        ForEach(programs) { program in
                            NavigationLink(value: program) {
                                programRow(program)
                            }
                            .listRowBackground(rowBackground(isSelected: program == selectedProgram))
                        }
                    } header: {
                        Text(category.rawValue)
                            .font(QBTheme.monoSmall.weight(.semibold))
                            .foregroundStyle(QBTheme.yellow)
                            .textCase(nil)
                    }
                }
            }
            .overlay {
                if displayedPrograms.isEmpty { ContentUnavailableView.search(text: searchText) }
            }
            .scrollContentBackground(.hidden)
            .background(QBTheme.background)
            .navigationTitle("Sample Programs")
            .navigationBarTitleDisplayMode(.inline)
            .dosNavigationBar()
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Filter samples"
            )
            .autocorrectionDisabled()   // or CALLSTACK turns into CALL STACK
            .textInputAutocapitalization(.characters)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        } detail: {
            if let program = selectedProgram {
                ProgramDetailPane(program: program, viewModel: viewModel)
                    .dosNavigationBar()
            } else {
                ContentUnavailableView(
                    "Select a Program",
                    systemImage: "doc.text",
                    description: Text("Choose one of \(SampleProgramLibrary.programCount) sample programs to load into the editor.")
                )
                .background(QBTheme.background)
            }
        }
        .tint(QBTheme.yellow)
        .largeSheet()
        .onAppear { selectInitialProgramIfNeeded() }
        .onChange(of: horizontalSizeClass) { _, _ in
            selectInitialProgramIfNeeded()
        }
    }

    private func rowBackground(isSelected: Bool) -> Color {
        isSelected && !LayoutMetrics.isCompact(horizontalSizeClass)
            ? QBTheme.statusBackground.opacity(0.55)
            : QBTheme.immediateBackground
    }

    private func selectInitialProgramIfNeeded() {
        if !LayoutMetrics.isCompact(horizontalSizeClass), selectedProgram == nil {
            selectedProgram = SampleProgramLibrary.all.first
        }
    }

    private func programRow(_ program: SampleProgram) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(program.filename)
                .font(QBTheme.monoTitle)
                .foregroundStyle(.white)
            Text(program.title)
                .font(QBTheme.monoSmall)
                .foregroundStyle(QBTheme.lineNumberText)
        }
        .accessibilityIdentifier("sample_\(program.filename)")

    }
}

private struct ProgramDetailPane: View {
    let program: SampleProgram
    @ObservedObject var viewModel: IDEViewModel
    @SwiftUI.Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(program.filename)
                        .font(QBTheme.monoTitle)
                        .foregroundStyle(QBTheme.barText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(QBTheme.barBackground)
                    Text(program.title)
                        .font(.system(.title3, design: .monospaced).bold())
                    Text(program.description)
                        .font(.callout)
                }

                HStack(spacing: 10) {
                    Button("► Load & Run") {
                        viewModel.loadSampleProgram(program)
                        viewModel.runProgram()
                    }
                    .buttonStyle(DOSButtonStyle(kind: .go, expands: true))
                    .accessibilityLabel("Load and run")
                    .accessibilityIdentifier("loadAndRun")

                    Button("Load") { viewModel.loadSampleProgram(program) }
                        .buttonStyle(DOSButtonStyle(expands: true))
                        .accessibilityIdentifier("loadProgram")
                }

                BasicCodePreview(code: program.code)
            }
            .foregroundStyle(.white)
            .padding(LayoutMetrics.isCompact(horizontalSizeClass) ? 16 : 24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(QBTheme.background)
        .navigationBarTitleDisplayMode(.inline)
    }
}
