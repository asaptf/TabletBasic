import Foundation

/// A program as it was left in the editor.
struct SavedProgram: Codable, Equatable {
    var name: String
    var source: String
    var savedSource: String
    var bookmark: Data?
    var exerciseID: String?
}

/// Keeps the open program between launches, plus unsaved programs that were replaced.
struct SessionStore {
    private static let currentKey = "tabletbasic.session.current"
    private static let replacedKey = "tabletbasic.session.replaced"
    private static let maximumReplaced = 10

    var defaults: UserDefaults = .standard

    var current: SavedProgram? {
        get { load(Self.currentKey) }
        nonmutating set { save(newValue, Self.currentKey) }
    }

    var replaced: [SavedProgram] {
        get { load(Self.replacedKey) ?? [] }
        nonmutating set { save(Array(newValue.suffix(Self.maximumReplaced)), Self.replacedKey) }
    }

    private func load<Value: Decodable>(_ key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private func save<Value: Encodable>(_ value: Value?, _ key: String) {
        defaults.set(value.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }
}
