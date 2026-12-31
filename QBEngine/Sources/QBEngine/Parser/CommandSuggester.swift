import Foundation

/// Finds the statement a mistyped word was probably meant to be.
enum CommandSuggester {
    private static let commands = [
        "BEEP", "CALL", "CIRCLE", "CLOSE", "CLS", "COLOR", "CONST", "DATA", "DECLARE", "DIM", "DO", "DRAW",
        "ELSE", "ELSEIF", "END", "EXIT", "FOR", "GOSUB", "GOTO", "IF", "INPUT", "LET", "LINE", "LOCATE",
        "LOOP", "NEXT", "OPEN", "PAINT", "PALETTE", "PRINT", "PSET", "RANDOMIZE", "READ", "RESTORE",
        "RETURN", "SCREEN", "SELECT", "SHARED", "SLEEP", "STOP", "SWAP", "WEND", "WHILE", "WINDOW"
    ]

    static func closest(to word: String) -> String? {
        let word = Array(word.uppercased())
        guard word.count >= 3 else { return nil }
        let limit = word.count <= 4 ? 1 : 2
        return commands
            .map { (command: $0, distance: distance(word, Array($0))) }
            .filter { $0.distance <= limit }
            .min { $0.distance < $1.distance }?
            .command
    }

    /// Edit distance that also counts swapping two neighbouring letters as one step (PIRNT → PRINT).
    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var rows = [Array(0...b.count)]
        for i in 1...a.count {
            var row = [i]
            for j in 1...b.count {
                var best = min(rows[i - 1][j] + 1, row[j - 1] + 1, rows[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    best = min(best, rows[i - 2][j - 2] + 1)
                }
                row.append(best)
            }
            rows.append(row)
        }
        return rows[a.count][b.count]
    }
}
