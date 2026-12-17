#if EVAL
import CoreGraphics
import Foundation

/// Eval build only: `Mudra --eval [--frames from to] [--fires] [--every-pose] [files or folders]` replays recordings through the
/// rules as they are in this build and says what fired against what was asked for.
enum Eval {
    struct Fire {
        let t: Double
        let pose: Pose
        let left: Bool?
    }

    struct Cue {
        let t: Double
        let end: Double
        let pose: Pose?
        let left: Bool?
        let count: Int
        let text: String
    }

    struct Tally {
        var asked = 0, hits = 0, wrong = 0
        var missed: [String] = []
    }

    /// `--fires`: print every fire of the replay, to compare one set of rules with another.
    private static var listFires = false
    /// `--every-pose`: judge as if every pose were switched on for either hand, whatever was set when it was
    /// recorded. How a new pose would have done on old recordings, and how often it would have fired unasked.
    private static var everyPose = false

    static func run(_ arguments: [String]) {
        var paths: [String] = []
        var window: ClosedRange<Double>?
        var index = 0
        while index < arguments.count {
            if arguments[index] == "--fires" || arguments[index] == "--every-pose" {
                if arguments[index] == "--fires" { listFires = true } else { everyPose = true }
                index += 1
                continue
            }
            if arguments[index] == "--frames", index + 2 < arguments.count, let from = Double(arguments[index + 1]), let to = Double(arguments[index + 2]), from <= to {
                window = from...to
                index += 3
            } else {
                paths.append(arguments[index])
                index += 1
            }
        }
        var files: [URL] = []
        for path in paths.isEmpty ? [Recorder.folder.path] : paths {
            let url = URL(fileURLWithPath: path)
            if let inside = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                // The recorder keeps a folder for each day; recordings from before it did lie loose.
                let days = inside.filter { $0.hasDirectoryPath }.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
                files += (inside + days).filter { $0.pathExtension == "jsonl" }.sorted { $0.path < $1.path }
            } else {
                files.append(url)
            }
        }
        var total: [String: Tally] = [:]
        var quiet = (seconds: 0.0, fires: 0)
        for file in files { replay(file, window, &total, &quiet) }

