import Foundation
import QBEngine
import SwiftUI

@MainActor
final class IDEViewModel: ObservableObject {
    @Published var sourceCode: String = "" {
        didSet { recordEdit(from: oldValue) }
    }
    @Published var outputText: String = ""
    @Published var immediateInput: String = ""
    @Published var statusMessage: String = ""
    @Published private(set) var picture: ScreenPicture?
    @Published var isRunning: Bool = false
    @Published var showWelcome: Bool = true
    @Published var showHelp: Bool = false
    @Published var showSurvivalGuide: Bool = false
    @Published var showProgramLibrary: Bool = false
    @Published var showAbout: Bool = false
    @Published var showRunOutput: Bool = false
    @Published var showOpenFilePicker: Bool = false
    @Published var showSaveFilePicker: Bool = false
    @Published var showFindDialog: Bool = false
    @Published var showGoToLineDialog: Bool = false
    @Published var findQuery: String = "" {
        didSet { findCursor = nil }
    }
    @Published var goToLineText: String = ""
    @Published var editorCommand: EditorCommand = .idle
    @Published var documentName: String = "Untitled"
    @Published var cursorLine: Int = 1
    @Published var cursorColumn: Int = 1
    @Published var showInputPrompt: Bool = false
    @Published var inputPromptText: String = ""
    @Published var inputPromptValue: String = ""
    @Published var lastErrorLine: Int?
    @Published var findReplaceText: String = ""
    @Published var showFindPanel: Bool = false
    @Published var findStatus: String = ""
    @Published var breakpoints: Set<Int> = []
    @Published var watchList: [String] = []
    @Published var watchValues: [String: String] = [:]
    @Published var isPaused: Bool = false
    @Published var debugEnabled: Bool = false
    @Published var stepMode: Bool = false
    @Published var isOutputExpanded: Bool = false
    @Published var isEditingSource: Bool = false
    /// The running program reads INKEY$ or waits in SLEEP, so the output shows keys to tap.
    @Published private(set) var readsKeys: Bool = false
    @Published private(set) var pausedLine: Int?

    // Learning
    @Published private(set) var activeLesson: Lesson?
    @Published private(set) var exerciseResult: ExerciseResult?
    @Published private(set) var shownHints: Int = 0
    @Published private(set) var isChecking: Bool = false
    @Published private(set) var solvedIDs: Set<String> = []
    @Published private(set) var openedIDs: Set<String> = []
    /// The chapter the guide shows when it opens.
    @Published var guideLessonID: String?

    /// Unsaved programs that were replaced by another one, oldest first.
    @Published private(set) var replacedPrograms: [SavedProgram] = []

    let progress: LessonProgressStore
    private let session: SessionStore?
    private var autosaveTask: Task<Void, Never>?
    private var drawnRevision: Int?
    private let interpreter = QBInterpreter()
    private var inputContinuation: CheckedContinuation<String, Never>?
    private let consoleOutput = ConsoleOutputHandler()
    private var documentBookmark: Data?
    private var findCursor: Int?
    private var runTask: Task<Void, Never>?
    private var savedSnapshot: String = ""
    private var isApplyingHistory = false
    private var undoStack: [String] = []
    private var redoStack: [String] = []

    var screen: ScreenBuffer { interpreter.screen }
    /// Tests run animations without waiting for SLEEP.
    var skipsPauses: Bool {
        get { !interpreter.executor.isSleepEnabled }
        set { interpreter.executor.isSleepEnabled = !newValue }
    }
    var hasGraphicsOutput: Bool { screen.isGraphicsMode }
    /// Exercise answers are kept automatically, so they never count as unsaved.
    var isDocumentDirty: Bool { activeLesson == nil && sourceCode != savedSnapshot }
    var documentTitle: String { isDocumentDirty ? "\(documentName)*" : documentName }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var canJumpToError: Bool { lastErrorLine != nil }
    var canRestoreProgram: Bool { !replacedPrograms.isEmpty }
    /// The program carried over from the last launch, if any.
    var continuesProgram: Bool { !sourceCode.isEmpty }

