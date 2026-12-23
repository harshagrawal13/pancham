import Foundation

/// Walks a timeline's events in order as time passes, round after round when it loops.
struct EventCursor<Action> {
    typealias Event = (time: Double, action: Action)

    private let events: [Event]
    private let duration: Double
    private let loops: Bool
    private var index: Int
    /// When the current round began. Moved on by whole rounds, so that rounds never drift off the beat.
    private var roundStart: Double

    /// Time 0 falls `offset` seconds into the timeline.
    init(_ events: [Event], duration: Double, loops: Bool, from offset: Double) {
        self.events = events
        self.duration = duration
        self.loops = loops && duration > 0
        // An event at the offset itself counts, whichever way the two were rounded.
        index = events.firstIndex { $0.time >= offset - 1e-6 } ?? events.count
        roundStart = -offset
    }

    /// Hands over every event due by `now` that hasn't been yet, with the time each one falls at.
    mutating func advance(to now: Double, _ body: (Action, Double) -> Void) {
        while true {
            while index < events.count, roundStart + events[index].time <= now {
                body(events[index].action, roundStart + events[index].time)
                index += 1
            }
            guard loops, index == events.count, roundStart + duration <= now else { return }
            roundStart += duration
            index = 0
        }
    }

    func isFinished(at now: Double) -> Bool {
        !loops && index == events.count && roundStart + duration <= now
    }
}
