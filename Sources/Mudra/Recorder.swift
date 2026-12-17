#if EVAL
import AVFoundation
import QuartzCore
import Vision

/// One analysed frame as the recorder saves it.
struct FrameLine: Codable {
    var k = "f"
    let t: Double
    let w: Int
    let h: Int
    /// How many hands Vision found.
    let n: Int
    let hands: [HandSample]
    /// When the camera took the frame, on the same clock as `t`, which is when it reached the app.
    var c: Double?
    /// Milliseconds Vision took over it.
    var ms: Double?
    /// Seconds since the keyboard or mouse was last touched: hands that are typing are not gesturing.
    var i: Double?
    /// Whether the frame went into the video.
    var v: Bool?
    /// What the rules made of each hand that counted, nearest first: "R:peace[uucc]" is a right hand read as a
    /// peace sign, its fingers index to little up, up, curled, curled. As this build's rules saw it.
    var r: [String]?
}

/// Eval build only, never in a release: saves what the hand tracking saw in each analysed frame, and the
/// frames themselves as video, in the folder chosen in Settings. `scripts/eval.sh` replays it.
/// Its settings are in the app's defaults, not settings.json, so the released app's file is left as it is.
/// Nothing kept is ever deleted here: pruning the store is a later, separate job.
///
/// The format (`format` on the `start` line; raise it when a reader would have to change):
/// a folder for each day (`2026-12-17`), and in it one `<launch time>-<host>.jsonl` for each launch that
/// recorded that day, with its clips beside it; a launch that runs past midnight carries on in the next
/// day's folder, in a file of the same name. A JSON object per line. Every line has `k` (its kind) and
/// `t` (seconds on the clock the frames use); every line but a frame has `wall` (Unix time) too.
/// - `start`: `format`, `version`, `build`, `host`, and what it takes to read old data after the code and macOS
///   have moved on: `commit` (this build's source, with `+` when it had uncommitted changes), `os`, `model` (the Mac)
///   and `vision` (the hand request's revision). Written again when the folder or the day changes, or the disk
///   comes back.
/// - `config`: the poses switched on and for which hands, `hold`, `tour` (practice rules). `camera`: its `name`,
///   `w`, `h` of the frames, `fps`, `mirrored` and `centerStage`. The newest of each, and of `state` and `screen`,
///   is repeated after a `start` and when recording is switched back on. `record`: recording was switched
///   `on` or off, which is why frames stop while the camera carries on.
/// - `reset`: watching stopped, and the hold rule started afresh. `state`: why, as `what`: "watching", "resting"
///   (nobody there for the time set in Settings), "paused", "starting", "noCamera", "noGestures" or "denied".
///   `screen`: the display went "asleep" or came "awake".
/// - `f`: an analysed frame, with or without a hand: `w`, `h`, `n` (hands Vision found) and `hands`, each with
///   `c` ("l", "r", "?"), `p` (Vision's confidence in the hand) and `j`, every joint Vision gave as
///   [x, y, confidence], 0...1 from the bottom left. Also `c` (when the camera took it; `t` is when it reached
///   the app), `ms` (Vision's time over it), `i` (seconds since the keyboard or mouse was touched), `v`
///   (whether it is in the video) and `r` (what this build's rules made of each hand, as "R:peace[uucc]").
/// - `fire`: `pose`, `left`. `outcome`: what became of a fire, as `what`: "ran", "failed", "practice", "session",
///   "editing" (a field in Settings had the keyboard) or "unset" (nothing set for that hand). Never what it runs.
/// - `mark`: `what` ("missed" or "wrong"), `by` ("key": F16 and F17, pressed at the moment; or "menu", some
///   seconds after it), with `fire`, the newest fire before it. A mark made only to try the keys is renamed
///   `test` by hand afterwards, in place, and counts for nothing.
///   `session` and `cue`: a sample session and what it asked for (`pose`, `left`, `count`, `seconds`, `text`).
/// - `clip`: a video `file` beside the .jsonl, kept; `t` is its first frame's time, so a frame at `t` is at
///   `t` minus the clip's `t` in it. The line is written when the clip is known to be kept, which can be after
///   its frames' lines.
///
/// Video is HEVC (H.264 on a Mac that cannot), in clips of a minute, a key frame every second and no frame
/// that depends on a later one, and holds every frame the camera gives, the ones
/// between analysed frames too (`evalAllFrames`; those have no line, and are found by their time). Every clip is
/// kept (`evalKeepAll`): video with no hand in it is what a model learns "nothing" from, and where a hand Vision
/// missed is found later. With that switched off, clips are ten seconds, and one is kept when a hand was found, a gesture fired, a mark
/// was made or a sample session asked for something, in it or within the thirty seconds after it, and any
/// other clip is deleted once those thirty seconds have passed.
final class Recorder {
    static let shared = Recorder()
    static let defaultFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Mudra/eval")
    /// Where recordings go: `evalFolder` in the defaults, or Application Support.
    static var folder: URL {
        UserDefaults.standard.string(forKey: "evalFolder").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultFolder
    }
    /// The eval build's switches are all on unless switched off, in Settings or with `defaults write`.
    private static func flag(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil || UserDefaults.standard.bool(forKey: key)
    }
    /// Megabits a second of video (`evalClipMbps` in the defaults): enough at 960×540 to train on later, not only to look at.
    private static var bitRate: Int { Int((UserDefaults.standard.object(forKey: "evalClipMbps") as? Double ?? 6) * 1_000_000) }
    /// How long before a hand, fire, mark or cue is kept, and how long after.
    private static let before = 30.0, after = 3.0
    /// A clip's length. Short while clips are being chosen between; a minute when all are kept, as an hour is
    /// then 60 files and not 360.
    private var clipLength: Double { keepAll ? 60 : 10 }
    /// Filming stops while the disk has less room than this, so it never fills the Mac's own disk.
    private static let spare: Int64 = 10_000_000_000