    /// Without a `session` nothing is restored or saved between launches.
    init(session: SessionStore? = nil, progress: LessonProgressStore = LessonProgressStore()) {
        self.session = session
        self.progress = progress
        solvedIDs = progress.solvedIDs
        openedIDs = progress.openedIDs
        interpreter.output = consoleOutput
        interpreter.input = self

        let isUITesting = ProcessInfo.processInfo.arguments.contains("UI_TESTING")
        if isUITesting { skipsPauses = true }
        if isUITesting,
           let filename = ProcessInfo.processInfo.environment["UI_TEST_SAMPLE"],
           let program = SampleProgramLibrary.all.first(where: { $0.filename == filename }) {
            showWelcome = false
            replaceSource(BasicSourceNormalizer.normalize(program.code), markSaved: true, clearHistory: true)
            documentName = program.filename
        } else if let session {
            replacedPrograms = session.replaced
            if let saved = session.current { open(saved) }
        }
    }

    func dismissWelcome(openSurvivalGuide: Bool) {
        showWelcome = false
        if openSurvivalGuide {
            guideLessonID = progress.nextLesson?.id
            showSurvivalGuide = true
        }
    }

    func runProgram() {
        guard !isRunning else { return }
        cancelPendingInput()
        isRunning = true
        isPaused = false
        showRunOutput = true
        showWelcome = false
        outputText = ""
        consoleOutput.clear()
        interpreter.screen.reset()
        refreshLiveOutput()
        lastErrorLine = nil
        statusMessage = ""
        readsKeys = sourceCode.range(of: "INKEY$", options: .caseInsensitive) != nil
        saveSession()
        interpreter.breakpoints = breakpoints
        interpreter.watches = watchList
        interpreter.debugEnabled = debugEnabled || stepMode || !breakpoints.isEmpty
        interpreter.stepMode = stepMode

        runTask = Task {
            let poll = Task { @MainActor in
                while isRunning && !Task.isCancelled {
                    refreshLiveOutput()
                    if isPaused != interpreter.isPaused { isPaused = interpreter.isPaused }
                    showKeyPrompt(interpreter.executor.isWaitingForKey)
                    if isPaused {
                        let line = interpreter.currentSourceLine
                        if pausedLine != line {
                            pausedLine = line
                            statusMessage = "Paused at line \(line)"
                            editorCommand = .goToLine(line)
                        }
                        let values = interpreter.watchSnapshot()
                        if watchValues != values { watchValues = values }
                    } else if pausedLine != nil {
                        pausedLine = nil
                    }
                    try? await Task.sleep(nanoseconds: 33_000_000)
                }
            }
            await interpreter.run(preparedSource)
            poll.cancel()
            showKeyPrompt(false)
            isPaused = false
            pausedLine = nil
            watchValues = interpreter.watchSnapshot()
            finishRun()
            if interpreter.lastError == nil, statusMessage.isEmpty || statusMessage == "Stopped" {
                statusMessage = "Ready"
            }
        }
    }

    private func showKeyPrompt(_ isWaiting: Bool) {
        if isWaiting {
            if !readsKeys { readsKeys = true }
            if statusMessage.isEmpty { statusMessage = Self.keyPrompt }
        } else if statusMessage == Self.keyPrompt {
            statusMessage = ""
        }
    }

    private static let keyPrompt = "Press a key to continue"

    func stopProgram() {
        interpreter.stop()
        cancelPendingInput()
        statusMessage = "Stopped"
    }

    func stepProgram() {
        if isRunning && isPaused {
            interpreter.stepMode = true
            interpreter.resumeStep()
            return
        }
        stepMode = true
        debugEnabled = true
        runProgram()
    }

    func continueProgram() {
        if isRunning && isPaused {
            interpreter.continueRunning()
            statusMessage = "Continuing…"
        }
    }

    func toggleBreakpointAtCursor() {
        toggleBreakpoint(at: cursorLine)
    }

    func toggleBreakpoint(at line: Int) {
        if breakpoints.contains(line) {
            breakpoints.remove(line)
            statusMessage = "Breakpoint cleared at \(line)"
        } else {
            breakpoints.insert(line)
            statusMessage = "Breakpoint set at \(line)"
        }
        interpreter.breakpoints = breakpoints
    }

    func addWatch(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let key = trimmed.uppercased()
        if !watchList.contains(where: { $0.uppercased() == key }) {
            watchList.append(trimmed)
        }
        interpreter.watches = watchList
        watchValues = interpreter.watchSnapshot()
    }

