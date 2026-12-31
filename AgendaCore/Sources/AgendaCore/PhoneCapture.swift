import Foundation

/// Turns a reminder made on the iPhone (typed, or dictated to Siri) into a filed task.
/// Nothing is silently guessed: whatever the text doesn't say outright marks the task for review.
public enum PhoneCapture {
    public struct Course: Equatable, Sendable {
        public var tag: String
        public var name: String
        public init(tag: String, name: String) { self.tag = tag; self.name = name }
    }

    public struct Result: Equatable, Sendable {
        public var title: String
        public var tag: String?
        /// Start of the due day, or the exact moment when `hasTime`. Nil when the text names none.
        public var dueDate: Date?
        public var hasTime: Bool
        public var priority: Int
        public var needsReview: Bool
    }

    /// Dictation writes the sign as a word: "taller hashtag so", "taller numeral so".
    private static let spokenSigns: Set<String> = ["hashtag", "numeral", "#"]

    /// - Parameters:
    ///   - hasDue: the reminder already has a date (Siri understood it), so date words stay in the title.
    ///   - capturedAt: when the reminder was made. "Tomorrow" counts from then, not from when the Mac reads it.
    public static func read(_ text: String, hasDue: Bool, courses: [Course], capturedAt: Date, math: CalendarMath = CalendarMath()) -> Result {
        let known = Set(courses.map(\.tag))
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var tag: String?
        var priority = 0

        // An explicit #course, typed or spoken.
        for index in words.indices {
            if words[index].hasPrefix("#"), words[index].count > 1 {
                let candidate = TagSuggester.normalize(words[index])
                guard known.contains(candidate) else { continue }
                tag = candidate
                words.remove(at: index)
                break
            }
            if spokenSigns.contains(words[index].lowercased()), index + 1 < words.count {
                let candidate = TagSuggester.normalize(words[index + 1])
                guard known.contains(candidate) else { continue }
                tag = candidate
                words.removeSubrange(index...(index + 1))
                break
            }
        }
        for word in words where word.allSatisfy({ $0 == "!" }) { priority = max(priority, min(word.count, 2)) }
        words.removeAll { $0.allSatisfy { $0 == "!" } }

        var title = words.joined(separator: " ")
        var due: Date?
        var hasTime = false
        if !hasDue {
            let parsed = QuickAddParser(math: math, now: capturedAt).parse(title, knownTags: [])
            due = parsed.dueDate
            hasTime = parsed.hasTime
            if due != nil { title = parsed.title }
        }

        let isExplicit = tag != nil
        if tag == nil { tag = mentionedCourse(in: words, courses: courses) }
        if title.isEmpty { title = courses.first { $0.tag == tag }?.name ?? text.trimmingCharacters(in: .whitespacesAndNewlines) }

        // Without an explicit course: a guessed course, a date read from words, or no date at all need a look.
        let needsReview = !isExplicit && (tag != nil || due != nil || !hasDue)
        return Result(title: title, tag: tag, dueDate: due, hasTime: hasTime, priority: priority, needsReview: needsReview)
    }

    /// A course named in plain words: its full name, or its tag written as an acronym ("BD") or long enough
    /// not to be an ordinary word. Lowercase "si" or "so" never counts.
    private static func mentionedCourse(in words: [String], courses: [Course]) -> String? {
        let normalized = words.map(TagSuggester.normalize)
        let sentence = " " + normalized.joined(separator: " ") + " "
        let shouting = words.count > 1 && words.allSatisfy { $0 == $0.uppercased() }
        for course in courses {
            let name = course.name.split(whereSeparator: \.isWhitespace).map { TagSuggester.normalize(String($0)) }.joined(separator: " ")
            if name.count >= 4, sentence.contains(" \(name) ") { return course.tag }
        }
        for course in courses {
            for (index, word) in normalized.enumerated() where word == course.tag {
                let isAcronym = !shouting && word.contains(where: \.isLetter) && words[index] == words[index].uppercased()
                if word.count >= 4 || (word.count >= 2 && isAcronym) { return course.tag }
            }
        }
        return nil
    }
}
