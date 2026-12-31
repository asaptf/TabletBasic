import Foundation

public enum QBError: Error, Equatable, Sendable, LocalizedError {
    case syntax(String)
    case runtime(String)
    case endProgram
    case stopProgram
    case exitSub
    case exitFunction
    case programStopped

    public var errorDescription: String? {
        switch self {
        case .syntax(let message): return "Syntax error: \(message)"
        case .runtime(let message): return "Runtime error: \(message)"
        case .endProgram: return "END"
        case .stopProgram: return "STOP"
        case .exitSub: return nil
        case .exitFunction: return nil
        case .programStopped: return "Program stopped"
        }
    }
}