    func injectKey(_ key: String) {
        interpreter.injectKey(key)
    }

    func openFind() {
        showFindPanel = true
        showFindDialog = false
        findStatus = ""
        findCursor = nil
    }

    func runImmediate() {
        let command = immediateInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, !isRunning else { return }
        immediateInput = ""
        showRunOutput = true
        showWelcome = false
        isRunning = true

        runTask = Task {
            await interpreter.runImmediate(BasicSourceNormalizer.normalize(command))
            finishRun()
            // The line number belongs to the typed command, not to the program.
            lastErrorLine = nil
        }
    }

    func enqueueRuntimeKey(_ key: String) {
        guard isRunning, !key.isEmpty else { return }
        interpreter.injectKey(key)
    }

    func returnToEditor() {
        presentEditor()
    }

    func newFile() {
        dismissModalSheets()
        presentEditor()
        openProgram(named: "Untitled", source: "")
        cursorLine = 1
        cursorColumn = 1
    }

    var exportDocument: BasicProgramDocument {
        BasicProgramDocument(text: preparedSource)
    }

    var defaultSaveFilename: String {
        let base = documentName == "Untitled" ? "Untitled" : documentName
        let lower = base.lowercased()
        if lower.hasSuffix(".bas") { return base }
        return "\(base).bas"
    }

    var canSaveToCurrentFile: Bool {
        documentBookmark != nil
    }

    func requestOpenFile() {
        presentEditor()
        showOpenFilePicker = true
    }

    func requestSaveFile() {
        if canSaveToCurrentFile {
            saveToBookmarkedFile()
        } else {
            showSaveFilePicker = true
        }
    }

    func requestSaveAsFile() {
        showSaveFilePicker = true
    }

