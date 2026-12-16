#if EVAL
import AVFoundation
import QuartzCore

/// One analysed frame as the recorder saves it.
struct FrameLine: Codable {
    var k = "f"
    let t: Double
    let w: Int
    let h: Int
    /// How many hands Vision found.
    let n: Int
    let hands: [HandSample]
}

/// Eval build only, never in a release: saves what the hand tracking saw in each analysed frame, and the
/// frames themselves as short clips, while a hand is in view and for three seconds after. A line of JSON
/// per frame and per event in one file per launch, in the folder chosen in Settings. `scripts/eval.sh` replays it.
/// Its settings are in the app's defaults, not settings.json, so the released app's file is left as it is.
final class Recorder {
    static let shared = Recorder()
    static let defaultFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Mudra/eval")
    /// Where recordings go: `evalFolder` in the defaults, or Application Support.
    static var folder: URL {
        UserDefaults.standard.string(forKey: "evalFolder").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultFolder
    }
    /// Clips are deleted, oldest first, past this many gigabytes (`evalClipGB`).
    private static var room: Int { Int((UserDefaults.standard.object(forKey: "evalClipGB") as? Double ?? 20) * 1_000_000_000) }

    private final class Clip {
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        let start: Double
        let width: Int
        let height: Int
        init(writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor, start: Double, width: Int, height: Int) {
            self.writer = writer; self.input = input; self.adaptor = adaptor; self.start = start; self.width = width; self.height = height
        }
    }

    private let queue = DispatchQueue(label: "mudra.recorder")
    private var enabled = UserDefaults.standard.object(forKey: "record") as? Bool ?? true
    private var filming = UserDefaults.standard.object(forKey: "evalClips") as? Bool ?? true
    private var openFolder: URL?
    private let stem: String
    private var handle: FileHandle?
    /// The newest line of each kind that a file needs from its start: the settings in force and the camera.
    private var sticky: [String: Data] = [:]
    private var lastHand = -Double.infinity
    private var clip: Clip?
    private var clips = 0
    private let encoder = JSONEncoder()
    private var lastFailure = Date.distantPast

    private init() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let host = ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? "mac"
        stem = "\(formatter.string(from: Date()))-\(host)"
        queue.async { self.prune() }
        // Settings changes the defaults; take them up here.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.reload() }
        }
    }

    private func reload() {
        let defaults = UserDefaults.standard
        enabled = defaults.object(forKey: "record") as? Bool ?? true
        filming = defaults.object(forKey: "evalClips") as? Bool ?? true
        if !enabled || !filming { closeClip() }
        // A new folder: the next line starts a new file there.
        if let openFolder, openFolder.standardizedFileURL != Self.folder.standardizedFileURL {
            closeClip()
            try? handle?.close()
            handle = nil
            self.openFolder = nil
        }
    }

    var on: Bool {
        get { queue.sync { enabled } }
        set {
            UserDefaults.standard.set(newValue, forKey: "record")
            queue.sync {
                enabled = newValue
                if !newValue { closeClip() }
            }
        }
    }

    /// `time` is on the clock the frames use.
    func event(_ kind: String, _ fields: [String: Any] = [:], at time: Double = CACurrentMediaTime()) {
        let wall = Date().timeIntervalSince1970
        queue.async {
            var line = fields
            line["k"] = kind
            line["t"] = time
            line["wall"] = wall
            guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
            let keep = kind == "config" || kind == "camera"
            if self.enabled {
                self.open()
                if keep { self.sticky[kind] = data }
                self.write(data)
            } else if keep {
                self.sticky[kind] = data
            }
        }
    }

    func frame(at now: Double, pixels: CVPixelBuffer, hands: [HandSample], count: Int) {
        queue.sync {
            guard enabled else { return }
            if count > 0 { lastHand = now }
            // The frames after the hand has gone are what a replay needs to see the hold let go.
            guard now - lastHand < 3 else { return closeClip() }
            let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
            open()
            if filming { film(pixels, at: now, width: width, height: height) }
            if let data = try? encoder.encode(FrameLine(t: now, w: width, h: height, n: count, hands: hands)) { write(data) }
        }
    }

    /// Before quitting: a clip that is not closed keeps only what its last fragment holds.
    func finish() {
        queue.sync {
            guard let clip else { return }
            self.clip = nil
            clip.input.markAsFinished()
            let done = DispatchSemaphore(value: 0)
            clip.writer.finishWriting { done.signal() }
            _ = done.wait(timeout: .now() + 2)
        }
    }

    private func open() {
        guard handle == nil else { return }
        let folder = Self.folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            // A disk that is not plugged in: try again in a minute rather than on every frame.
            if Date().timeIntervalSince(lastFailure) > 60 { Log.write("eval: cannot write to \(folder.path): \(error.localizedDescription)") }
            lastFailure = Date()
            return
        }
        openFolder = folder
        let url = folder.appendingPathComponent("\(stem).jsonl")
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
        let info = Bundle.main.infoDictionary
        let start: [String: Any] = [
            "k": "start", "t": CACurrentMediaTime(), "wall": Date().timeIntervalSince1970,
            "version": info?["CFBundleShortVersionString"] as? String ?? "?", "build": info?["CFBundleVersion"] as? String ?? "?",
            "host": ProcessInfo.processInfo.hostName,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: start, options: [.sortedKeys]) { write(data) }
        for kind in sticky.keys.sorted() { write(sticky[kind]!) }
        Log.write("eval: recording to \(url.path)")
    }

    private func write(_ data: Data) {
        handle?.write(data)
        handle?.write(Data([0x0A]))
    }

    private func film(_ pixels: CVPixelBuffer, at now: Double, width: Int, height: Int) {
        if let clip, clip.width != width || clip.height != height { closeClip() }
        if clip == nil {
            guard let folder = openFolder else { return }
            clips += 1
            let name = "\(stem)-\(String(format: "%04d", clips)).mov"
            guard let writer = try? AVAssetWriter(outputURL: folder.appendingPathComponent(name), fileType: .mov) else { return }
            // Written out every second, so a clip cut short by a quit still plays.
            writer.movieFragmentInterval = CMTime(seconds: 1, preferredTimescale: 600)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_200_000],
            ])
            input.expectsMediaDataInRealTime = true
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
            guard writer.canAdd(input) else { return }
            writer.add(input)
            guard writer.startWriting() else {
                return Log.write("eval: cannot write a clip: \(writer.error?.localizedDescription ?? "unknown")")
            }
            writer.startSession(atSourceTime: .zero)
            clip = Clip(writer: writer, input: input, adaptor: adaptor, start: now, width: width, height: height)
            // A frame at time t is at t minus this clip's t in the clip.
            let line: [String: Any] = ["k": "clip", "t": now, "wall": Date().timeIntervalSince1970, "file": name]
            if let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) { write(data) }
        }
        guard let clip, clip.input.isReadyForMoreMediaData else { return }
        clip.adaptor.append(pixels, withPresentationTime: CMTime(seconds: now - clip.start, preferredTimescale: 600))
    }

    private func closeClip() {
        guard let clip else { return }
        self.clip = nil
        clip.input.markAsFinished()
        clip.writer.finishWriting {}
    }

    private func prune() {
        let keys: [URLResourceKey] = [.fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: keys) else { return }
        let movies = files.filter { $0.pathExtension == "mov" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var total = movies.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: Set(keys)).fileSize) ?? 0) }
        for movie in movies where total > Self.room {
            total -= (try? movie.resourceValues(forKeys: Set(keys)).fileSize) ?? 0
            try? FileManager.default.removeItem(at: movie)
        }
    }
}

