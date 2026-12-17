import AVFoundation
import QuartzCore
import Vision

/// Watches a camera and calls `onTrigger` when an enabled pose has been held.
/// All callbacks arrive on the main queue.
final class CameraWatcher: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum State: Equatable {
        case off, noCamera
        case watching(camera: String)
    }

    /// What the last analysed frame showed, for the live line in Settings.
    struct Sight {
        let hands: Int
        let pose: Pose?
        let isLeft: Bool?
    }

    /// The pose that was held, and whether Vision took it for a left hand (nil when it could not tell).
    var onTrigger: ((Pose, Bool?) -> Void)?
    var onState: ((State) -> Void)?
    var onSight: ((Sight) -> Void)?
    /// A hand is in view; said at most every few seconds, for knowing someone is there.
    var onHand: (() -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "mudra.camera")
    private let request: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        return request
    }()
    private let verbose = UserDefaults.standard.bool(forKey: "verbose")

    // Everything below is touched only on `queue`.
    private var wanted = false
    private var cameraID: String?
    private var reportSight = false
    private var device: AVCaptureDevice?
    private var outputAdded = false
    private var state = State.off
    private var judge = Judge()
    private var lastProcessed: CFTimeInterval = 0
    private var lastHandSeen: CFTimeInterval = 0
    private var lastHandTold: CFTimeInterval = 0
    private var lastFrame: CFTimeInterval = 0
    private var lastRestart: CFTimeInterval = 0
    /// The size of the last frame, so that a change is logged. A camera's mode belongs to the Mac, not to Mudra:
    /// a video call sets its own and it stays when the call ends. Mudra sets the mode only when it starts the
    /// camera, since macOS does not say whether another app is still using it (`isInUseByAnotherApplication`
    /// is false even then) and changing it mid-call would change the call's picture.
    private var frameSize: (width: Int, height: Int)?
    private var watchdog: DispatchSourceTimer?

    /// Seconds between analysed frames: slow while no hand is in view.
    /// A quarter of a second in the released app. With the faster frame rate on trial it is a tenth: measured on
    /// 2026-12-17, one sign in six began with a hand arriving during the slow pace, and waited up to that long
    /// to be seen at all.
    private let idleInterval = CameraWatcher.wantedRate > 15 ? 0.1 : 0.25
    /// Three quarters of the camera's frame time, so every frame is read while a hand is up.
    private let activeInterval = 0.75 / CameraWatcher.wantedRate

    override init() {
        super.init()
        let center = NotificationCenter.default
        // A camera unplugged or plugged back in, or a session that fell over.
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.queue.async { self?.reconcile() }
            }
        }
        center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
            let reason = (note.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription ?? "unknown"
            Log.write("camera session error: \(reason)")
            self?.queue.asyncAfter(deadline: .now() + 2) { self?.reconcile() }
        }
        // A camera can stay "running" and stop delivering frames, after sleep for one.
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 10, repeating: 10, leeway: .seconds(2))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            // A camera that failed to start, or went away without a word (a closed lid), is looked for again.
            if self.wanted, !self.session.isRunning || self.device?.isSuspended == true { self.reconcile() }
            self.restartIfStalled()
        }
        timer.resume()
        watchdog = timer
    }

    private func restartIfStalled() {
        let now = CACurrentMediaTime()
        guard wanted, session.isRunning, now - lastFrame > 10, now - lastRestart > 60 else { return }
        Log.write("no frames for \(Int(now - lastFrame)) s; restarting the camera")
        lastRestart = now
        lastFrame = now
        session.stopRunning()
        fitFormat(starting: true)
    }

    /// Automatic means the Mac's own camera when it has a usable one. The system
    /// default can be a nearby iPhone, and that must not be woken all day.
    private static func automaticCamera() -> AVCaptureDevice? {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified)
            .devices.filter { !$0.isSuspended }
        return found.first { $0.deviceType == .builtInWideAngleCamera } ?? found.first
    }

    static func cameras() -> [(id: String, name: String)] {
        // An iPhone can be chosen by name; Automatic never picks one.
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified)
            .devices.map { ($0.uniqueID, $0.localizedName) }
    }

    /// The one way in: says whether to watch, with which camera, for which poses.
    func update(wanted: Bool, cameraID: String?, poses: [Pose: Hands], holdTime: Double, reportSight: Bool, tour: Bool = false) {
        queue.async {
            self.wanted = wanted
            self.cameraID = cameraID
            self.judge.poses = poses
            self.judge.gesture.holdTime = holdTime
            #if EVAL
            Recorder.shared.event("config", ["poses": Dictionary(uniqueKeysWithValues: poses.map { ($0.key.rawValue, "\($0.value)") }), "hold": holdTime, "tour": tour])
            #endif
            self.reportSight = reportSight
            self.reconcile()
        }
    }

    private func reconcile() {
        guard wanted else {
            if session.isRunning { session.stopRunning() }
            judge.gesture.reset()
            #if EVAL
            Recorder.shared.event("reset")
            #endif
            return report(.off)
        }
        // The chosen camera if it is plugged in, otherwise whatever the system prefers.
        let chosen = cameraID.flatMap { AVCaptureDevice(uniqueID: $0) }
        guard let target = (chosen?.isConnected == true && chosen?.isSuspended == false ? chosen : nil) ?? Self.automaticCamera() else {
            if session.isRunning { session.stopRunning() }
            detach()
            return report(.noCamera)
        }
        var fresh = false
        if target.uniqueID != device?.uniqueID {
            guard attach(target) else {
                if session.isRunning { session.stopRunning() }
                return report(.noCamera)
            }
            fresh = true
        }
        if !session.isRunning {
            lastFrame = CACurrentMediaTime()
            fitFormat(starting: true)
        } else if fresh {
            fitFormat()
        }
        report(session.isRunning ? .watching(camera: target.localizedName) : .noCamera)
    }

    private func detach() {
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        session.commitConfiguration()
        device = nil
    }

    private func attach(_ target: AVCaptureDevice) -> Bool {
        detach()
        guard let input = try? AVCaptureDeviceInput(device: target), session.canAddInput(input) else {
            Log.write("cannot open \(target.localizedName)")
            return false
        }
        session.beginConfiguration()
        // No preset: `fitFormat` picks the camera's mode once the session runs. A 640×480 preset crops the sides
        // off a wide webcam, and on a MacBook's camera it leaves the frames at 1920×1080 whatever mode is set.
        session.addInput(input)
        if !outputAdded {
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            // Frames at the camera's own size, in the layout Vision reads without converting.
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                Log.write("cannot read frames from \(target.localizedName)")
                return false
            }
            session.addOutput(output)
            outputAdded = true
        }
        session.commitConfiguration()
        device = target
        return true
    }

    /// Frames of about 960×540: enough detail for a hand across a room, and measured on an M4
    /// to cost no more CPU than 640×480, since Vision scales every frame down itself.
    private static let wantedPixels = 960.0 * 540
    /// About 15 frames a second: a hold is only a few frames long, and faster costs power. On trial since
    /// 2026-12-17: `defaults write io.adithyan.mudra frameRate -int 30` asks the camera for 30, for a sign to
    /// register sooner; read once, at launch. What it costs is in docs/projects/recognition-data/tasks.md.
    private static let wantedRate: Double = {
        let asked = UserDefaults.standard.double(forKey: "frameRate")
        return asked >= 10 && asked <= 60 ? asked : 15
    }()

    /// Puts the camera in a small mode of its own shape, which shows its whole width, at about 15 frames a second.
    /// A mode of another shape is a crop: 640×480 on a 16:9 webcam loses an eighth of the picture at each side.
    private func fitFormat(starting: Bool = false) {
        // Whatever happens below, a session that was to be started is started.
        var started = false
        defer { if starting, !started { session.startRunning() } }
        guard let device, starting || session.isRunning else { return }
        func size(_ format: AVCaptureDevice.Format) -> CMVideoDimensions { CMVideoFormatDescriptionGetDimensions(format.formatDescription) }
        func pixels(_ format: AVCaptureDevice.Format) -> Int { Int(size(format).width) * Int(size(format).height) }
        func shape(_ format: AVCaptureDevice.Format) -> Double { Double(size(format).width) / Double(max(size(format).height, 1)) }
        // The slowest frame rate the mode offers at or above the wanted one, otherwise its fastest.
        // Cameras list rates such as 14.985 or 15.000015, so "at" has a little slack, and a fixed
        // rate is asked for with the camera's own duration: any other value is refused.
        func rate(_ format: AVCaptureDevice.Format) -> (duration: CMTime, perSecond: Double)? {
            let ranges = format.videoSupportedFrameRateRanges
            let floor = Self.wantedRate - 0.5
            let atOrAbove = ranges.compactMap { range -> (duration: CMTime, perSecond: Double)? in
                if range.minFrameRate >= floor { return (range.maxFrameDuration, range.minFrameRate) }
                if range.maxFrameRate >= Self.wantedRate { return (CMTime(value: 1, timescale: CMTimeScale(Self.wantedRate)), Self.wantedRate) }
                if range.maxFrameRate >= floor { return (range.minFrameDuration, range.maxFrameRate) }
                return nil
            }
            if let slowest = atOrAbove.min(by: { $0.perSecond < $1.perSecond }) { return slowest }
            return ranges.max { $0.maxFrameRate < $1.maxFrameRate }.map { ($0.minFrameDuration, $0.maxFrameRate) }
        }

        // A mode too slow to catch a hold (a webcam's full resolution can be 5 frames a second) does not count.
        let usable = device.formats.filter { (rate($0)?.perSecond ?? 0) >= 10 }
        // The camera's own shape is that of its largest 4:3 or 16:9 mode. Square, upright and cinema-wide
        // modes are left out: on a MacBook the square one has the most pixels and shows less to the sides.
        // A camera with neither is taken as it comes.
        let shaped = usable.filter { abs(shape($0) - 4.0 / 3) < 0.03 || abs(shape($0) - 16.0 / 9) < 0.03 }
        let common = !shaped.isEmpty ? shaped : !usable.isEmpty ? usable : device.formats
        guard let largest = common.max(by: { pixels($0) < pixels($1) }) else { return }
        let whole = common.filter { abs(shape($0) - shape(largest)) < 0.03 }
        // Among equal sizes, the one Vision reads without converting.
        func direct(_ format: AVCaptureDevice.Format) -> Bool {
            CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
        let byCost = whole.sorted { pixels($0) != pixels($1) ? pixels($0) < pixels($1) : direct($0) && !direct($1) }
        // The size nearest the wanted one, as a ratio, so a camera whose next mode up is huge stays small.
        let nearest = byCost.min { abs(log(Double(pixels($0)) / Self.wantedPixels)) < abs(log(Double(pixels($1)) / Self.wantedPixels)) }
        guard let format = nearest,
              let (duration, perSecond) = rate(format) else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            // Started with the camera still locked: on macOS a session that starts otherwise puts its own mode back.
            if starting {
                session.startRunning()
                started = true
            }
            device.unlockForConfiguration()
        } catch {
            return Log.write("cannot set the camera's mode: \(error.localizedDescription)")
        }
        let chosen = size(format)
        Log.write("camera mode: \(chosen.width)×\(chosen.height) at \(Int(perSecond.rounded())) a second")
        frameSize = nil
    }

    private func report(_ new: State) {
        guard new != state else { return }
        state = new
        switch new {
        case .off: Log.write("stopped watching")
        case .noCamera: Log.write("no usable camera")
        case .watching(let camera): Log.write("watching with \(camera)")
        }
        DispatchQueue.main.async { self.onState?(new) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        lastFrame = now
        if let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let size = (width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
            if size.width != frameSize?.width || size.height != frameSize?.height {
                frameSize = size
                Log.write("frames arrive at \(size.width)×\(size.height)")
                #if EVAL
                let each = device?.activeVideoMinFrameDuration.seconds ?? 0
                Recorder.shared.event("camera", [
                    "name": device?.localizedName ?? "?", "w": size.width, "h": size.height, "fps": each > 0 ? (1 / each).rounded() : 0,
                    "mirrored": connection.isVideoMirrored, "centerStage": AVCaptureDevice.isCenterStageEnabled,
                ])
                #endif
            }
        }
        let interval = now - lastHandSeen < 2 ? activeInterval : idleInterval
        guard now - lastProcessed >= interval,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer)
        else {
            #if EVAL
            if let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) { Recorder.shared.between(at: now, pixels: pixels) }
            #endif
            return
        }
        lastProcessed = now

        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
        guard (try? handler.perform([request])) != nil else { return }
        let hands = request.results ?? []
        let aspect = CGFloat(CVPixelBufferGetWidth(pixels)) / CGFloat(CVPixelBufferGetHeight(pixels))
        let samples = hands.compactMap(HandSample.init)
        #if EVAL
        let vision = CACurrentMediaTime() - now
        #endif
        let seen = judge.frame(samples, count: hands.count, aspect: aspect, at: now)
        #if EVAL
        Recorder.shared.frame(at: now, pixels: pixels, hands: samples, count: hands.count,
                              captured: CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds, vision: vision,
                              rule: seen.readings.map { "\($0.isLeft == true ? "L" : $0.isLeft == false ? "R" : "?"):\($0.pose?.rawValue ?? "-")[\($0.fingers)]" })
        #endif
        let readings = seen.readings, posed = seen.posed
        if !hands.isEmpty {
            lastHandSeen = now
            if now - lastHandTold > 5 {
                lastHandTold = now
                DispatchQueue.main.async { self.onHand?() }
            }
            if verbose {
                let sides = readings.map { "\($0.isLeft == true ? "left" : $0.isLeft == false ? "right" : "?"):\($0.turn > 0 ? "+" : "-")" }.joined(separator: " ")
                Log.write("hands=\(hands.count) pose=\(posed?.pose?.rawValue ?? "none") turn=\(sides)")
            }
        }
        if reportSight {
            let sight = Sight(hands: hands.count, pose: posed?.pose, isLeft: (posed ?? readings.first)?.isLeft)
            DispatchQueue.main.async { self.onSight?(sight) }
        }
        if let fired = seen.fired {
            #if EVAL
            Recorder.shared.event("fire", ["pose": fired.pose.rawValue, "left": fired.isLeft.map { $0 as Any } ?? NSNull()], at: now)
            #endif
            DispatchQueue.main.async { self.onTrigger?(fired.pose, fired.isLeft) }
        }
    }
}