    func handleImportedFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            openExternalURL(url)
        case .failure(let error):
            statusMessage = error.localizedDescription
        }
    }

    func handleExportedFile(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                try BasicProgramFileStore.writeText(preparedSource, to: url)
                documentName = url.lastPathComponent
                documentBookmark = try BasicProgramFileStore.makeBookmark(for: url)
                savedSnapshot = sourceCode
                saveDraftOfActiveExercise()
                activeLesson = nil
                saveSession()
                statusMessage = "Saved \(url.lastPathComponent)"
            } catch {
                statusMessage = error.localizedDescription
            }
        case .failure(let error):
            statusMessage = error.localizedDescription
        }
    }

    func openExternalURL(_ url: URL) {
        do {
            let text = try BasicProgramFileStore.readText(from: url)
            let bookmark = try BasicProgramFileStore.makeBookmark(for: url)
            openProgram(
                named: url.lastPathComponent,
                source: BasicSourceNormalizer.normalize(text),
                bookmark: bookmark
            )
            presentEditor()
            if statusMessage.isEmpty { statusMessage = "Opened \(url.lastPathComponent)" }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func saveToBookmarkedFile() {
        guard let bookmark = documentBookmark else {
            showSaveFilePicker = true
            return
        }
        do {
            let url = try BasicProgramFileStore.resolveURL(from: bookmark)
            try BasicProgramFileStore.writeText(preparedSource, to: url)
            savedSnapshot = sourceCode
            saveSession()
            statusMessage = "Saved \(url.lastPathComponent)"
        } catch {
            documentBookmark = nil
            statusMessage = error.localizedDescription
            showSaveFilePicker = true
        }
    }

    func clearOutput() {
        cancelPendingInput()
        outputText = ""
        consoleOutput.clear()
        interpreter.screen.reset()
        refreshLiveOutput()
        showRunOutput = false
        isOutputExpanded = false
    }

    func submitInputPrompt() {
        let value = inputPromptValue
        inputPromptValue = ""
        inputPromptText = ""
        showInputPrompt = false
        statusMessage = ""
        inputContinuation?.resume(returning: value)
        inputContinuation = nil
    }

    private func cancelPendingInput(returning value: String = "") {
        guard inputContinuation != nil else { return }
        inputPromptValue = ""
        inputPromptText = ""
        showInputPrompt = false
        inputContinuation?.resume(returning: value)
        inputContinuation = nil
    }



    var preparedSource: String {
        BasicSourceNormalizer.normalize(sourceCode)
    }

    func loadSampleProgram(_ program: SampleProgram) {
        openProgram(named: program.filename, source: BasicSourceNormalizer.normalize(program.code))
        showProgramLibrary = false
        showSurvivalGuide = false
        presentEditor()
    }

    /// Opens a bundled program and shows only its output.
    func playSample(_ filename: String) {
        guard let program = SampleProgramLibrary.all.first(where: { $0.filename == filename }) else { return }
        loadSampleProgram(program)
        isOutputExpanded = true
        runProgram()
    }

    // MARK: - Learning

    /// Opens the finished program that explains a chapter.
    func loadLesson(_ lesson: Lesson) {
        openProgram(named: "LESSON.BAS", source: lesson.exampleCode)
        progress.markOpened(lesson.id)
        openedIDs = progress.openedIDs
        showSurvivalGuide = false
        presentEditor()
    }

    func startExercise(_ lesson: Lesson) {
        // It may be the open one, with edits newer than the last autosave.
        saveDraftOfActiveExercise()
        openProgram(
            named: lesson.exerciseFilename,
            source: progress.draft(for: lesson.id) ?? lesson.exercise.starter,
            lesson: lesson
        )
        showSurvivalGuide = false
        presentEditor()
    }

    func resetExercise() {
        guard let lesson = activeLesson else { return }
        // A normal edit, so Undo brings the answer back.
        sourceCode = lesson.exercise.starter
        exerciseResult = nil
        shownHints = 0
    }

    func showNextHint() {
        guard let lesson = activeLesson else { return }
        shownHints = min(shownHints + 1, lesson.exercise.hints.count)
    }

    func checkExercise() async {
        guard let lesson = activeLesson, !isChecking, !isRunning else { return }
        isChecking = true
        defer { isChecking = false }
        let source = sourceCode
        let result = await ExerciseChecker.check(source, for: lesson.exercise)
        // The learner may have moved on while the check was running.
        guard activeLesson?.id == lesson.id, sourceCode == source else { return }
        exerciseResult = result
        lastErrorLine = result.errorLine
        outputText = result.printed
        picture = result.screen.flatMap(ScreenPicture.init)
        drawnRevision = nil
        saveDraftOfActiveExercise()
        if result.passed {
            progress.markSolved(lesson.id)
            solvedIDs = progress.solvedIDs
        }
    }

    /// Opens the guide at the chapter after the current exercise.
    func openNextChapter() {
        guard let lesson = activeLesson else { return }
        let next = LessonCatalog.all.first { $0.chapter == lesson.chapter + 1 }
        guideLessonID = (next ?? progress.nextLesson ?? lesson).id
        showSurvivalGuide = true
    }

    func closeExercise() {
        openProgram(named: "Untitled", source: "")
    }

    // MARK: - Opening and keeping programs

    private func openProgram(named name: String, source: String, bookmark: Data? = nil, lesson: Lesson? = nil) {
        if isRunning { stopProgram() }
        let keptName = keepReplacedProgram()
        replaceSource(source, markSaved: true, clearHistory: true)
        documentName = name
        documentBookmark = bookmark
        activeLesson = lesson
        exerciseResult = nil
        shownHints = 0
        lastErrorLine = nil
        breakpoints = []
        consoleOutput.clear()
        interpreter.screen.reset()
        refreshLiveOutput()
        statusMessage = keptName.map { "\($0) kept: File > Restore Previous" } ?? ""
        saveSession()
    }

    /// Nothing the user typed gets lost: answers become drafts, other unsaved code can be restored.
    private func keepReplacedProgram() -> String? {
        if activeLesson != nil {
            saveDraftOfActiveExercise()
            return nil
        }
        guard isDocumentDirty, !sourceCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        replacedPrograms.append(currentProgram)
        session?.replaced = replacedPrograms
        return documentName
    }

    func restorePreviousProgram() {
        guard let program = replacedPrograms.popLast() else { return }
        openProgram(named: program.name, source: program.source, bookmark: program.bookmark)
        savedSnapshot = program.savedSource
        // Keep the restored one reachable last, so repeating the command swaps the two programs.
        session?.replaced = replacedPrograms
        statusMessage = "Restored \(program.name)"
        saveSession()
        presentEditor()
    }

    private var currentProgram: SavedProgram {
        SavedProgram(
            name: documentName,
            source: sourceCode,
            savedSource: savedSnapshot,
            bookmark: documentBookmark,
            exerciseID: activeLesson?.id
        )
    }

    private func open(_ saved: SavedProgram) {
        replaceSource(saved.source, markSaved: false, clearHistory: true)
        savedSnapshot = saved.savedSource
        documentName = saved.name
        documentBookmark = saved.bookmark
        activeLesson = LessonCatalog.all.first { $0.id == saved.exerciseID }
    }

    private func saveDraftOfActiveExercise() {
        guard let lesson = activeLesson else { return }
        let isUntouched = sourceCode == lesson.exercise.starter
        progress.saveDraft(isUntouched ? nil : sourceCode, for: lesson.id)
    }

    /// Writes the open program to disk now. Called on its own shortly after every edit.
    func saveSession() {
        autosaveTask?.cancel()
        guard let session else { return }
        saveDraftOfActiveExercise()
        session.current = currentProgram
    }

    private func scheduleAutosave() {
        guard session != nil else { return }
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            self?.saveSession()
        }
    }

    func undoEdit() {
        guard let previous = undoStack.popLast() else { return }
        isApplyingHistory = true
        redoStack.append(sourceCode)
        sourceCode = previous
        isApplyingHistory = false
    }

    func redoEdit() {
        guard let next = redoStack.popLast() else { return }
        isApplyingHistory = true
        undoStack.append(sourceCode)
        sourceCode = next
        isApplyingHistory = false
    }

    func requestFind() {
        showFindDialog = true
        showGoToLineDialog = false
    }

    func findNext(skipCurrent: Bool = true) {
        guard !findQuery.isEmpty else {
            findStatus = "Enter search text"
            return
        }
        var start = SourceFind.utf16Offset(line: cursorLine, column: cursorColumn, in: sourceCode)
        if skipCurrent {
            start += 1
        }
        guard let match = SourceFind.find(in: sourceCode, query: findQuery, startUTF16: start) else {
            findStatus = "Not found"
            statusMessage = "Not found"
            return
        }
        cursorLine = match.line
        cursorColumn = match.column
        editorCommand = .select(match.utf16Range)
        findStatus = "Found at line \(match.line)"
        statusMessage = ""
    }

    func replaceNext() {
        let query = findQuery
        guard !query.isEmpty else { return }
        let source = sourceCode
        let start = findCursor ?? SourceFind.utf16Offset(line: cursorLine, column: cursorColumn, in: source)
        if let match = SourceFind.find(in: source, query: query, startUTF16: start),
           let range = Range(match.utf16Range, in: source) {
            sourceCode.replaceSubrange(range, with: findReplaceText)
            findCursor = match.utf16Range.location + (findReplaceText as NSString).length
            let position = SourceCursor.position(in: sourceCode, location: findCursor ?? 0)
            cursorLine = position.line
            cursorColumn = position.column
            findStatus = "Replaced"
            findNext(skipCurrent: false)
        } else {
            findStatus = "Not found"
        }
    }

    func requestGoToLine() {
        goToLineText = "\(cursorLine)"
        showGoToLineDialog = true
        showFindDialog = false
    }

    func jumpToLine(_ line: Int) {
        let target = max(1, line)
        cursorLine = target
        cursorColumn = 1
        editorCommand = .goToLine(target)
        showGoToLineDialog = false
    }

    func jumpToError() {
        guard let line = lastErrorLine else { return }
        jumpToLine(line)
    }

    func handleShortcut(_ action: IDEAction) {
        switch action {
        case .run:
            stepMode = false
            runProgram()
        case .runImmediate:
            runImmediate()
        case .stop:
            stopProgram()
        case .step:
            stepProgram()
        case .continueRun:
            continueProgram()
        case .toggleBreakpoint:
            toggleBreakpointAtCursor()
        case .find:
            requestFind()
            openFind()
        case .findNext:
            findNext()
        case .help:
            showHelp = true
        case .survivalGuide:
            showSurvivalGuide = true
        case .clear:
            clearOutput()
        case .newFile:
            newFile()
        case .openFile:
            requestOpenFile()
        case .saveFile:
            requestSaveFile()
        case .saveAsFile:
            requestSaveAsFile()
        case .insertLineNumber:
            insertLineNumbers()
        case .openSamples:
            presentEditor()
            showProgramLibrary = true
        case .returnToEditor:
            returnToEditor()
        case .dismissWelcome:
            dismissWelcome(openSurvivalGuide: false)
        case .dismissWelcomeToGuide:
            dismissWelcome(openSurvivalGuide: true)
        case .about:
            showAbout = true
        case .undo:
            undoEdit()
        case .redo:
            redoEdit()
        case .goToLine:
            requestGoToLine()
        case .jumpToError:
            jumpToError()
        case .toggleOutput:
            showWelcome = false
            isOutputExpanded.toggle()
        case .largerText:
            changeTextSize(by: 2)
        case .smallerText:
            changeTextSize(by: -2)
        case .restorePrevious:
            restorePreviousProgram()
        case .checkExercise:
            Task { await checkExercise() }
        }
    }

    private func changeTextSize(by step: Double) {
        EditorFontSize.change(by: step, compact: UIScreen.main.traitCollection.horizontalSizeClass == .compact)
    }

    private func presentEditor() {
        showWelcome = false
        showRunOutput = false
        isOutputExpanded = false
    }

    private func dismissModalSheets() {
        showHelp = false
        showSurvivalGuide = false
        showProgramLibrary = false
        showAbout = false
    }

    private func finishRun() {
        refreshLiveOutput()
        isRunning = false
        lastErrorLine = interpreter.lastErrorLine
        if let error = interpreter.lastError {
            statusMessage = error == "Program stopped" ? "Stopped" : error
        }
        runTask = nil
    }

    /// Publishes text and picture only when they changed, so idle programs cost nothing.
    private func refreshLiveOutput() {
        let text = consoleOutput.buffer
        if text != outputText { outputText = text }

        let screen = interpreter.screen
        guard screen.isGraphicsMode else {
            if picture != nil { picture = nil }
            drawnRevision = nil
            return
        }
        let revision = screen.revision
        guard revision != drawnRevision else { return }
        drawnRevision = revision
        picture = ScreenPicture(screen.snapshot())
    }

    private func recordEdit(from oldValue: String) {
        findCursor = nil
        guard oldValue != sourceCode else { return }
        // The verdict was about the old answer. Keywords turning into capitals change nothing.
        if exerciseResult != nil, oldValue.caseInsensitiveCompare(sourceCode) != .orderedSame {
            exerciseResult = nil
        }
        scheduleAutosave()
        guard !isApplyingHistory else { return }
        undoStack.append(oldValue)
        if undoStack.count > 200 {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
    }

    private func replaceSource(_ text: String, markSaved: Bool, clearHistory: Bool) {
        findCursor = nil
        isApplyingHistory = true
        sourceCode = text
        isApplyingHistory = false
        if clearHistory {
            undoStack.removeAll()
            redoStack.removeAll()
        }
        if markSaved {
            savedSnapshot = sourceCode
        }
    }

    private func insertLineNumbers() {
        presentEditor()
        let lines = sourceCode.split(separator: "\n", omittingEmptySubsequences: false)
        var numbered: [String] = []
        var lineNum = 10
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                numbered.append("")
                continue
            }
            if trimmed.first?.isNumber == true {
                numbered.append(String(line))
            } else {
                numbered.append("\(lineNum) \(line)")
                lineNum += 10
            }
        }
        sourceCode = numbered.joined(separator: "\n")
    }
}

enum IDEAction: String {
    case run
    case stop
    case runImmediate
    case step
    case continueRun
    case toggleBreakpoint
    case find
    case findNext
    case help
    case survivalGuide
    case clear
    case newFile
    case openFile
    case saveFile
    case saveAsFile
    case insertLineNumber
    case openSamples
    case returnToEditor
    case dismissWelcome
    case dismissWelcomeToGuide
    case about
    case undo
    case redo
    case goToLine
    case jumpToError
    case toggleOutput
    case largerText
    case smallerText
    case restorePrevious
    case checkExercise
}

extension IDEViewModel: QBInputHandler {
    nonisolated func prompt(_ text: String) async throws -> String {
        await withCheckedContinuation { continuation in
            Task { @MainActor in
                self.inputContinuation = continuation
                self.inputPromptText = text
                self.inputPromptValue = ""
                self.showInputPrompt = true
                self.showRunOutput = true
                self.statusMessage = "INPUT: \(text)"
            }
        }
    }
}
