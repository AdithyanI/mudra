import AVFoundation
import AppKit
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let store = SettingsStore()
    private let live = LiveStatus()
    private let watcher = CameraWatcher()
    private let hud = HUD()
    private let updater = Updater()
    #if EVAL
    private let session = SampleSession()
    private let recordItem = NSMenuItem(title: "Record What the Camera Sees", action: #selector(toggleRecording), keyEquivalent: "")
    private let thumbsItem = NSMenuItem(title: "Sample Session: Thumbs (3 min)", action: #selector(sampleThumbs), keyEquivalent: "")
    private let allItem = NSMenuItem(title: "Sample Session: Every Gesture (6 min)", action: #selector(sampleAll), keyEquivalent: "")
    private var sampling: Bool { session.running }
    #else
    private let sampling = false
    #endif

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let watchingItem = NSMenuItem(title: "Watch for Gestures", action: #selector(toggleWatching), keyEquivalent: "")
    private let practiceItem = NSMenuItem(title: "Practice Mode", action: #selector(togglePractice), keyEquivalent: "")
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(updateFromMenu), keyEquivalent: "")
    private var settingsWindow: NSWindow?
    /// The question about a newer version, while it is on screen.
    private var updateOffer: NSAlert?
    /// Practice was switched on by the welcome, not by the person; it ends when Settings closes.
    private var welcomePractice = false

    private var screenAwake = true
    private var screenLocked = false
    /// Nobody has been at the Mac for a while, so the camera is off until they touch it again.
    private var resting = false
    private var lastHand = Date()
    private var restTimer: Timer?
    /// False on a first launch until the welcome has been read: the camera prompt comes after it.
    private var cameraAsked = false
    private var cameraDenied = false
    private var watcherState = CameraWatcher.State.off
    private var lastEvent = "No gesture yet"
    private var flashing = false
    private let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        buildStatusMenu()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        // An update ends with the old copy quitting and this one starting, and nothing on screen
        // to say it worked. The old copy's last log line is how this one knows it is the new one.
        if let log = try? Data(contentsOf: Log.url).suffix(400),
           String(decoding: log, as: UTF8.self).hasSuffix("installed Mudra \(version); starting it\n") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.hud.show("Mudra \(version) is installed", linger: 4) }
            Log.write("said that \(version) is installed")
        }
        Log.write("Mudra \(version) started; may press keys: \(GestureAction.mayPressKeys)")

        store.onChange = { [weak self] in
            self?.scheduleRestCheck()
            self?.apply()
        }
        live.onPracticeChange = { [weak self] in self?.apply() }
        #if EVAL
        watchMarkKeys()
        Recorder.shared.onProblem = { [weak self] problem in
            self?.hud.show(problem.map { "Mudra is not recording: \($0)" } ?? "Mudra is recording again", linger: 6)
            self?.refresh()
        }
        // The screen going dark is the surest sign that nobody is at the desk.
        for (name, what) in [(NSWorkspace.screensDidSleepNotification, "asleep"), (NSWorkspace.screensDidWakeNotification, "awake")] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { _ in
                Recorder.shared.event("screen", ["what": what])
            }
        }
        session.onChange = { [weak self] in self?.apply() }
        #endif
        watcher.onTrigger = { [weak self] in self?.fire($0, hand: $1, test: false) }
        watcher.onState = { [weak self] in
            self?.watcherState = $0
            self?.refresh()
        }
        watcher.onSight = { [weak self] in self?.show($0) }
        watcher.onHand = { [weak self] in self?.lastHand = Date() }
        scheduleRestCheck()
        // Coming back from System Settings is when a permission has most likely changed.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.apply() }

        // The camera is no use while the screen is off or locked.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screenSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screenWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screenSlept), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screenWoke), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        // A locked screen can stay lit; macOS says so only through these two names.
        let system = DistributedNotificationCenter.default()
        system.addObserver(self, selector: #selector(screenWasLocked), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        system.addObserver(self, selector: #selector(screenWasUnlocked), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)

        // Looking for a newer version waits for the welcome, which says that it happens.
        updater.allowed = { [weak self] in self.map { $0.store.settings.checkForUpdates && !$0.live.welcome } ?? false }
        #if EVAL
        // An update would put the released app, without the recorder, in place of this one.
        updater.allowed = { false }
        #endif
        updater.onAvailable = { [weak self] version, announced in
            self?.updateItem.title = "Install Mudra \(version) and Relaunch"
            // Asked once for each version; after "Later" it waits in the menu and in Settings.
            if !announced { self?.offerUpdate(version) }
        }
        updater.onFailure = { [weak self] in self?.hud.show($0, linger: 5) }
        updater.start()

        if store.firstRun {
            // Before anything is set up: from the disk image it cannot open at login or update itself.
            if Relocation.misplaced, offerToMove() { return }
            // A menu bar app is easy to lose on first launch: say hello, and act on nothing yet.
            live.welcome = true
            live.practice = true
            welcomePractice = true
            live.onAskCamera = { [weak self] in self?.askForCamera() }
            // Back from System Settings with a permission given: the welcome is behind it, with no Dock icon to find it by.
            live.onSurface = { [weak self] in
                guard let self, let window = self.settingsWindow else { return }
                self.surface(window, place: false)
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
            // The camera permission can be switched on in System Settings while the welcome waits.
            live.onLook = { [weak self] in
                guard let self, self.cameraAsked else { return }
                let denied = [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video))
                if denied != self.cameraDenied { self.apply() }
            }
            live.onWelcomeDone = { [weak self] in
                self?.live.onWelcomeDone = nil
                self?.endWelcomePractice()
                self?.growSettings()
                // Recorded only now, so a welcome that was never finished is shown again next time.
                self?.store.settings.welcomeSeen = true
                self?.store.save()
                self?.askForCamera()
            }
            openSettings()
        } else {
            askForCamera()
        }
        refresh()
    }

    // MARK: Resting

    /// Seconds since the keyboard, mouse or trackpad was last touched.
    private var secondsSinceInput: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0) ?? .mouseMoved)
    }

    /// Looks now and then while watching; every couple of seconds while resting, so coming back feels immediate.
    private func scheduleRestCheck() {
        restTimer?.invalidate()
        let limit = store.settings.restAfter * 60
        let every = resting ? 2 : max(3, min(30, limit / 2))
        let timer = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in self?.checkRest() }
        timer.tolerance = every / 4
        restTimer = timer
    }

    private func checkRest() {
        let limit = store.settings.restAfter * 60
        if resting {
            if limit <= 0 || secondsSinceInput < 5 { wake() }
        } else if limit > 0, case .watching = watcherState, settingsWindow?.isVisible != true,
                  min(secondsSinceInput, Date().timeIntervalSince(lastHand)) > limit {
            resting = true
            Log.write("nobody here for \(Int(limit / 60)) minutes; resting the camera")
            scheduleRestCheck()
            apply()
        }
    }

    private func wake() {
        lastHand = Date()
        guard resting else { return }
        resting = false
        Log.write("someone is back; watching again")
        scheduleRestCheck()
        apply()
    }

    /// True when the app is on its way to Applications and this copy is quitting.
    private func offerToMove() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Move Mudra to your Applications folder?"
        alert.informativeText = "Mudra is running from the disk image. From Applications it can open at login and keep itself up to date."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now").keyEquivalent = "\u{1b}"
        alert.layout()
        alert.window.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        // The modal session places the alert itself; put it in view once that has happened.
        perform(#selector(surfaceWindow(_:)), with: alert.window, afterDelay: 0, inModes: [.modalPanel])
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        do {
            try Relocation.moveToApplications()
            return true
        } catch {
            Log.write("could not move to Applications: \(error.localizedDescription)")
            let failed = NSAlert()
            failed.messageText = "Mudra could not be moved"
            failed.informativeText = "Quit Mudra, drag it from the disk image into Applications yourself, and open it from there."
            failed.runModal()
            return false
        }
    }

    /// Puts a window where the person is looking: on the display the pointer is on, over a
    /// full-screen app if there is one, and in front even when macOS declines to make this
    /// app, which has no Dock icon, the active one.
    private func surface(_ window: NSWindow, place: Bool = true) {
        window.collectionBehavior.formUnion([.moveToActiveSpace, .fullScreenAuxiliary])
        let pointer = NSEvent.mouseLocation
        if place, let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main {
            let area = screen.visibleFrame
            let size = window.frame.size
            // A little above the middle, where AppKit's own centring puts a window.
            let y = area.minY + (area.height - size.height) * 0.62
            window.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: max(area.minY, min(y, area.maxY - size.height))))
        }
        window.orderFrontRegardless()
    }

    @objc private func surfaceWindow(_ window: NSWindow) {
        surface(window)
    }

    /// The first run's practice was switched on for the person; left on, it would keep
    /// the camera running all day with nothing set up.
    private func endWelcomePractice() {
        guard welcomePractice else { return }
        welcomePractice = false
        live.practice = false
    }

    /// The first run is a small window; Settings needs the room.
    private func growSettings() {
        guard let window = settingsWindow, window.isVisible else { return }
        let top = window.frame.maxY
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 560, height: 760))
        frame.origin = NSPoint(x: window.frame.minX, y: top - frame.height)
        if let screen = window.screen?.visibleFrame {
            frame.size.height = min(frame.height, screen.height)
            frame.origin.y = max(screen.minY, min(frame.origin.y, screen.maxY - frame.height))
        }
        window.setFrame(frame, display: true, animate: true)
    }

    /// Asks once. On a first launch this waits for the welcome, so the reason is read before macOS asks.
    private func askForCamera() {
        guard !cameraAsked else { return }
        cameraAsked = true
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                if !granted { Log.write("camera access denied") }
                self.cameraDenied = !granted
                self.apply()
            }
        }
    }

    /// Opening Mudra again while it runs, from Spotlight or Finder, shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    // MARK: Menus

    private func buildStatusMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        watchingItem.target = self
        menu.addItem(watchingItem)
        practiceItem.target = self
        menu.addItem(practiceItem)
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        #if EVAL
        let eval = NSMenu(title: "Eval")
        eval.autoenablesItems = false
        let marks = [
            Self.markItem("That Should Have Fired", #selector(markMissed), NSF16FunctionKey),
            Self.markItem("That Should Not Have Fired", #selector(markWrong), NSF17FunctionKey),
        ]
        let folder = NSMenuItem(title: "Show Recordings", action: #selector(showRecordings), keyEquivalent: "")
        for item in [recordItem, .separator(), marks[0], marks[1], .separator(), thumbsItem, allItem, .separator(), folder] {
            item.target = self
            eval.addItem(item)
        }
        let holder = NSMenuItem(title: "Eval", action: nil, keyEquivalent: "")
        holder.submenu = eval
        menu.addItem(holder)
        menu.addItem(.separator())
        #endif
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        updateItem.target = self
        menu.addItem(updateItem)
        let feedback = NSMenuItem(title: "Send Feedback…", action: #selector(sendFeedback), keyEquivalent: "")
        feedback.target = self
        menu.addItem(feedback)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Mudra", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    /// A menu bar app shows no main menu, but without one the Settings window
    /// has no copy, paste, undo or Command-W.
    private func buildMainMenu() {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(NSMenuItem(title: name, action: action, keyEquivalent: key)) }
            let holder = NSMenuItem()
            holder.submenu = menu
            main.addItem(holder)
        }
        submenu("Mudra", [
            ("Settings…", #selector(openSettings), ","),
            ("Quit Mudra", #selector(NSApplication.terminate(_:)), "q"),
        ])
        submenu("Edit", [
            ("Undo", Selector(("undo:")), "z"),
            ("Redo", Selector(("redo:")), "Z"),
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        submenu("Window", [
            ("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        NSApp.mainMenu = main
    }

    // MARK: State

    /// Brings the camera in line with the settings, then the icon and status text.
    private func apply() {
        let settings = store.settings
        // Practice looks for every pose, switched on or not.
        let poses = live.practice || sampling ? Dictionary(uniqueKeysWithValues: Pose.allCases.map { ($0, Hands.either) }) : settings.enabledHands
        let settingsOpen = settingsWindow?.isVisible == true
        // With Settings open the camera runs even with every gesture off, so a pose can be tried before it is switched on.
        // Looked at every time: the permission can be given or taken away in System Settings while Mudra runs.
        let access = AVCaptureDevice.authorizationStatus(for: .video)
        if cameraAsked { cameraDenied = access == .denied || access == .restricted }
        let wanted = cameraAsked && settings.watching && !resting && screenAwake && !screenLocked && access == .authorized && (!poses.isEmpty || settingsOpen)
        watcher.update(wanted: wanted, cameraID: settings.cameraID, poses: poses, holdTime: settings.holdTime, reportSight: settingsOpen, tour: live.practice && !sampling)
        refresh()
    }

    private func refresh() {
        let settings = store.settings
        let camera: LiveStatus.Camera
        if !cameraAsked {
            camera = .notAsked
        } else if cameraDenied {
            camera = .denied
        } else if !settings.watching {
            camera = .paused
        } else if !screenAwake || screenLocked {
            camera = .screenOff
        } else if resting {
            camera = .resting
        } else {
            switch watcherState {
            case .watching(let name): camera = .watching(camera: name)
            case .noCamera: camera = .noCamera
            case .off: camera = settings.enabledPoses.isEmpty && !live.practice && settingsWindow?.isVisible != true ? .noGestures : .starting
            }
        }
        if live.camera != camera {
            live.camera = camera
            #if EVAL
            // Why there is or is not video from here on: what a later cleanup cannot see in the pictures.
            Recorder.shared.event("state", ["what": String("\(camera)".prefix { $0 != "(" })])
            #endif
        }
        if case .watching = camera {} else if !live.seeing.isEmpty { live.seeing = "" }

        watchingItem.state = settings.watching ? .on : .off
        practiceItem.state = live.practice ? .on : .off
        #if EVAL
        recordItem.state = Recorder.shared.on ? .on : .off
        thumbsItem.title = session.running ? "Stop the Sample Session" : "Sample Session: Thumbs (3 min)"
        allItem.isHidden = session.running
        #endif
        switch camera {
        case .denied: statusLine.title = "No camera access"
        case .noCamera: statusLine.title = "No camera found"
        case .noGestures: statusLine.title = "No gestures switched on"
        case .paused: statusLine.title = "Paused"
        case .resting: statusLine.title = "Resting while you are away"
        default: statusLine.title = lastEvent
        }
        // The icon's state in words too, for VoiceOver and for hovering.
        let state: String
        switch camera {
        case .denied: state = "Mudra: no camera access"
        case .noCamera: state = "Mudra: no camera found"
        case .paused: state = "Mudra: paused"
        case .notAsked: state = "Mudra: waiting for camera access"
        case .noGestures: state = "Mudra: no gestures switched on"
        case .screenOff: state = "Mudra: paused while the screen is off"
        case .resting: state = "Mudra: resting while you are away"
        case .starting, .watching: state = live.practice ? "Mudra: practice mode" : "Mudra: watching"
        }
        statusItem.button?.toolTip = state
        guard !flashing else { return }
        switch camera {
        case .denied, .noCamera: showIcon("exclamationmark.triangle", state)
        case .paused, .noGestures, .notAsked, .resting: showIcon("hand.raised.slash", state)
        default: showIcon(live.practice ? "hand.wave" : "hand.raised", state)
        }
        #if EVAL
        // Mudra works on when the recorder cannot write, so this is the only place it shows.
        if let problem = Recorder.shared.problem {
            statusLine.title = "Not recording: \(problem)"
            if !flashing { showIcon("exclamationmark.triangle", "Mudra is not recording: \(problem)") }
        }
        #endif
    }

    private func showIcon(_ symbol: String, _ description: String = "Mudra") {
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
    }

    private func show(_ sight: CameraWatcher.Sight) {
        guard case .watching = live.camera else { return }
        let seeing: String
        if sight.hands == 0 {
            seeing = "No hand in view"
        } else if let pose = sight.pose {
            let hand = sight.isLeft.map { $0 ? " · left hand" : " · right hand" } ?? ""
            seeing = "Seeing \(pose.emoji) \(pose.name)\(hand)"
        } else {
            seeing = "A hand, but no gesture Mudra knows"
        }
        // This arrives many times a second; redraw Settings only when the words change.
        if seeing != live.seeing { live.seeing = seeing }
    }

    // MARK: Gestures

    /// Carries out a gesture's action, from the camera or from the Test button.
    private func fire(_ pose: Pose, hand: Bool? = nil, test: Bool) {
        let settings = store.settings
        let setting = settings[pose]
        #if EVAL
        if session.running, !test {
            // Shown and heard, as a gesture is in daily use, but nothing runs.
            let which = hand.map { $0 ? " · left hand" : " · right hand" } ?? ""
            if settings.sound { Chime.play(Chime.fired) }
            hud.show("✓ \(pose.emoji)\(which)     \(session.current)", linger: 3)
            return Recorder.shared.event("outcome", ["pose": pose.rawValue, "what": "session"])
        }
        // What became of a fire, never what it runs: a label for the recording.
        func outcome(_ what: String) {
            if !test { Recorder.shared.event("outcome", ["pose": pose.rawValue, "what": what]) }
        }
        #else
        func outcome(_ what: String) {}
        #endif
        if live.practice, !test {
            let which = hand.map { $0 ? "left" : "right" }
            Log.write("practice: \(pose.rawValue) \(which ?? "unknown") hand")
            if live.welcome { live.tried.insert(pose) }
            let name = "\(pose.emoji)  \(pose.name)" + (which.map { " · \($0) hand" } ?? "")
            lastEvent = "Practice: \(name)"
            if settings.sound { Chime.play(Chime.fired) }
            hud.show("Practice: \(name)")
            outcome("practice")
            return refresh()
        }
        // A command or link half typed in Settings is not yet what the person means.
        if !test, settingsWindow?.isKeyWindow == true, settingsWindow?.firstResponder is NSText {
            Log.write("\(pose.rawValue) ignored: a field in Settings is being edited")
            outcome("editing")
            return hud.show("Click outside the text field to use gestures", linger: 3)
        }
        let action = setting.action(isLeft: hand)
        guard test || (settings.watching && setting.hands?.allows(hand) == true) else { return outcome("unset") }
        // Asking for access is fine from the Test button, never from a gesture.
        if test, action.kind == .key { GestureAction.requestKeyAccess() }
        // Name the hand only where the two hands do different things.
        let side = setting.perHand ? (hand == true ? " · left hand" : " · right hand") : ""
        Log.write("\(pose.rawValue)\(side)\(test ? " (test)" : ""): \(action.summary)")

        flashing = true
        showIcon("hand.raised.fill")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.flashing = false
            self.refresh()
        }

        // Say so at once when nothing stands in the way; waiting for the action to
        // report back makes the gesture feel slow.
        let confident = action.blocker == nil
        func confirm() {
            if settings.sound { Chime.play(Chime.fired) }
            if settings.hud { hud.show("\(pose.emoji)  \(pose.name)\(side)") }
        }
        if confident { confirm() }

        action.run { problem in
            let time = self.clock.string(from: Date())
            outcome(problem == nil ? "ran" : "failed")
            if let problem {
                Log.write("\(pose.rawValue) failed: \(problem)")
                self.lastEvent = "\(pose.emoji) \(pose.name) at \(time): \(problem)"
                if settings.sound { Chime.play(Chime.failed) }
                // Long enough to read: it says what to do about it.
                if settings.hud || test { self.hud.show("\(pose.emoji)  \(problem)", linger: 4) }
            } else {
                self.lastEvent = "Last: \(pose.emoji) \(pose.name) at \(time)"
                if !confident { confirm() }
            }
            self.refresh()
        }
    }

    // MARK: Actions

    @objc private func toggleWatching() {
        wake()
        store.settings.watching.toggle()
    }

    /// The question every Mac app asks, as a panel that waits without holding the app up:
    /// gestures, the camera and the timers carry on behind it. It floats above other windows
    /// without taking the keyboard, so a Return typed, or pressed by a gesture, does not answer it.
    private func offerUpdate(_ version: String) {
        if let updateOffer { return surface(updateOffer.window) }
        let alert = NSAlert()
        alert.messageText = "Mudra \(version) is available"
        alert.informativeText = "You have \(Updater.version). Installing takes a few seconds, and Mudra restarts itself."
        let install = alert.addButton(withTitle: "Install and Relaunch")
        install.target = self
        install.action = #selector(installOffered)
        let later = alert.addButton(withTitle: "Later")
        later.target = self
        later.action = #selector(declineOffer)
        later.keyEquivalent = "\u{1b}"
        alert.layout()
        alert.window.level = .floating
        surface(alert.window)
        updateOffer = alert
    }

    @objc private func declineOffer() {
        updateOffer?.window.orderOut(nil)
        updateOffer = nil
    }

    @objc private func installOffered() {
        declineOffer()
        hud.show("Installing the new Mudra…", linger: 4)
        updater.install()
    }

    /// From the menu there is no window to answer in, so the answer is a pill.
    @objc private func updateFromMenu() {
        if case .available(let version) = updater.state { return offerUpdate(version) }
        updater.check(asked: true) { [weak self] state in
            switch state {
            case .current: self?.hud.show("Mudra \(Updater.version) is the newest version")
            case .available(let version): self?.offerUpdate(version)
            case .failed(let problem): self?.hud.show(problem, linger: 4)
            default: break
            }
        }
    }

    @objc private func sendFeedback() {
        NSWorkspace.shared.open(Feedback.url(store.settings, cameras: CameraWatcher.cameras()))
    }

    #if EVAL
    func applicationWillTerminate(_ notification: Notification) {
        Recorder.shared.finish()
    }

    @objc private func toggleRecording() {
        Recorder.shared.on.toggle()
        refresh()
    }

    @objc private func sampleThumbs() {
        if session.running { return session.stop() }
        session.start(SampleSession.cues([.thumbsUp, .thumbsDown], rounds: 4), name: "thumbs", hud: hud)
    }

    @objc private func sampleAll() {
        session.start(SampleSession.cues([.thumbsUp, .thumbsDown, .openPalm, .peace, .horns], rounds: 2), name: "all", hud: hud)
    }

    @objc private func markMissed() { mark("missed", by: "menu") }
    @objc private func markWrong() { mark("wrong", by: "menu") }

    /// `by` says how it was made: a key is pressed within a second of the moment, the menu takes several.
    private func mark(_ what: String, by: String) {
        Recorder.shared.event("mark", ["what": what, "by": by])
        hud.show(what == "missed" ? "Noted: that should have fired" : "Noted: that should not have fired")
    }

    /// The menu shows the key beside the mark; `watchMarkKeys` is what hears it from other apps.
    private static func markItem(_ title: String, _ action: Selector, _ key: Int) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: UnicodeScalar(key).map { String(Character($0)) } ?? "")
        item.keyEquivalentModifierMask = []
        return item
    }

    /// F16 and F17 make the two marks from any app, so that a mark costs one key press at the moment it happens.
    /// A monitor only listens: the key still reaches the app in front, where those two do nothing. macOS lets
    /// an app hear keys in other apps only with the Accessibility permission, the one Press Key uses.
    private func watchMarkKeys() {
        func handle(_ event: NSEvent) -> Bool {
            let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !event.isARepeat, held.isEmpty else { return false }
            switch event.keyCode {
            case 106: mark("missed", by: "key")
            case 64: mark("wrong", by: "key")
            default: return false
            }
            return true
        }
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { _ = handle($0) }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { handle($0) ? nil : $0 }
    }

    @objc private func showRecordings() {
        try? FileManager.default.createDirectory(at: Recorder.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Recorder.folder)
    }
    #endif

    @objc private func togglePractice() {
        live.practice.toggle()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(store: store, live: live, updater: updater) { [weak self] in self?.fire($0, hand: $1, test: true) }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Mudra Settings"
            // A settings window closes; it does not minimise or zoom.
            window.styleMask = [.titled, .closable, .resizable]
            window.standardWindowButton(.zoomButton)?.isEnabled = false
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setContentSize(NSSize(width: 560, height: live.welcome ? 560 : 760))
            settingsWindow = window
        }
        wake()
        live.accessibility = GestureAction.mayPressKeys
        live.cameras = CameraWatcher.cameras()
        live.openAtLogin = SMAppService.mainApp.status == .enabled
        live.loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
        NSApp.activate(ignoringOtherApps: true)
        // An open window stays where the person put it; one being opened goes to them.
        if let settingsWindow { surface(settingsWindow, place: !settingsWindow.isVisible) }
        settingsWindow?.makeKeyAndOrderFront(nil)
        // Do not open with the first text field selected, ready to be typed over.
        settingsWindow?.makeFirstResponder(nil)
        apply()
    }

    func windowWillClose(_ notification: Notification) {
        // Closed before the camera was allowed means "later": the welcome picks up where it
        // was when Settings is next opened. From "Try it" on, a closed window has been seen.
        if !(live.welcome && live.step.rawValue < LiveStatus.Step.practice.rawValue) {
            live.welcome = false
            endWelcomePractice()
        }
        // isVisible is still true here; let the close land first. Dropping the
        // window also stops its view's two-second look at cameras and permissions.
        DispatchQueue.main.async {
            self.settingsWindow = nil
            self.apply()
            // Said once: with the window gone there is nothing on screen but the menu bar icon.
            if !UserDefaults.standard.bool(forKey: "saidWhereItLives") {
                UserDefaults.standard.set(true, forKey: "saidWhereItLives")
                self.hud.show("Mudra keeps running. Find it under the hand in the menu bar.", linger: 5)
            }
        }
    }

    @objc private func screenWasLocked() {
        screenLocked = true
        apply()
    }

    @objc private func screenWasUnlocked() {
        screenLocked = false
        apply()
    }

    @objc private func screenSlept() {
        screenAwake = false
        apply()
    }

    @objc private func screenWoke() {
        screenAwake = true
        wake()
        apply()
    }
}

/// A message written in the person's own mail app. The details under it are there to be read,
/// and deleted, before it is sent; what a gesture is set to do is never among them.
enum Feedback {
    static func url(_ settings: Settings, cameras: [(id: String, name: String)]) -> URL {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var raw = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &raw, &size, nil, 0)
        var arm: Int32 = 0, armSize = MemoryLayout<Int32>.size
        sysctlbyname("hw.optional.arm64", &arm, &armSize, nil, 0)
        let camera = settings.cameraID.map { id in cameras.first { $0.id == id }?.name ?? "one that is not connected" } ?? "Automatic"
        let access: String
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: access = "allowed"
        case .notDetermined: access = "not asked yet"
        default: access = "not allowed"
        }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let lines = [
            "", "", "",
            "--",
            "These details help me fix things. Delete anything you would rather not share.",
            "Mudra \(Updater.version) (\(build))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Mac: \(String(cString: raw)), \(arm == 1 ? "Apple silicon" : "Intel")",
            "Camera: \(camera) (\(cameras.count) found)",
            "Camera access: \(access)",
            "Accessibility access: \(GestureAction.mayPressKeys ? "allowed" : "not allowed")",
            "Gestures switched on: \(settings.enabledPoses.count) of \(Pose.allCases.count)",
            "Hold time: \(settings.holdTime) s",
            "Watching: \(settings.watching ? "on" : "off")",
            "",
            "If something went wrong, press Show Log in Mudra's Settings and attach that file.",
        ]
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = "mudra@adithyan.io"
        parts.queryItems = [
            URLQueryItem(name: "subject", value: "Mudra feedback (\(Updater.version))"),
            URLQueryItem(name: "body", value: lines.joined(separator: "\r\n")),
        ]
        return parts.url ?? URL(string: "mailto:mudra@adithyan.io")!
    }
}