    private final class Clip {
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        let url: URL
        let start: Double
        /// The time of day it started. Not worked out later from `start`: that clock stops while the Mac sleeps.
        let wall = Date().timeIntervalSince1970
        let width: Int
        let height: Int
        /// Its newest frame.
        var end: Double
        /// Its `clip` line is written: it stays.
        var kept = false
        /// Deleted as soon as the writer has let go of it.
        var dropped = false
        var done = false
        init(writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor, url: URL, start: Double, width: Int, height: Int) {
            self.writer = writer; self.input = input; self.adaptor = adaptor; self.url = url; self.start = start; self.end = start
            self.width = width; self.height = height
        }
    }

    private let queue = DispatchQueue(label: "mudra.recorder")
    private var enabled = Recorder.flag("record")
    private var filming = Recorder.flag("evalClips")
    private var keepAll = Recorder.flag("evalKeepAll")
    private var allFrames = Recorder.flag("evalAllFrames")
    private var term: DispatchSourceSignal?
    /// The folder chosen in Settings, and the day's folder inside it that is being written to.
    private var root: URL?
    private var openFolder: URL?
    /// When the day's folder is no longer today's.
    private var nextDay = 0.0
    private var retryAfter = Date.distantPast
    /// Clips whose writers are still finishing.
    private let closing = DispatchGroup()
    private let stem: String
    private var handle: FileHandle?
    /// The newest line of each kind that a file needs from its start: the settings in force and the camera.
    private var sticky: [String: Data] = [:]
    /// The newest hand, fire, mark or cue: what makes video worth keeping.
    private var lastReason = -Double.infinity
    private var clip: Clip?
    /// Closed clips with no reason to keep them yet, oldest first.
    private var waiting: [Clip] = []
    private var clips = 0
    private let encoder = JSONEncoder()
    private var lastFailure = Date.distantPast
    /// The newest fire, for a mark to point at.
    private var lastFire: [String: Any]?
    /// The app is quitting: frames still on their way must not start a new file or clip.
    private var over = false
    /// What stood in the way of the frame in hand, and of the one before: the disk gone, or full.
    private var issue: String?
    private var trouble: String?
    /// Why nothing, or no video, is being saved though recording is on; nil while all is well. On the main
    /// thread. Mudra itself carries on either way, so without this days could go unrecorded and unnoticed.
    private(set) var problem: String?
    var onProblem: ((String?) -> Void)?

