import CoreGraphics
import Vision

/// The hand shapes Mudra knows. The raw value is the key in the settings file.
enum Pose: String, CaseIterable, Identifiable {
    case openPalm, peace, thumbsUp, horns, thumbsDown, littleFinger, indexFinger

    var id: String { rawValue }

    var name: String {
        switch self {
        case .openPalm: return "Open Palm"
        case .thumbsUp: return "Thumbs Up"
        case .peace: return "Peace Sign"
        case .horns: return "Horns"
        case .thumbsDown: return "Thumbs Down"
        case .littleFinger: return "Little Finger"
        case .indexFinger: return "Index Finger"
        }
    }

    var howTo: String {
        switch self {
        case .openPalm: return "All five fingers up and spread, palm to the camera"
        case .thumbsUp: return "A fist with the thumb pointing straight up"
        case .peace: return "Index and middle finger up in a V, the others folded, palm to the camera"
        case .horns: return "Index and little finger up, the middle two folded, palm to the camera"
        case .thumbsDown: return "A fist with the thumb pointing straight down"
        case .littleFinger: return "Little finger straight up, the other three folded, palm to the camera"
        case .indexFinger: return "Index finger straight up, the other three folded, palm to the camera"
        }
    }
}

/// What one analysed frame says about one hand.
struct HandReading {
    let pose: Pose?
    /// Vision's guess at which hand it is; nil when it cannot tell.
    let isLeft: Bool?
    let wrist: CGPoint
    /// Wrist-to-knuckle length in frame heights: the unit every threshold is in.
    let palm: CGFloat
    /// Which way round the knuckles run, seen from the camera: positive when the index knuckle
    /// is clockwise of the little one about the wrist. It flips when the hand is turned over.
    let turn: CGFloat
    /// Index to little finger as the rule saw them: u for up, c for curled, ? for neither. For the eval replay.
    let fingers: String
}

/// One hand as Vision gave it: for each joint its x and y (0...1 of the frame) and its confidence.
/// The recorder saves these and the replay reads them back, so both go through the same rules.
struct HandSample: Codable {
    /// "l", "r" or "?".
    let c: String
    let j: [String: [Double]]
    /// Vision's confidence that this is a hand at all. Recordings from before it was saved have none.
    let p: Double?

    init?(_ hand: VNHumanHandPoseObservation) {
        guard let points = try? hand.recognizedPoints(.all) else { return nil }
        c = hand.chirality == .left ? "l" : hand.chirality == .right ? "r" : "?"
        var joints: [String: [Double]] = [:]
        for (name, point) in points {
            joints[name.rawValue.rawValue] = [Double(point.location.x), Double(point.location.y), Double(point.confidence)]
        }
        j = joints
        p = Double(hand.confidence)
    }
}

/// Turns Vision's 21 hand points into a pose. Every threshold is in palm lengths.
enum HandReader {
    private typealias Joint = VNHumanHandPoseObservation.JointName

    private static let fingers: [(tip: Joint, pip: Joint, mcp: Joint, minLength: CGFloat)] = [
        (.indexTip, .indexPIP, .indexMCP, 0.55),
        (.middleTip, .middlePIP, .middleMCP, 0.55),
        (.ringTip, .ringPIP, .ringMCP, 0.55),
        (.littleTip, .littlePIP, .littleMCP, 0.42),
    ]

