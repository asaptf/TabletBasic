import Foundation

public protocol QBInputHandler: AnyObject, Sendable {
    func prompt(_ text: String) async throws -> String
}

public protocol QBOutputHandler: AnyObject, Sendable {
    func write(_ text: String)
    func writeLine(_ text: String)
    func clear()
    func beep()
    /// Shows a finished INPUT: the question and what the user typed.
    func echoInput(prompt: String, response: String)
}

public extension QBOutputHandler {
    func echoInput(prompt: String, response: String) {
        writeLine(prompt + response)
    }
}

/// Collects program output. The interpreter writes from its own thread, so access is locked.
public final class ConsoleOutputHandler: QBOutputHandler, @unchecked Sendable {
    /// Long-running programs keep only their latest output, like a scrolling screen.
    private static let maximumLength = 200_000

    private let lock = NSLock()
    private var text = ""

    public init() {}

    public var buffer: String { lock.withLock { text } }

    public func write(_ newText: String) {
        lock.withLock {
            text += newText
            if text.utf8.count > Self.maximumLength {
                text = String(text.suffix(Self.maximumLength / 2))
            }
        }
    }

    public func writeLine(_ text: String) {
        write(text + "\n")
    }

    public func clear() {
        lock.withLock { text = "" }
    }

    public func beep() {}
}
