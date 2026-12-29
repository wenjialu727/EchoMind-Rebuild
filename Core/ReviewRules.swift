import Foundation

struct StudyDay: Comparable, Sendable {
    private let civilDate: Date
    // Project the observed local date onto a UTC calendar. Never add 24 h to a local instant.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    init(_ instant: Date, zone: TimeZone) {
        let local = instant.addingTimeInterval(TimeInterval(zone.secondsFromGMT(for: instant)))
        civilDate = Self.calendar.startOfDay(for: local)
    }

    func adding(days: Int) -> Self? {
        Self.calendar.date(byAdding: .day, value: days, to: civilDate).map { Self($0, zone: .gmt) }
    }
    var ledgerKey: String {
        let date = Self.calendar.dateComponents([.year,.month,.day], from: civilDate)
        return String(format: "%04d-%02d-%02d", date.year ?? 0, date.month ?? 0, date.day ?? 0)
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.civilDate < rhs.civilDate }
}

struct ReviewCard: Equatable, Sendable {
    let order: Int
    var level = 0
    var last: StudyDay?
    var due: StudyDay?
    var rotation = 0
    var paused = false
}

struct ReviewTotals: Equatable, Sendable {
    var completed = 0
    var used = 0
    var right = 0
    var fixed = 0
    var corrected = 0
    var selfRated = 0
}

struct ReviewState: Equatable, Sendable {
    enum Decision { case applied, replay, blocked }
    enum Stage { case active, feedback, readOnly, expired }
    enum Mode { case choice, hiddenRecall, revealedRecall }

    let day: StudyDay
    private(set) var totals: ReviewTotals
    var cards: [String: ReviewCard] = [:]

    struct Attempt: Equatable, Sendable {
        let card: String
        let correct: Bool
        var correction: Bool?
        var invalidated = false
    }

    // Facts supplied by one day's transaction. Anonymous totals may exceed surviving details.
    private(set) var attempts: [String: Attempt]
    init(day: StudyDay, totals: ReviewTotals = ReviewTotals(), attempts: [String: Attempt] = [:]) {
        self.attempts = attempts
        self.day = day
        self.totals = totals
    }

    private var validTotals: Bool {
        (0...5).contains(totals.used) && totals.used <= totals.completed
            && totals.completed >= attempts.count && totals.completed < Int.max
            && (0...totals.completed).contains(totals.right)
            && (0...totals.completed).contains(totals.selfRated)
            && (0...(totals.completed - totals.right)).contains(totals.corrected)
            && (0...totals.corrected).contains(totals.fixed)
    }

    private func eligible(_ card: ReviewCard) -> Bool {
        guard !card.paused, (0...5).contains(card.level),
              card.rotation >= 0, card.rotation < Int.max else { return false }
        if let last = card.last {
            guard let due = card.due else { return false }
            return card.rotation > 0 && last < day && due > last && due <= day
        }
        return card.rotation == 0 && card.level == 0 && card.due == nil && totals.used < 5
    }

    /// Caller resumes a valid active session before asking for a new queue.
    var queue: [String] {
        guard validTotals else { return [] }
        let answered = Set(attempts.values.map(\.card))
        let candidates = cards.filter { !answered.contains($0.key) && eligible($0.value) }
        let sorted = candidates.sorted { left, right in
            switch (left.value.due, right.value.due) {
            case let (a?, b?) where a != b: return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return (left.value.order, left.key) < (right.value.order, right.key)
            }
        }
        let dueCount = sorted.prefix { $0.value.due != nil }.count
        return sorted.prefix(dueCount + 5 - totals.used).map(\.key)
    }

    func resume(_ question: String, on now: StudyDay) -> Stage {
        guard let fact = attempts[question] else { return now == day ? .active : .expired }
        return now == day && !fact.invalidated ? .feedback : .readOnly
    }

    /// The adapter verifies the session, frozen options and revision inside its write transaction.
    mutating func answer(_ question: String, card id: String, on now: StudyDay, correct: Bool, mode: Mode = .choice) -> Decision {
        if let fact = attempts[question] { return fact.card == id ? .replay : .blocked }
        guard mode != .hiddenRecall, !question.isEmpty, !id.isEmpty, day == now, validTotals,
              !attempts.values.contains(where: { $0.card == id }),
              var card = cards[id], eligible(card) else { return .blocked }

        let level = correct ? min(5, card.level + 1) : 0
        let interval = [1, 1, 3, 7, 14, 30][level]
        guard let due = day.adding(days: interval) else { return .blocked }

        if card.last == nil { totals.used += 1 }
        totals.completed += 1
        if mode == .revealedRecall { totals.selfRated += 1 }
        if correct { totals.right += 1 }
        card.level = level
        card.last = day
        card.due = due
        card.rotation += 1
        cards[id] = card
        attempts[question] = Attempt(card: id, correct: correct)
        return .applied
    }

    mutating func correct(_ question: String, on now: StudyDay, success: Bool) -> Decision {
        guard var fact = attempts[question], !fact.invalidated, !fact.correct, day == now,
              validTotals, let card = cards[fact.card], !card.paused, card.last == day
        else { return .blocked }
        guard fact.correction == nil else { return .replay }
        guard totals.corrected < totals.completed - totals.right else { return .blocked }
        fact.correction = success
        totals.corrected += 1
        attempts[question] = fact
        if success { totals.fixed += 1 }
        return .applied
    }
}
