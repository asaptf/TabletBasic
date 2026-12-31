import Foundation
import QBEngine

struct ExerciseResult: Equatable {
    let passed: Bool
    /// What to tell the learner: praise, or the first difference that was found.
    let message: String
    /// The program stopped with an error, so there is no answer to compare.
    var isError = false
    var errorLine: Int?
    /// What the program did in the run the message is about.
    var printed = ""
    var screen: ScreenSnapshot?
}

/// Runs a learner's program against every case of an exercise.
enum ExerciseChecker {
    /// Enough for any exercise here, and small enough to stop an endless loop quickly.
    private static let stepLimit = 200_000

    static func check(_ source: String, for exercise: Exercise) async -> ExerciseResult {
        let program = BasicSourceNormalizer.normalize(source)
        var printed = ""
        var screen: ScreenSnapshot?

        /// Adds what the learner's program did to the verdict.
        func report(_ result: ExerciseResult) -> ExerciseResult {
            var result = result
            result.printed = printed
            result.screen = screen
            return result
        }

        for testCase in exercise.cases {
            let interpreter = QBInterpreter()
            let output = AnswerRecorder()
            let input = ScriptedInput(testCase.inputs)
            interpreter.output = output
            interpreter.input = input
            interpreter.executor.stepLimit = stepLimit
            interpreter.executor.isSleepEnabled = false
            await interpreter.run(program)
            printed = output.text
            screen = interpreter.screen.isGraphicsMode ? interpreter.screen.snapshot() : nil

            if input.ranOut {
                return report(failure("the program asked for INPUT more often than expected.", testCase))
            }
            if let error = interpreter.lastError {
                return report(ExerciseResult(
                    passed: false,
                    message: error,
                    isError: true,
                    errorLine: interpreter.lastErrorLine
                ))
            }
            if let problem = problem(in: testCase.expected, printed: output.text, screen: interpreter.screen) {
                return report(failure(problem, testCase))
            }
        }

        // Checked last: a wrong answer is the more useful thing to hear about first.
        if let word = missingWord(in: program, required: exercise.requiredWords) {
            return report(ExerciseResult(
                passed: false,
                message: "The result is right. Now solve it with \(word), the topic of this chapter."
            ))
        }
        return report(ExerciseResult(passed: true, message: "Correct! Exercise solved."))
    }

    private static func failure(_ problem: String, _ testCase: ExerciseCase) -> ExerciseResult {
        guard !testCase.inputs.isEmpty else {
            return ExerciseResult(passed: false, message: problem.prefix(1).uppercased() + problem.dropFirst())
        }
        let typed = testCase.inputs.joined(separator: ", ")
        return ExerciseResult(passed: false, message: "When I type \(typed): \(problem)")
    }

    private static func problem(in expectation: Expectation, printed: String, screen: ScreenBuffer) -> String? {
        let lines = printed
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        switch expectation {
        case .lines(let expected):
            for (index, wanted) in expected.enumerated() {
                guard index < lines.count else {
                    return lines.isEmpty
                        ? "nothing was printed, but I expected \"\(wanted)\"."
                        : "output line \(index + 1) is missing. I expected \"\(wanted)\"."
                }
                if comparable(lines[index]) != comparable(wanted) {
                    return "output line \(index + 1) is \"\(lines[index])\", but I expected \"\(wanted)\"."
                }
            }
            if lines.count > expected.count {
                return "there is an extra line: \"\(lines[expected.count])\"."
            }
            return nil

        case .randomNumbers(let count, let range):
            guard lines.count == count else {
                return "I expected \(count) lines, but got \(lines.count)."
            }
            for line in lines {
                guard let number = Int(line), range.contains(number) else {
                    return "\"\(line)\" is not a whole number from \(range.lowerBound) to \(range.upperBound)."
                }
            }
            return Set(lines).count > 1 ? nil : "every number is the same, so it is not random."

        case .pixels(let checks):
            guard screen.isGraphicsMode else { return "the program needs SCREEN 13 to draw." }
            for check in checks {
                let color = screen.point(x: check.x, y: check.y)
                if color != check.color {
                    return "the point (\(check.x), \(check.y)) has color \(color), but I expected \(check.color)."
                }
            }
            return nil
        }
    }

    private static func comparable(_ line: String) -> String {
        line.filter { !$0.isWhitespace }.lowercased()
    }

    /// Looks for words in the code only, not in comments or quoted text.
    private static func missingWord(in program: String, required: [String]) -> String? {
        var words: [String: Int] = [:]
        for line in program.split(separator: "\n") {
            for word in codeWords(in: line) {
                words[word, default: 0] += 1
            }
        }
        for (word, count) in Dictionary(grouping: required, by: { $0 }).mapValues(\.count)
        where words[word, default: 0] < count {
            return count > 1 ? "\(word) (\(count) times)" : word
        }
        return nil
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || "$%_".contains(character)
    }

    private static func codeWords(in line: Substring) -> [String] {
        var words: [String] = []
        var index = line.startIndex
        while index < line.endIndex, !Lexer.startsComment(line[index]) {
            var next = line.index(after: index)
            if Lexer.startsString(line[index]) {
                next = Lexer.endOfString(in: line, from: index)
            } else if isWordCharacter(line[index]) {
                next = line[index...].firstIndex { !isWordCharacter($0) } ?? line.endIndex
                words.append(line[index..<next].uppercased())
            }
            index = next
        }
        if let comment = words.firstIndex(of: "REM") { words.removeSubrange(comment...) }
        return words
    }
}

/// Keeps what the program prints and leaves out INPUT questions and answers.
private final class AnswerRecorder: QBOutputHandler, @unchecked Sendable {
    private let console = ConsoleOutputHandler()

    var text: String { console.buffer }

    func write(_ text: String) { console.write(text) }
    func writeLine(_ text: String) { console.writeLine(text) }
    func clear() { console.clear() }
    func beep() {}
    func echoInput(prompt: String, response: String) {}
}

private final class ScriptedInput: QBInputHandler, @unchecked Sendable {
    struct RanOut: LocalizedError {
        var errorDescription: String? { "No more input" }
    }

    private let lock = NSLock()
    private var answers: [String]
    private var askedTooOften = false

    init(_ answers: [String]) { self.answers = answers }

    var ranOut: Bool { lock.withLock { askedTooOften } }

    func prompt(_ text: String) async throws -> String {
        try lock.withLock {
            guard !answers.isEmpty else {
                askedTooOften = true
                throw RanOut()
            }
            return answers.removeFirst()
        }
    }
}