    /// Smallest hand that counts, as wrist-to-knuckle length over frame height.
    private static let minPalm: CGFloat = 0.06
    /// Smallest gap between neighbouring raised fingertips.
    private static let minSpread: CGFloat = 0.2
    /// Open palm: smallest thumb-tip distance from the index knuckle.
    private static let minThumb: CGFloat = 0.45
    /// A folded finger's tip is nearer its knuckle than this.
    private static let curledLength: CGFloat = 0.5
    /// Thumbs up and down: how far the thumb tip must clear the rest of the hand.
    private static let thumbClearance: CGFloat = 0.25
    /// Open palm and peace sign: how squarely the palm must face the camera, as the knuckles' spread about the
    /// wrist over the palm's length squared. Measured on 2026-12-17 over a day's 209 fires: a hand held up to
    /// the camera gave 0.47 to 0.9 on its palm side; the fires marked wrong were a left hand at the keyboard,
    /// seen edge on (under 0.2) or from the back.
    private static let minFacing: CGFloat = 0.3
    /// A raised finger longer than this is a hand lying flat and pointing at the camera, its palm foreshortened.
    /// The same day: raised fingers ran 0.55 to 1.1 palms in a hand held up, and up to 1.8 in one at the keyboard.
    private static let maxFinger: CGFloat = 1.2
    /// Horns and little finger: how far a raised finger may lean from straight up, as sideways travel over
    /// upward travel (0.84 is 40°). Measured on 2026-12-17: shown on purpose they leaned up to 21°; the same
    /// finger patterns in a hand at rest near the face leaned 16° to 81°, most of them over 38°.
    private static let maxLean: CGFloat = 0.84
    /// Little finger: its shortest length. On purpose it measured 0.77 to 0.88 palms, at rest 0.43 to 0.65.
    private static let littleLength: CGFloat = 0.7
    /// Index finger: a hand points with it all day, so it has to stand straighter and at full length. Over the
    /// same day one finger was held out, palm side, 33 times unasked; leaning at most 25° (0.47) and at least
    /// 0.75 palms long, twice. On purpose it leaned 8° to 10° and measured 0.85 to 0.93.
    private static let indexLean: CGFloat = 0.47
    private static let indexLength: CGFloat = 0.75
    /// Thumbs up and down: shortest thumb from its middle joint to its tip.
    private static let thumbLength: CGFloat = 0.35

    private enum Finger {
        case up(CGPoint), curled, unclear
    }

