import Foundation

enum SwipeDirection: String, CaseIterable {
    case left
    case right
    case up
    case down

    var title: String { "Swipe \(rawValue.capitalized)" }
}

struct SwipeSettings: Equatable {
    static let distanceRange: ClosedRange<Float> = 0.04...0.25
    static let angleRange: ClosedRange<Float> = 20...45

    var enabled = true
    /// How far the fingers must travel, as a fraction of the trackpad's height.
    var distance: Float = 0.10
    /// How far off the horizontal or vertical a swipe may lean, in degrees.
    var angle: Float = 35
}

enum SwipeEvent: Equatable {
    case swipe(SwipeDirection)
    /// Four fingers were down but nothing fired; the text says why.
    case missed(String)
}

/// Turns one trackpad's contact frames into four-finger swipes. A swipe fires as soon as it has
/// travelled far enough, without waiting for the fingers to lift, and only once per touch-down.
struct SwipeRecognizer {
    struct Contact {
        let identifier: Int32
        let x: Float
        let y: Float
    }

    static let fingerCount = 4
    /// Fingers never land in the same frame. Movement this soon after the first one still counts.
    private static let landingTime = 0.15
    /// A longer silence than this means the end of the previous gesture was never delivered.
    private static let staleTime = 0.5
    /// Positions are fractions of each side, so x is scaled to make both directions the same length.
    private static let aspectRatio: Float = 1.55

    private var startTime: Double?
    private var lastTime = 0.0
    private var previous: [Int32: (x: Float, y: Float)] = [:]
    private var travelX: Float = 0
    private var travelY: Float = 0
    /// True once all four fingers have been down together.
    private var armed = false
    /// True once this touch-down has fired or been ruled out.
    private var done = false

    mutating func update(_ contacts: [Contact], timestamp: Double, settings: SwipeSettings) -> SwipeEvent? {
        if startTime != nil, timestamp - lastTime > Self.staleTime { self = SwipeRecognizer() }
        lastTime = timestamp

        // Down to one finger, the swipe is over even if that one stays resting on the pad.
        if contacts.isEmpty || (contacts.count == 1 && (armed || done)) {
            let event = armed && !done ? SwipeEvent.missed(missReason(settings)) : nil
            self = SwipeRecognizer()
            return event
        }
        guard !done else { return nil }
        let start = startTime ?? timestamp
        startTime = start

        if contacts.count > Self.fingerCount {
            done = true
            return .missed("\(contacts.count) contacts on the trackpad, expected \(Self.fingerCount)")
        }

        // Averaging frame-to-frame movement, not distance from a starting point, means a finger
        // that drops out and comes back under a new identifier doesn't disturb the total.
        var deltaX: Float = 0
        var deltaY: Float = 0
        var matched: Float = 0
        for contact in contacts {
            guard let last = previous[contact.identifier] else { continue }
            deltaX += contact.x - last.x
            deltaY += contact.y - last.y
            matched += 1
        }
        if matched > 0 {
            travelX += deltaX / matched * Self.aspectRatio
            travelY += deltaY / matched
        }
        previous = Dictionary(contacts.map { ($0.identifier, (x: $0.x, y: $0.y)) }, uniquingKeysWith: { $1 })

        if contacts.count == Self.fingerCount, !armed {
            armed = true
            // The earlier fingers were doing something else, such as moving the pointer.
            if timestamp - start > Self.landingTime {
                travelX = 0
                travelY = 0
            }
        }

        guard armed, let direction = direction(settings) else { return nil }
        done = true
        return .swipe(direction)
    }

    private func direction(_ settings: SwipeSettings) -> SwipeDirection? {
        let major = max(abs(travelX), abs(travelY))
        let minor = min(abs(travelX), abs(travelY))
        guard major >= settings.distance, minor <= major * tan(settings.angle * .pi / 180) else { return nil }
        if abs(travelX) > abs(travelY) {
            return travelX < 0 ? .left : .right
        }
        return travelY < 0 ? .down : .up
    }

    private func missReason(_ settings: SwipeSettings) -> String {
        let major = max(abs(travelX), abs(travelY))
        if major < settings.distance {
            return String(format: "Too short: moved %.0f%%, needs %.0f%%", major * 100, settings.distance * 100)
        }
        return "Too diagonal: raise the diagonal tolerance"
    }
}

/// Keeps the scrolling that a multi-finger swipe produces away from apps, where browsers would
/// take it as a swipe back or forward. Fingers land and lift unevenly, so two of them can
/// scroll at either end of a swipe.
struct ScrollFilter {
    enum Verdict: Equatable {
        case pass
        case drop
        /// The app saw this scroll begin, so it has to be told it's over.
        case cancel
    }

    // Values of the phase field on a scroll event. Momentum uses its own field.
    private static let began: Int64 = 1
    private static let ended: Int64 = 4
    private static let cancelled: Int64 = 8
    private static let mayBegin: Int64 = 128

    /// The app has a scroll gesture open.
    private var open = false
    /// The rest of this gesture, momentum included, is being withheld.
    private var blocking = false

    mutating func filter(phase: Int64, momentumPhase: Int64, multiFinger: Bool) -> Verdict {
        // Mouse wheels and our own auto-scroll have no phases.
        guard phase != 0 || momentumPhase != 0 else { return .pass }
        if multiFinger {
            blocking = true
            guard open else { return .drop }
            open = false
            return .cancel
        }
        if phase == Self.began || phase == Self.mayBegin {
            blocking = false
            open = true
        }
        if blocking { return .drop }
        if phase == Self.ended || phase == Self.cancelled { open = false }
        return .pass
    }
}
