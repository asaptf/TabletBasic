import Foundation

struct Lesson: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let description: String
    /// A finished program that shows the topic. The task to solve is in `exercise`.
    let exampleCode: String
    let hints: [String]
    let chapter: Int
    let relatedSamples: [String]
}