    private init() {
        encoder.outputFormatting = .sortedKeys
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let host = ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? "mac"
        stem = "\(formatter.string(from: Date()))-\(host)"
        // Settings changes the defaults; take them up here.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.reload() }
        }
        // A restart from a script or a logout ends the app with this signal, not through the app delegate:
        // close the clip properly then too.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { [weak self] in
            self?.finish()
            exit(0)
        }
        term.resume()
        self.term = term
    }

    private func reload() {
        let defaults = UserDefaults.standard
        let was = enabled
        enabled = Self.flag("record")
        filming = Self.flag("evalClips")
        keepAll = Self.flag("evalKeepAll")
        allFrames = Self.flag("evalAllFrames")
        if !enabled || !filming { closeClip() }
        switched(from: was)
        // A new folder: the next line starts a new file there.
        if let root, root.standardizedFileURL != Self.folder.standardizedFileURL { leave() }
    }

    var on: Bool {
        get { queue.sync { enabled } }
        set {
            UserDefaults.standard.set(newValue, forKey: "record")
            queue.sync {
                let was = enabled
                enabled = newValue
                if !newValue { closeClip() }
                switched(from: was)
            }
            // Switched off is not a problem; switched on, the next frame says how it goes.
            if !newValue, problem != nil {
                queue.sync { trouble = nil }
                problem = nil
                onProblem?(nil)
            }
        }
    }

    /// Recording went on or off: say so, and when it is back on, say what changed meanwhile.
    private func switched(from was: Bool) {
        guard was != enabled, handle != nil else { return }
        let line: [String: Any] = ["k": "record", "t": CACurrentMediaTime(), "wall": Date().timeIntervalSince1970, "on": enabled]
        if let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) { write(data) }
        if enabled { for kind in sticky.keys.sorted() { write(sticky[kind]!) } }
    }

    /// Lets go of the file and the clip; the next line opens them again, wherever they now belong.
    private func leave() {
        closeClip()
        try? handle?.close()
        handle = nil
        openFolder = nil
        root = nil
    }

    /// `time` is on the clock the frames use.
    func event(_ kind: String, _ fields: [String: Any] = [:], at time: Double = CACurrentMediaTime()) {
        let wall = Date().timeIntervalSince1970
        queue.async {
            guard !self.over else { return }
            var line = fields
            if kind == "mark", let fire = self.lastFire { line["fire"] = fire }
            if kind == "fire" { self.lastFire = fields.merging(["t": time]) { $1 } }
            line["k"] = kind
            line["t"] = time
            line["wall"] = wall
            guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
            let keep = ["config", "camera", "state", "screen"].contains(kind)
            if self.enabled {
                self.open()
                if keep { self.sticky[kind] = data }
                self.write(data)
                // The camera has stopped: no frame will come to close the clip.
                if kind == "reset" { self.closeClip() }
                if ["fire", "mark", "cue", "session"].contains(kind) { self.reason(at: time) }
            } else if keep {
                self.sticky[kind] = data
            }
        }
    }

    /// An analysed frame. `captured` is when the camera took it, `vision` the seconds Vision spent on it.
    func frame(at now: Double, pixels: CVPixelBuffer, hands: [HandSample], count: Int, captured: Double, vision: Double, rule: [String]) {
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0) ?? .mouseMoved)
        queue.sync {
            guard enabled, !over else { return }
            let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
            if handle != nil, Date().timeIntervalSince1970 >= nextDay { leave() }
            issue = nil
            open()
            if handle == nil { issue = "the recordings folder cannot be written to" }
            if count > 0 { reason(at: now) }
            var line = FrameLine(t: now, w: width, h: height, n: count, hands: hands)
            line.c = captured.isFinite ? captured : nil
            line.ms = (vision * 10_000).rounded() / 10
            line.i = (idle * 10).rounded() / 10
            line.r = rule.isEmpty ? nil : rule
            line.v = filming ? film(pixels, at: now, width: width, height: height) : false
            if let data = try? encoder.encode(line) { write(data) }
            if issue != trouble {
                let new = issue
                trouble = new
                DispatchQueue.main.async {
                    self.problem = new
                    self.onProblem?(new)
                }
            }
        }
    }

    /// A frame the camera gave between analysed ones: into the video only.
    func between(at now: Double, pixels: CVPixelBuffer) {
        queue.sync {
            guard enabled, filming, allFrames, handle != nil, !over else { return }
            _ = film(pixels, at: now, width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
        }
    }

    /// Before quitting: a clip that is not closed keeps only what its last fragment holds.
    func finish() {
        queue.sync {
            over = true
            if let clip {
                self.clip = nil
                clip.input.markAsFinished()
                let done = DispatchSemaphore(value: 0)
                clip.writer.finishWriting { done.signal() }
                _ = done.wait(timeout: .now() + 2)
                if !clip.kept { try? FileManager.default.removeItem(at: clip.url) }
            }
            // A clip closed a moment ago may still be writing its end.
            _ = closing.wait(timeout: .now() + 2)
            // Nothing gave a reason to keep these, and nothing will now.
            for clip in waiting { try? FileManager.default.removeItem(at: clip.url) }
            waiting = []
            try? handle?.close()
            handle = nil
        }
    }

    private func open() {
        let now = Date()
        guard handle == nil, now >= retryAfter else { return }
        let root = Self.folder
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        let folder = root.appendingPathComponent(day.string(from: now), isDirectory: true)
        let url = folder.appendingPathComponent("\(stem).jsonl")
        let handle: FileHandle
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
            handle = try FileHandle(forUpdating: url)
            // A line torn when the disk went away must not swallow the one written next.
            let end = try handle.seekToEnd()
            if end > 0 {
                try handle.seek(toOffset: end - 1)
                if try handle.read(upToCount: 1) != Data([0x0A]) { try handle.write(contentsOf: Data([0x0A])) }
            }
        } catch {
            // A disk that is not plugged in, or cannot be written to: try again in a minute, not on every frame.
            Log.write("eval: cannot write to \(folder.path): \(error.localizedDescription)")
            retryAfter = now.addingTimeInterval(60)
            return
        }
        self.handle = handle
        self.root = root
        openFolder = folder
        let calendar = Calendar.current
        nextDay = (calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)).timeIntervalSince1970
        let info = Bundle.main.infoDictionary
        var model = [CChar](repeating: 0, count: 64), size = model.count
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let start: [String: Any] = [
            "k": "start", "t": CACurrentMediaTime(), "wall": Date().timeIntervalSince1970,
            "format": 3, "version": info?["CFBundleShortVersionString"] as? String ?? "?", "build": info?["CFBundleVersion"] as? String ?? "?",
            "host": ProcessInfo.processInfo.hostName, "commit": info?["MudraCommit"] as? String ?? "?",
            "os": ProcessInfo.processInfo.operatingSystemVersionString, "model": String(cString: model),
            "vision": VNDetectHumanHandPoseRequest.currentRevision,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: start, options: [.sortedKeys]) { write(data) }
        for kind in sticky.keys.sorted() { write(sticky[kind]!) }
        Log.write("eval: recording to \(url.path)")
    }

    private func write(_ data: Data) {
        guard let handle else { return }
        do {
            try handle.write(contentsOf: data + [0x0A])
        } catch {
            // The disk has gone or is full. Let go of the file, so that `open` tries again and carries on in it.
            if Date().timeIntervalSince(lastFailure) > 60 { Log.write("eval: cannot write the recording: \(error.localizedDescription)") }
            lastFailure = Date()
            issue = "the recordings folder cannot be written to"
            self.handle = nil
            openFolder = nil
            root = nil
            try? handle.close()
            closeClip()
        }
    }

    /// A hand, a fire, a mark or a cue at `time`: the video around it stays.
    private func reason(at time: Double) {
        lastReason = max(lastReason, time)
        // Emptied first: a write that fails in here closes the clip, which then joins the queue.
        let old = waiting
        waiting = []
        for clip in old { clip.end >= time - Self.before ? keep(clip) : drop(clip) }
        if let clip { keep(clip) }
    }

    private func keep(_ clip: Clip) {
        guard !clip.kept else { return }
        clip.kept = true
        let line: [String: Any] = ["k": "clip", "t": clip.start, "wall": clip.wall, "file": clip.url.lastPathComponent]
        if let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) { write(data) }
    }

    private func drop(_ clip: Clip) {
        clip.dropped = true
        if clip.done { try? FileManager.default.removeItem(at: clip.url) }
    }

    private func hasRoom(_ folder: URL) -> Bool {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // Only an APFS disk answers the first; the others say 0, which is not a full disk.
        let important = values?.volumeAvailableCapacityForImportantUsage ?? 0
        let free = important > 0 ? important : Int64(values?.volumeAvailableCapacity ?? .max)
        guard free < Self.spare else { return true }
        issue = "the disk has under 10 GB free, so no video"
        if Date().timeIntervalSince(lastFailure) > 60 { Log.write("eval: under 10 GB free, not filming") }
        lastFailure = Date()
        return false
    }

    /// True when the frame went into a clip.
    private func film(_ pixels: CVPixelBuffer, at now: Double, width: Int, height: Int) -> Bool {
        // A gap means the camera stopped and started: its two sides do not belong in one clip.
        if let clip, clip.width != width || clip.height != height || now - clip.start >= clipLength || now - clip.end > 2 { closeClip() }
        while let oldest = waiting.first, oldest.end < now - Self.before {
            waiting.removeFirst()
            drop(oldest)
        }
        if clip == nil {
            guard let folder = openFolder, hasRoom(folder) else { return false }
            clips += 1
            let url = folder.appendingPathComponent("\(stem)-\(String(format: "%05d", clips)).mov")
            guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return false }
            // Written out every second, so a clip cut short by a quit still plays.
            writer.movieFragmentInterval = CMTime(seconds: 1, preferredTimescale: 600)
            var settings: [String: Any] = [
                // Measured on 2026-12-17: HEVC costs a quarter less processor than H.264 here and looks better for the same size.
                AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
                // A key frame every second and no frame that leans on a later one, so a later tool can jump to
                // any moment and take frames out in the order they were shot.
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: Self.bitRate, AVVideoMaxKeyFrameIntervalDurationKey: 1, AVVideoAllowFrameReorderingKey: false,
                ],
            ]
            if !writer.canApply(outputSettings: settings, forMediaType: .video) { settings[AVVideoCodecKey] = AVVideoCodecType.h264 }
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
            guard writer.canAdd(input) else { return false }
            writer.add(input)
            guard writer.startWriting() else {
                failed(writer)
                return false
            }
            writer.startSession(atSourceTime: .zero)
            let new = Clip(writer: writer, input: input, adaptor: adaptor, url: url, start: now, width: width, height: height)
            clip = new
        }
        guard let clip else { return false }
        // Just after a hand, fire, mark or cue still counts as around it.
        if keepAll || now - lastReason < Self.after { keep(clip) }
        // A frame's place in the clip is its time, so two frames cannot share one.
        guard now - clip.end >= 0.001 || now == clip.start else { return false }
        clip.end = now
        guard clip.input.isReadyForMoreMediaData else { return false }
        if clip.adaptor.append(pixels, withPresentationTime: CMTime(seconds: now - clip.start, preferredTimescale: 60_000)) { return true }
        // The writer has given up (the disk went, most likely): end this clip, and the next frame starts another.
        failed(clip.writer)
        closeClip()
        return false
    }

    private func failed(_ writer: AVAssetWriter) {
        issue = "video cannot be written"
        if Date().timeIntervalSince(lastFailure) > 60 { Log.write("eval: cannot write a clip: \(writer.error?.localizedDescription ?? "unknown")") }
        lastFailure = Date()
    }

    private func closeClip() {
        guard let clip else { return }
        self.clip = nil
        clip.input.markAsFinished()
        if !clip.kept { waiting.append(clip) }
        closing.enter()
        clip.writer.finishWriting {
            self.closing.leave()
            self.queue.async {
                clip.done = true
                if clip.dropped { try? FileManager.default.removeItem(at: clip.url) }
            }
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