        print("\n== All files")
        var asked = 0, hits = 0, wrong = 0
        for key in total.keys.sorted() {
            let tally = total[key]!
            asked += tally.asked; hits += tally.hits; wrong += tally.wrong
            print("  \(key.padding(toLength: 30, withPad: " ", startingAt: 0)) \(tally.hits)/\(tally.asked)  wrong \(tally.wrong)")
        }
        print("  no-gesture time: \(Int(quiet.seconds)) s, fired \(quiet.fires)")
        print("SCORE fired \(hits) of \(asked) asked for; \(wrong + quiet.fires) that should not have")
    }

    private static func replay(_ file: URL, _ window: ClosedRange<Double>?, _ total: inout [String: Tally], _ quiet: inout (seconds: Double, fires: Int)) {
        // A line torn by a disk that went away must not make the whole file unreadable.
        guard let bytes = try? Data(contentsOf: file) else { return print("cannot read \(file.path)") }
        let text = String(decoding: bytes, as: UTF8.self)
        var judge = Judge()
        var live: [Fire] = [], fires: [Fire] = [], cues: [Cue] = []
        var marks: [(t: Double, wall: Double, what: String)] = []
        var frames = 0, withHand = 0
        var info = ""
        let decoder = JSONDecoder()
        func pose(_ value: Any?) -> Pose? { (value as? String).flatMap(Pose.init(rawValue:)) }

        for line in text.split(separator: "\n") {
            let data = Data(line.utf8)
            // Frames are nearly every line, so try them first. Their keys come in no fixed order.
            if line.contains("\"k\":\"f\""), let frame = try? decoder.decode(FrameLine.self, from: data) {
                frames += 1
                if frame.n > 0 { withHand += 1 }
                let seen = judge.frame(frame.hands, count: frame.n, aspect: CGFloat(frame.w) / CGFloat(max(frame.h, 1)), at: frame.t)
                if let fired = seen.fired { fires.append(Fire(t: frame.t, pose: fired.pose, left: fired.isLeft)) }
                if let window, window.contains(frame.t) {
                    let hands = seen.readings.map { "\($0.isLeft == true ? "L" : $0.isLeft == false ? "R" : "?"):\($0.pose?.rawValue ?? "-")[\($0.fingers)] palm \(String(format: "%.3f", $0.palm))" }
                    print(String(format: "%.3f", frame.t), "hands \(frame.n)", hands.joined(separator: "  "), seen.fired.map { "  FIRED \($0.pose.rawValue)" } ?? "")
                }
                continue
            }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let kind = object["k"] as? String else { continue }
            let t = object["t"] as? Double ?? 0
            switch kind {
            case "start": info = "\(object["host"] as? String ?? "?"), Mudra \(object["version"] as? String ?? "?")"
            case "camera": info += ", \(object["name"] as? String ?? "?") \(object["w"] as? Int ?? 0)×\(object["h"] as? Int ?? 0)"
            case "config":
                var poses: [Pose: Hands] = [:]
                for (name, hands) in object["poses"] as? [String: String] ?? [:] {
                    guard let pose = Pose(rawValue: name) else { continue }
                    switch hands {
                    case "left": poses[pose] = .left
                    case "right": poses[pose] = .right
                    case "each": poses[pose] = .each
                    default: poses[pose] = .either
                    }
                }
                judge.poses = everyPose ? Dictionary(uniqueKeysWithValues: Pose.allCases.map { ($0, Hands.either) }) : poses
                judge.gesture.holdTime = object["hold"] as? Double ?? 0.5
            case "reset": judge.gesture.reset()
            case "fire": if let pose = pose(object["pose"]) { live.append(Fire(t: t, pose: pose, left: object["left"] as? Bool)) }
            case "cue":
                cues.append(Cue(t: t, end: t + (object["seconds"] as? Double ?? 6), pose: pose(object["pose"]), left: object["left"] as? Bool,
                                count: object["count"] as? Int ?? 1, text: object["text"] as? String ?? ""))
            case "mark": marks.append((t, object["wall"] as? Double ?? 0, object["what"] as? String ?? "?"))
            default: break
            }
        }

        print("\n== \(file.lastPathComponent) (\(info)): \(frames) frames, \(withHand) with a hand")
        let same = live.count == fires.count && zip(live, fires).allSatisfy { $0.pose == $1.pose && abs($0.t - $1.t) < 0.001 }
        print("  fired live \(live.count), fires now \(fires.count)\(same ? " (the same ones)" : " (different: the rules have changed since, or the replay is off)")")

        func name(_ fire: Fire) -> String { "\(fire.pose.rawValue) \(fire.left == true ? "left" : fire.left == false ? "right" : "?") at \(String(format: "%.2f", fire.t))" }
        if listFires { for fire in fires { print("    FIRE \(name(fire))") } }
        if !same {
            func missing(_ fire: Fire, from others: [Fire]) -> Bool { !others.contains { $0.pose == fire.pose && abs($0.t - fire.t) < 0.5 } }
            for fire in live where missing(fire, from: fires) { print("    no longer fires: \(name(fire))") }
            for fire in fires where missing(fire, from: live) {
                let before = live.last { $0.t < fire.t }
                print("    fires now only: \(name(fire))\(before.map { ", \(String(format: "%.1f", fire.t - $0.t)) s after \($0.pose.rawValue)" } ?? "")")
            }
        }
        var here: [String: Tally] = [:]
        for cue in cues {
            let inside = fires.filter { $0.t >= cue.t && $0.t < cue.end }
            if cue.count == 0 {
                quiet.seconds += cue.end - cue.t
                quiet.fires += inside.count
                if !inside.isEmpty { print("  fired when nothing was asked for: \(inside.map(name).joined(separator: ", "))") }
                continue
            }
            // A cue with no pose of its own asks for two different signs in a row: any two count.
            let right = inside.filter { fire in (cue.pose == nil || fire.pose == cue.pose) && (fire.left == nil || cue.left == nil || fire.left == cue.left) }
            let hits = min(right.count, cue.count)
            let key = cue.pose.map { "\($0.rawValue) \(cue.left == true ? "left" : "right") ×\(cue.count)" } ?? "one sign then another"
            var tally = here[key] ?? Tally()
            tally.asked += cue.count
            tally.hits += hits
            tally.wrong += inside.count - hits
            if hits < cue.count || inside.count > hits {
                tally.missed.append("\(String(format: "%.2f", cue.t))...\(String(format: "%.2f", cue.end)) got [\(inside.map(name).joined(separator: ", "))]")
            }
            here[key] = tally
        }
        for key in here.keys.sorted() {
            let tally = here[key]!
            print("  \(key.padding(toLength: 30, withPad: " ", startingAt: 0)) \(tally.hits)/\(tally.asked)  wrong \(tally.wrong)")
            for miss in tally.missed { print("      \(miss)") }
            var sum = total[key] ?? Tally()
            sum.asked += tally.asked; sum.hits += tally.hits; sum.wrong += tally.wrong
            total[key] = sum
        }
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm:ss"
        for mark in marks {
            let before = fires.filter { $0.t > mark.t - 20 && $0.t <= mark.t }
            print("  marked \(mark.what) at \(clock.string(from: Date(timeIntervalSince1970: mark.wall))) (t \(String(format: "%.2f", mark.t))); in the 20 s before, fires now: [\(before.map(name).joined(separator: ", "))]")
        }
    }
}
#endif
