import Foundation

/// Walks a timeline's events in order as time passes.
struct EventCursor<Action> {
    typealias Event = (time: Double, action: Action)

    private let events: [Event]
    private let duration: Double
    private var index: Int
    /// When the timeline's start fell, or would have.
    private let start: Double

    /// Time 0 falls `offset` seconds into the timeline.
    init(_ events: [Event], duration: Double, from offset: Double) {
        self.events = events
        self.duration = duration
        // An event at the offset itself counts, whichever way the two were rounded.
        index = events.firstIndex { $0.time >= offset - 1e-6 } ?? events.count
        start = -offset
    }

    /// Hands over every event due by `now` that hasn't been yet, with the time each one falls at.
    mutating func advance(to now: Double, _ body: (Action, Double) -> Void) {
        while index < events.count, start + events[index].time <= now {
            body(events[index].action, start + events[index].time)
            index += 1
        }
    }

    func isFinished(at now: Double) -> Bool {
        index == events.count && start + duration <= now
    }
}