    static func read(_ hand: HandSample, aspect: CGFloat) -> HandReading? {
        // Vision gives 0...1 on both axes; scale x so distances are in frame heights.
        func point(_ joint: Joint) -> CGPoint? {
            guard let p = hand.j[joint.rawValue.rawValue], p.count == 3, Float(p[2]) > 0.4 else { return nil }
            return CGPoint(x: CGFloat(p[0]) * aspect, y: CGFloat(p[1]))
        }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

        guard let wrist = point(.wrist), let knuckle = point(.middleMCP) else { return nil }
        let palm = distance(wrist, knuckle)
        guard palm >= minPalm else { return nil }

        let states: [Finger] = fingers.map { finger in
            guard let tip = point(finger.tip), let pip = point(finger.pip), let mcp = point(finger.mcp) else { return .unclear }
            let straight = distance(wrist, tip) > distance(wrist, pip) * 1.15 && distance(mcp, tip) > palm * finger.minLength
            if straight { return tip.y > mcp.y && distance(mcp, tip) <= palm * maxFinger ? .up(tip) : .unclear }
            if distance(mcp, tip) < palm * curledLength || distance(wrist, tip) < distance(wrist, pip) { return .curled }
            return .unclear
        }
        func up(_ index: Int) -> CGPoint? {
            if case .up(let tip) = states[index] { return tip }
            return nil
        }
        func curled(_ index: Int) -> Bool {
            if case .curled = states[index] { return true }
            return false
        }

        let isLeft: Bool? = hand.c == "l" ? true : hand.c == "r" ? false : nil
        var turn: CGFloat = 0
        if let index = point(.indexMCP), let little = point(.littleMCP) {
            turn = (index.x - wrist.x) * (little.y - wrist.y) - (index.y - wrist.y) * (little.x - wrist.x)
        }
        // Measured on 2026-12-14 with an open hand shown both ways round: a right hand's palm
        // gives a positive turn and its back a negative one, a left hand the reverse, and Vision
        // names the hand correctly either way. When it cannot name the hand, the side is not judged.
        let facing = turn / (palm * palm)
        let palmToCamera = isLeft.map { ($0 ? -facing : facing) >= minFacing } ?? (abs(facing) >= minFacing)

        func classify() -> Pose? {
            if let index = up(0), let middle = up(1), let ring = up(2), let little = up(3) {
                let tips = [index, middle, ring, little]
                for (a, b) in zip(tips, tips.dropFirst()) where distance(a, b) < palm * minSpread { return nil }
                guard let thumb = point(.thumbTip), let indexKnuckle = point(.indexMCP) else { return nil }
                // An open palm is the palm: the back of a raised hand is how hands are held in passing.
                return distance(thumb, indexKnuckle) > palm * minThumb && palmToCamera ? .openPalm : nil
            }
            if let index = up(0), let middle = up(1), curled(2), curled(3) {
                // Palm side only, as for the open palm: two fingers out with the back of the hand to the
                // camera is a hand on the keyboard or the mouse.
                return distance(index, middle) >= palm * minSpread && palmToCamera ? .peace : nil
            }
            // Straight up from its knuckle, not leaning: a finger left out of a resting hand points anywhere.
            func upright(_ tip: CGPoint, _ knuckle: Joint, lean: CGFloat = maxLean) -> Bool {
                guard let base = point(knuckle) else { return false }
                return abs(tip.x - base.x) <= (tip.y - base.y) * lean
            }
            if let index = up(0), let little = up(3), curled(1), curled(2) {
                return palmToCamera && upright(index, .indexMCP) && upright(little, .littleMCP) ? .horns : nil
            }
            if let index = up(0), curled(1), curled(2), curled(3) {
                guard let base = point(.indexMCP) else { return nil }
                return palmToCamera && upright(index, .indexMCP, lean: indexLean) && distance(base, index) >= palm * indexLength ? .indexFinger : nil
            }
            if let little = up(3), curled(0), curled(1), curled(2) {
                guard let base = point(.littleMCP) else { return nil }
                return palmToCamera && upright(little, .littleMCP) && distance(base, little) >= palm * littleLength ? .littleFinger : nil
            }
            if (0..<4).allSatisfy(curled) {
                guard let tip = point(.thumbTip), let middleJoint = point(.thumbMP) else { return nil }
                let dx = tip.x - middleJoint.x, dy = tip.y - middleJoint.y
                guard hypot(dx, dy) > palm * thumbLength, abs(dy) > abs(dx) else { return nil }
                // The thumb tip must stand clear of every other finger joint.
                let heights = fingers.flatMap { [point($0.tip), point($0.pip), point($0.mcp)] }.compactMap { $0?.y }
                guard let top = heights.max(), let bottom = heights.min() else { return nil }
                if dy > 0, tip.y > top + palm * thumbClearance { return .thumbsUp }
                if dy < 0, tip.y < bottom - palm * thumbClearance { return .thumbsDown }
            }
            return nil
        }

        let shape = states.map { state -> String in
            switch state {
            case .up: return "u"
            case .curled: return "c"
            case .unclear: return "?"
            }
        }.joined()
        return HandReading(pose: classify(), isLeft: isLeft, wrist: wrist, palm: palm, turn: turn, fingers: shape)
    }
}

/// Fires once when a pose has been held still. The same sign cannot fire again until it has been let go, by
/// lowering the hand or by folding the fingers for a moment, so a raised palm fires once however long it is up.
/// A different sign, held still in its turn, fires straight away: going from one sign to the next without
/// lowering the hand is how they are used.
struct HoldGesture {
    var holdTime = 0.5
    private let releaseTime = 0.6
    /// With a hand still in view, the sign has to have been gone this long before it can fire again: fold the
    /// finger for a moment and show it again, without lowering the hand. Longer than a flicker: measured on
    /// 2026-12-17, a held sign dropped out of recognition for one to four frames at a time (47 of 76 gaps), and
    /// at 0.35 s the day's replay fired again only where a sign had been shown again, 1.2 s or more later.
    private let lingerTime = 0.35
    /// A missed frame or two does not break a hold.
    private let gapTolerance = 0.3
    /// How far the wrist may drift during a hold, in palm lengths.
    private let maxDrift: CGFloat = 0.6
    /// How fast the wrist may move, in palm lengths a second. A hand on its way
    /// somewhere passes through shapes; only a hand at rest is a gesture. This is
    /// what lets the hold time be short. Per second, so every camera's frame rate gets the same rule.
    private let maxSpeed: CGFloat = 3.75

