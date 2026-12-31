import Foundation

/// Remembers which chapters were opened, which exercises were solved, and unfinished answers.
struct LessonProgressStore {
    /// Chapters marked done by versions before 1.2, when no exercise had to be solved.
    static let openedKey = "tabletbasic.completedLessonIDs"
    static let solvedKey = "tabletbasic.solvedExerciseIDs"
    static let draftsKey = "tabletbasic.exerciseDrafts"

    var defaults: UserDefaults = .standard

    var openedIDs: Set<String> { Set(defaults.stringArray(forKey: Self.openedKey) ?? []) }
    var solvedIDs: Set<String> { Set(defaults.stringArray(forKey: Self.solvedKey) ?? []) }

    /// The first chapter whose exercise is not solved yet.
    var nextLesson: Lesson? {
        let solved = solvedIDs
        return LessonCatalog.all.first { !solved.contains($0.id) }
    }

    func markOpened(_ id: String) { insert(id, forKey: Self.openedKey) }
    func markSolved(_ id: String) { insert(id, forKey: Self.solvedKey) }

    func draft(for id: String) -> String? { drafts[id] }

    func saveDraft(_ source: String?, for id: String) {
        var all = drafts
        all[id] = source
        defaults.set(all, forKey: Self.draftsKey)
    }

    private var drafts: [String: String] {
        defaults.dictionary(forKey: Self.draftsKey) as? [String: String] ?? [:]
    }

    private func insert(_ id: String, forKey key: String) {
        var ids = Set(defaults.stringArray(forKey: key) ?? [])
        ids.insert(id)
        defaults.set(ids.sorted(), forKey: key)
    }
}