/// Eval build only: asks for one gesture at a time in the pill under the menu bar and writes down what was
/// asked for and when, so a replay knows what should have fired. Nothing a gesture is set to do runs meanwhile.
final class SampleSession {
    struct Cue {
        let text: String
        let pose: Pose?
        let left: Bool?
        let count: Int
        let seconds: Double
    }

    private(set) var running = false
    private(set) var current = ""
    private var run = 0
    private var cues: [Cue] = []
    var onChange: (() -> Void)?

    static func cues(_ poses: [Pose], rounds: Int) -> [Cue] {
        var cues: [Cue] = []
        for _ in 0..<rounds {
            for pose in poses {
                for left in [false, true] {
                    cues.append(Cue(text: "\(pose.emoji)  \(pose.name), \(left ? "LEFT" : "RIGHT") hand: raise it, hold, then lower it", pose: pose, left: left, count: 1, seconds: 4))
                }
            }
        }
        for _ in 0..<2 {
            for pose in poses {
                for left in [false, true] {
                    cues.append(Cue(text: "\(pose.emoji)  \(pose.name), \(left ? "LEFT" : "RIGHT") hand, TWICE: show it, lower it briefly, show it again", pose: pose, left: left, count: 2, seconds: 7))
                }
            }
        }
        // One sign straight after another, as in daily use: both should fire.
        for (first, second) in [(Pose.openPalm, Pose.thumbsUp), (.openPalm, .thumbsDown), (.openPalm, .peace), (.thumbsUp, .thumbsDown)] where poses.contains(first) && poses.contains(second) {
            cues.append(Cue(text: "\(first.emoji) then \(second.emoji), right hand: \(first.name), then straight on to \(second.name)", pose: nil, left: false, count: 2, seconds: 7))
        }
        cues.append(Cue(text: "No gestures for 25 seconds: move as you do all day. Drink, scratch, stretch, point at the screen", pose: nil, left: nil, count: 0, seconds: 25))
        return cues
    }

    func start(_ cues: [Cue], name: String, hud: HUD) {
        run += 1
        self.cues = cues
        running = true
        Recorder.shared.event("session", ["what": "start", "name": name])
        onChange?()
        hud.show("Sample session: follow what is asked for here. Stop it from the menu.", linger: 3.5)
        let this = run
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.step(0, this, hud) }
    }

    func stop() {
        guard running else { return }
        run += 1
        running = false
        current = ""
        Recorder.shared.event("session", ["what": "end"])
        onChange?()
    }

    private func step(_ index: Int, _ this: Int, _ hud: HUD) {
        guard running, this == run else { return }
        guard index < cues.count else {
            stop()
            return hud.show("Sample session done. Thank you.", linger: 3)
        }
        let cue = cues[index], rest = 2.0
        current = "\(index + 1) of \(cues.count):  \(cue.text)"
        // What fires from here until the next cue belongs to this one.
        Recorder.shared.event("cue", [
            "index": index, "pose": cue.pose?.rawValue ?? NSNull(), "left": cue.left.map { $0 as Any } ?? NSNull(),
            "count": cue.count, "seconds": cue.seconds + rest, "text": cue.text,
        ])
        hud.show(current, linger: cue.seconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + cue.seconds) {
            guard self.running, this == self.run else { return }
            self.current = "Hand down"
            hud.show("Hand down", linger: rest - 0.5)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + cue.seconds + rest) { self.step(index + 1, this, hud) }
    }
}
#endif