    private var held: (pose: Pose, hand: Bool?, since: Double, wrist: CGPoint)?
    private var lastSeen = -Double.infinity
    private var lastHand = -Double.infinity
    private var lastWrist: CGPoint?
    /// The sign that fired last, and when it was last seen: it stays spent until the hand has gone
    /// or has shown something else for long enough.
    private var spent: (pose: Pose, hand: Bool?, seen: Double)?

    mutating func reset() {
        held = nil
        lastSeen = -.infinity
        lastHand = -.infinity
        lastWrist = nil
        spent = nil
    }

    /// `reading` is a hand showing an enabled pose, if any; `handInView` says whether any hand was seen at all.
    /// `hand` is set only when left and right mean different things: the hold then has to stay one hand throughout.
    mutating func update(_ reading: HandReading?, hand: Bool? = nil, handInView: Bool, at time: Double) -> Pose? {
        if handInView { lastHand = time }
        guard let reading, let pose = reading.pose else {
            lastWrist = nil
            if let spent, time - lastHand > releaseTime || time - spent.seen > lingerTime { self.spent = nil }
            if time - lastSeen > gapTolerance { held = nil }
            return nil
        }
        let lastSeenBefore = lastSeen
        lastSeen = time
        let step = lastWrist.map { hypot(reading.wrist.x - $0.x, reading.wrist.y - $0.y) } ?? 0
        let elapsed = CGFloat(min(0.3, max(1.0 / 60, time - lastSeenBefore)))
        lastWrist = reading.wrist
        if let spent {
            if spent.pose == pose, spent.hand == hand {
                self.spent?.seen = time
                return nil
            }
            if time - spent.seen > lingerTime { self.spent = nil }
        }
        // A hold is frames of the pose one after another. Measured on 2026-12-17: two frames of a peace sign a
        // third of a second apart, with four frames of something else between them, had passed as a hold.
        let unbroken = time - lastSeenBefore <= gapTolerance
        if let held, unbroken, held.pose == pose, held.hand == hand, step <= reading.palm * maxSpeed * elapsed,
           hypot(reading.wrist.x - held.wrist.x, reading.wrist.y - held.wrist.y) <= reading.palm * maxDrift {
            // A hold is counted in frames, and frames arrive a hair early as often as late: at 15 a second four
            // of them span 0.198 s, so a hold of 0.2 s waited for a fifth. The small allowance lets four count.
            if time - held.since >= holdTime - 0.02 {
                spent = (pose, hand, time)
                return pose
            }
        } else {
            held = (pose, hand, time, reading.wrist)
        }
        return nil
    }
}

/// What one analysed frame comes to: which hands count, which shows a pose, and whether a hold just completed.
/// The camera and the eval replay both go through this, so a recording is judged exactly as it was live.
struct Judge {
    /// The poses that are switched on, and for which hands.
    var poses: [Pose: Hands] = [:]
    var gesture = HoldGesture()

    struct Seen {
        let readings: [HandReading]
        let posed: HandReading?
        let fired: (pose: Pose, isLeft: Bool?)?
    }

    /// `count` is how many hands Vision found, which can be more than it could give points for.
    mutating func frame(_ hands: [HandSample], count: Int, aspect: CGFloat, at time: Double) -> Seen {
        // The nearest hand is the one at the Mac. Hands much smaller than it belong to someone further back.
        let all = hands.compactMap { HandReader.read($0, aspect: aspect) }.sorted { $0.palm > $1.palm }
        let readings = all.filter { $0.palm >= (all.first?.palm ?? 0) * 0.6 }
        let posed = readings.first { $0.pose != nil }
        // A pose that is switched off, or made with a hand it is not set for, counts as no pose at all.
        let live = readings.first { reading in reading.pose.flatMap { poses[$0] }?.allows(reading.isLeft) == true }
        let either = live?.pose.flatMap { poses[$0] } == .either
        let pose = gesture.update(live, hand: either ? nil : live?.isLeft, handInView: count > 0, at: time)
        return Seen(readings: readings, posed: posed, fired: pose.map { ($0, live?.isLeft) })
    }
}
