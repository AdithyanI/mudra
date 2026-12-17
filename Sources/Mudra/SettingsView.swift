import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// What the Settings window shows beyond the saved settings.
final class LiveStatus: ObservableObject {
    enum Camera: Equatable {
        case paused, noGestures, screenOff, denied, noCamera, starting, notAsked, resting
        case watching(camera: String)
    }

    var onPracticeChange: (() -> Void)?

    @Published var camera = Camera.starting
    /// Gestures are named on screen but set nothing off. Not saved: a restart is always back to normal.
    @Published var practice = false { didSet { onPracticeChange?() } }
    /// What the camera sees right now, in words; empty while it is off.
    @Published var seeing = ""
    @Published var accessibility = GestureAction.mayPressKeys
    @Published var cameras: [(id: String, name: String)] = []
    /// Shown at the top of Settings on the first launch.
    @Published var welcome = false { didSet { if !welcome { onWelcomeDone?() } } }
    var onWelcomeDone: (() -> Void)?
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled

    /// The first run goes one step at a time.
    enum Step: Int { case hello, camera, practice, keys, done }
    @Published var step = Step.hello
    /// The gestures the person has made during the first run.
    @Published var tried: Set<Pose> = []
    /// The ones the first run asks for: those that have been seen working reliably.
    static let tour: [Pose] = [.openPalm, .peace, .horns]
    var onAskCamera: (() -> Void)?
    var onSurface: (() -> Void)?
    var onLook: (() -> Void)?

    func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Log.write("could not change open at login: \(error.localizedDescription)")
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
        loginNeedsApproval = on && SMAppService.mainApp.status == .requiresApproval
    }
    /// macOS has the login item but will not run it until the person allows it in System Settings.
    @Published var loginNeedsApproval = false
}

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var live: LiveStatus
    @ObservedObject var updater: Updater
    let test: (Pose, Bool?) -> Void

    private let everyTwoSeconds = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if live.welcome {
                WelcomeView(store: store, live: live)
            } else {
                settings
            }
        }
        .frame(width: 560)
        .frame(minHeight: 480, idealHeight: 780)
        .onReceive(everyTwoSeconds) { _ in
            // macOS does not announce these; look while the window is up.
            let allowed = GestureAction.mayPressKeys
            if allowed != live.accessibility { live.accessibility = allowed }
            let cameras = CameraWatcher.cameras()
            if cameras.map(\.id) != live.cameras.map(\.id) { live.cameras = cameras }
            if live.welcome { live.onLook?() }
        }
    }

    private var settings: some View {
        Form {
            Section {
                status
                Toggle("Watch for gestures", isOn: $store.settings.watching)
                Toggle(isOn: $live.practice) {
                    Text("Practice mode")
                    Text("Shows the name of each gesture it sees, here and on screen. Actions do not run.")
                }
                if !live.welcome, store.settings.enabledPoses.isEmpty {
                    Label {
                        Text("No gesture is switched on yet. Switch one on below and choose what it does.")
                    } icon: {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                    }
                }
                if case .available(let version) = updater.state {
                    HStack {
                        Label {
                            Text("Mudra \(version) is available.")
                        } icon: {
                            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                        }
                        Spacer()
                        Button("Install and Relaunch") { updater.install() }
                    }
                }
                if store.unreadable {
                    HStack {
                        Label {
                            Text("Your settings file could not be read, so Mudra started fresh. The old file was kept.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                        }
                        Spacer()
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([SettingsStore.asideURL]) }
                    }
                }
                if live.camera == .denied {
                    notice("Mudra needs the camera to see your hand.", button: "Open Camera Settings…", pane: "Privacy_Camera")
                }
                if !live.accessibility, needsAccessibility {
                    notice("Pressing keys for you needs Accessibility access.", button: "Open Accessibility Settings…", pane: "Privacy_Accessibility") {
                        GestureAction.requestKeyAccess()
                    }
                }
            }

            Section {
                ForEach(Pose.allCases) { pose in
                    GestureRow(pose: pose, setting: binding(pose), mayPressKeys: live.accessibility, test: { test(pose, $0) })
                }
            } header: {
                Text("Gestures")
            } footer: {
                Text("Switch a gesture on to choose what it does. Hold it still to run its action; nothing else runs until you lower your hand.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section("Recognition") {
                LabeledContent {
                    HStack {
                        // Snapped here, not with the slider's own step, which would draw a tick for every one of them.
                        Slider(value: Binding(get: { store.settings.holdTime }, set: { store.settings.holdTime = ($0 * 20).rounded() / 20 }), in: 0.2...1.5)
                            .accessibilityLabel("Hold time")
                        Text("\(store.settings.holdTime, format: .number.precision(.fractionLength(2))) s")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                } label: {
                    Text("Hold time")
                }
                Picker(selection: $store.settings.restAfter) {
                    Text("After 15 Minutes").tag(15.0)
                    Text("After 30 Minutes").tag(30.0)
                    Text("After 1 Hour").tag(60.0)
                    Text("Never").tag(0.0)
                    // A value set by hand in the file still shows.
                    if ![0, 15, 30, 60].contains(store.settings.restAfter) {
                        Text("After \(store.settings.restAfter, format: .number) Minutes").tag(store.settings.restAfter)
                    }
                } label: {
                    Text("Switch the camera off when you are away")
                    Text("With no hand in view and no typing or mouse movement. It comes back when you touch the keyboard or mouse.")
                }
                Picker("Camera", selection: $store.settings.cameraID) {
                    Text("Automatic").tag(String?.none)
                    ForEach(live.cameras, id: \.id) { camera in
                        Text(camera.name).tag(String?.some(camera.id))
                    }
                }
            }

            Section("When a gesture runs") {
                Toggle("Play a sound", isOn: $store.settings.sound)
                Toggle("Show its name on screen", isOn: $store.settings.hud)
            }

            #if EVAL
            EvalSection()
            #endif

            Section("General") {
                Toggle("Open Mudra at login", isOn: Binding(get: { live.openAtLogin }, set: live.setOpenAtLogin))
                    .disabled(Relocation.misplaced)
                if Relocation.misplaced {
                    Text("Move Mudra to Applications to open it at login.").font(.subheadline).foregroundStyle(.secondary)
                }
                if live.loginNeedsApproval {
                    HStack {
                        Label {
                            Text("macOS wants your approval before Mudra can open at login.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                        }
                        Spacer()
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                Toggle(isOn: $store.settings.checkForUpdates) {
                    Text("Check for updates automatically")
                    Text("Once a day Mudra fetches the number of its newest version from mudra-updates.adithyan.io. That, and the download when you install an update, are the only connections Mudra makes.")
                }
                update
            }

            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.privacyLine)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Link("mudra.adithyan.io", destination: URL(string: "https://mudra.adithyan.io")!)
                            Text("·").foregroundStyle(.tertiary)
                            // Opens the person's own mail app; Mudra sends nothing itself.
                            Link("Send Feedback", destination: Feedback.url(store.settings, cameras: live.cameras))
                        }
                    }
                    .font(.footnote)
                    Spacer()
                    Button("Show Log") { NSWorkspace.shared.open(Log.url) }
                }
            }
        }
        .formStyle(.grouped)
    }

    #if EVAL
    private static let privacyLine = "Eval build: what the camera sees can be recorded to this Mac, as set above. Nothing is sent anywhere."
    #else
    private static let privacyLine = "Frames are analysed on this Mac and never stored or sent anywhere."
    #endif

    /// The version, what is known about a newer one, and the one thing to do about it.
    private var update: some View {
        let (line, button, busy): (String, String?, Bool) = {
            switch updater.state {
            case .idle: return ("", "Check Now", false)
            case .checking: return ("Checking…", nil, true)
            case .current: return ("This is the newest version.", "Check Now", false)
            case .available(let version): return ("Mudra \(version) is available.", "Install and Relaunch", false)
            case .downloading(let version): return ("Downloading Mudra \(version)…", nil, true)
            case .installing(let version): return ("Installing Mudra \(version)…", nil, true)
            case .failed(let problem): return (problem, "Try Again", false)
            }
        }()
        return LabeledContent {
            if busy { ProgressView().controlSize(.small) }
            if let button {
                Button(button) {
                    if case .available = updater.state { updater.install() } else { updater.check(asked: true) }
                }
            }
        } label: {
            Text("Version \(Updater.version)")
            if !line.isEmpty { Text(line) }
        }
    }

    private var needsAccessibility: Bool {
        Pose.allCases.contains {
            let setting = store.settings[$0]
            return setting.enabled && (setting.action.kind == .key || (setting.perHand && setting.leftAction.kind == .key))
        }
    }

    private func binding(_ pose: Pose) -> Binding<GestureSetting> {
        Binding(get: { store.settings[pose] }, set: { store.settings[pose] = $0 })
    }

    private var status: some View {
        let (symbol, color, title): (String, Color, String) = {
            switch live.camera {
            case .watching(let camera):
                return live.practice ? ("hand.wave.fill", .green, "Practising with \(camera)") : ("circle.fill", .green, "Watching with \(camera)")
            case .starting: return ("circle.fill", .secondary, "Starting the camera…")
            case .notAsked: return ("circle.fill", .secondary, "The camera is off until you continue.")
            case .paused: return ("pause.circle.fill", .secondary, "Paused. The camera is off.")
            case .noGestures: return ("pause.circle.fill", .secondary, "No gestures switched on. The camera is off.")
            case .screenOff: return ("moon.fill", .secondary, "Screen is off. The camera is off.")
            case .resting: return ("moon.zzz.fill", .secondary, "Resting while you are away. The camera is off.")
            case .denied: return ("exclamationmark.triangle.fill", .orange, "No camera access")
            case .noCamera: return ("exclamationmark.triangle.fill", .orange, "No camera found")
            }
        }()
        // The live line sits under the title, not under the dot.
        return Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if live.camera == .noCamera {
                    Text("Connect a camera, or choose one under Camera below.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if !live.seeing.isEmpty {
                    Text(live.seeing)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .padding(.vertical, 2)
    }

    private func notice(_ text: String, button: String, pane: String, first: @escaping () -> Void = {}) -> some View {
        HStack {
            // Colour on the symbol only: orange words on this background are too faint to read.
            Label {
                Text(text)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
            }
            Spacer()
            Button(button) {
                first()
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
            }
        }
    }
}

/// The first run, one step at a time: what Mudra is, the camera, three gestures to try, and where to go next.
private struct WelcomeView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var live: LiveStatus

    @State private var askedForKeys = false

    private var allTried: Bool { LiveStatus.tour.allSatisfy(live.tried.contains) }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            Group {
                switch live.step {
                case .hello: hello
                case .camera: camera
                case .practice: practice
                case .keys: keys
                case .done: done
                }
            }
            .frame(maxWidth: 400)
            Spacer(minLength: 24)
            HStack(spacing: 8) {
                ForEach(0..<5) { index in
                    Circle()
                        .fill(index == live.step.rawValue ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(live.step.rawValue + 1) of 5")
            .padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .multilineTextAlignment(.center)
        .animation(.easeOut(duration: 0.2), value: live.step)
        .onChange(of: live.camera) { _, camera in
            // The camera was allowed: move on without another click.
            if live.step == .camera, camera != .notAsked, camera != .denied {
                live.step = .practice
                live.onSurface?()
            }
        }
        .onChange(of: live.accessibility) { _, allowed in
            if live.step == .keys, allowed {
                live.step = .done
                live.onSurface?()
            }
        }
    }

    private func page<Art: View, Extra: View>(_ title: String, _ text: String, @ViewBuilder art: () -> Art, @ViewBuilder extra: () -> Extra) -> some View {
        VStack(spacing: 14) {
            art()
            Text(title).font(.title.bold())
            Text(text).font(.title3).foregroundStyle(.secondary)
            extra()
        }
    }

    private func next(_ title: String, to step: LiveStatus.Step) -> some View {
        Button(title) { live.step = step }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 10)
    }

    private var hello: some View {
        page("Welcome to Mudra", "Hand gestures that run things on your Mac.") {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
        } extra: {
            Text("Everything the camera sees stays on this Mac.")
                .foregroundStyle(.secondary)
            next("Get Started", to: .camera)
        }
    }

    private var camera: some View {
        page("Let Mudra see your hand", live.camera == .denied ? "Camera access is switched off for Mudra." : "macOS asks once. The camera light is on whenever Mudra is watching.") {
            Image(systemName: "camera.fill").font(.system(size: 52)).foregroundStyle(.tint).accessibilityHidden(true)
        } extra: {
            if live.camera == .denied {
                Button("Open Camera Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                }
                .controlSize(.large)
                .padding(.top, 10)
            } else {
                Button("Allow Camera") { live.onAskCamera?() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 10)
            }
        }
    }

    private var practice: some View {
        page(allTried ? "All three work" : "Try it", allTried ? "That is all there is to it." : "Hold each sign up to the camera for a moment. Nothing runs yet.") {
            EmptyView()
        } extra: {
            VStack(spacing: 0) {
                ForEach(LiveStatus.tour) { pose in
                    HStack(spacing: 12) {
                        Image(nsImage: PoseGlyph.image(pose, size: 36)).frame(width: 38).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pose.name).font(.headline)
                            Text(pose.howTo).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: live.tried.contains(pose) ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(live.tried.contains(pose) ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                            .accessibilityLabel(live.tried.contains(pose) ? "Done" : "Not yet")
                    }
                    .padding(.vertical, 8)
                    if pose != LiveStatus.tour.last { Divider() }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .animation(.easeOut(duration: 0.2), value: live.tried)

            // What the camera makes of it right now, or why it cannot.
            Text(seeing).font(.subheadline).foregroundStyle(.secondary)
            if live.camera == .noCamera || live.cameras.count > 1 {
                Picker("Camera", selection: $store.settings.cameraID) {
                    Text("Automatic").tag(String?.none)
                    ForEach(live.cameras, id: \.id) { camera in
                        Text(camera.name).tag(String?.some(camera.id))
                    }
                }
                .fixedSize()
            }
            if allTried {
                next("Continue", to: afterPractice)
            } else {
                Button("Skip") { live.step = afterPractice }.controlSize(.large).padding(.top, 10)
            }
        }
    }

    /// The question about keys is only put to someone who has not answered it already.
    private var afterPractice: LiveStatus.Step { live.accessibility ? .done : .keys }

    /// Optional, unlike the camera: only the Press Key action needs it.
    private var keys: some View {
        page("Let gestures press keys", "Optional. A gesture can press a keyboard shortcut for you, and macOS asks your permission for that.") {
            Image(systemName: "keyboard.fill").font(.system(size: 52)).foregroundStyle(.tint).accessibilityHidden(true)
        } extra: {
            Text(askedForKeys ? "Switch Mudra on in the list that opened, then come back here." : "Opening links and running commands work without it.")
                .foregroundStyle(.secondary)
            Button("Allow Accessibility…") {
                askedForKeys = true
                GestureAction.requestKeyAccess()
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 10)
            Button(askedForKeys ? "Continue" : "Skip") { live.step = .done }.controlSize(.large)
        }
    }

    private var seeing: String {
        switch live.camera {
        case .noCamera: return "No camera found. Connect one, or choose one below."
        case .denied: return "Mudra has no camera access."
        case .watching: return live.seeing.isEmpty ? "Looking for a hand…" : live.seeing
        default: return "Starting the camera…"
        }
    }

    /// Quiet, with the name underlined so it reads as something to click.
    private static let credit: AttributedString = {
        var text = (try? AttributedString(markdown: "Made by [Adithyan](https://adithyan.io) in Berlin")) ?? AttributedString("Made by Adithyan in Berlin")
        for run in text.runs where run.link != nil { text[run.range].underlineStyle = .single }
        return text
    }()

    private var done: some View {
        page("You're set", "Now choose what each gesture does: open a link, run a command or press a key.") {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(.green).accessibilityHidden(true)
        } extra: {
            // The app has no Dock icon and no window of its own: say where it went, with the icon itself.
            VStack(spacing: 8) {
                // A picture of the right end of a menu bar, with Mudra's icon ringed.
                HStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "hand.raised")
                        .foregroundStyle(.primary)
                        .padding(6)
                        .overlay(Circle().strokeBorder(.tint, lineWidth: 2))
                    Group {
                        Image(systemName: "wifi")
                        Image(systemName: "battery.75percent")
                        Image(systemName: "magnifyingglass")
                        Text("9:41").monospacedDigit()
                    }
                    .foregroundStyle(.tertiary)
                }
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
                .frame(maxWidth: 300)
                .accessibilityHidden(true)
                Text("Look for this icon in the menu bar.\nSettings and updates live there.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2)
            Toggle("Open Mudra at login", isOn: Binding(get: { live.openAtLogin }, set: live.setOpenAtLogin))
                .toggleStyle(.checkbox)
                // From the disk image there is nothing lasting to open at login.
                .disabled(Relocation.misplaced)
                .padding(.top, 4)
            if Relocation.misplaced {
                Text("Move Mudra to Applications to open it at login.").font(.subheadline).foregroundStyle(.secondary)
            }
            Button("Set Up Gestures") { live.welcome = false }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 10)
            Text(Self.credit)
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .tint(.secondary)
                .padding(.top, 6)
        }
    }
}

private struct GestureRow: View {
    let pose: Pose
    @Binding var setting: GestureSetting
    /// Passed down so the rows redraw when the permission is given.
    let mayPressKeys: Bool
    /// Runs the action now; the argument says which hand's, nil when both hands share one.
    let test: (Bool?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                // A fixed column, so the lines below can start exactly under the name.
                Image(nsImage: PoseGlyph.image(pose, size: 36)).frame(width: 38).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pose.name).font(.headline)
                    Text(pose.howTo)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if setting.enabled {
                    Picker("Hands", selection: $setting.perHand) {
                        Text("Either Hand").tag(false)
                        Text("Each Hand").tag(true)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("Each Hand gives your left and right hand an action of their own")
                    .accessibilityLabel("Hands for \(pose.name)")
                }
                Toggle(pose.name, isOn: $setting.enabled).labelsHidden()
            }
            // A gesture that is off is one line; its action appears when it is switched on.
            if setting.enabled {
                VStack(alignment: .leading, spacing: 8) {
                    if setting.perHand {
                        ActionLine(name: "\(pose.name), right hand", hand: "Right Hand", action: $setting.action, mayPressKeys: mayPressKeys) { test(false) }
                        ActionLine(name: "\(pose.name), left hand", hand: "Left Hand", action: $setting.leftAction, mayPressKeys: mayPressKeys) { test(true) }
                    } else {
                        ActionLine(name: pose.name, hand: nil, action: $setting.action, mayPressKeys: mayPressKeys) { test(nil) }
                    }
                }
                .onChange(of: setting.perHand) { _, perHand in
                    // "Do Nothing" is only offered per hand; one action for both has the switch instead.
                    if !perHand, setting.action.kind == .nothing { setting.action.kind = .url }
                }
                // Under the name, so the picture column reads as a list of gestures.
                .padding(.leading, 50)
            }
        }
        .padding(.vertical, 4)
        .animation(.easeOut(duration: 0.18), value: setting.enabled)
        .animation(.easeOut(duration: 0.18), value: setting.perHand)
    }
}

/// One action and its Run button; `hand` names the line when each hand has its own.
private struct ActionLine: View {
    let name: String
    let hand: String?
    @Binding var action: GestureAction
    let mayPressKeys: Bool
    let test: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            line
            hint
        }
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let hand {
                Text(hand)
                    .foregroundStyle(.secondary)
                    .frame(width: 78, alignment: .leading)
                    .accessibilityHidden(true)
            }
            // One width for every kind, so whatever follows starts at the same place on every line.
            // The menu draws its words 11 points in from its edge; pull it back under the gesture's name.
            Picker("Action", selection: $action.kind) {
                ForEach(ActionKind.allCases.filter { hand != nil || $0 != .nothing }) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .frame(width: 124, alignment: .leading)
            .padding(.leading, hand == nil ? -11 : -7)
            .accessibilityLabel("Action for \(name)")
            switch action.kind {
            case .url:
                TextField("URL", text: $action.url, prompt: Text("https://…"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("URL for \(name)")
            case .command:
                TextField("Command", text: $action.command, prompt: Text("open -a Notes"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))
                    .accessibilityLabel("Command for \(name)")
            case .key:
                KeyRecorder(key: $action.key)
                    .accessibilityLabel("Key for \(name)")
                    .accessibilityValue(action.key?.label ?? "none")
                Spacer()
            case .nothing:
                Spacer()
            }
            // Hidden, not removed, where there is nothing to run: the buttons above and below stay in line.
            Button("Run", action: test)
                .help("Run this action now, without the gesture")
                .accessibilityLabel("Run the action for \(name)")
                .opacity(action.kind == .nothing ? 0 : 1)
                .disabled(action.kind == .nothing || action.isEmpty)
                .accessibilityHidden(action.kind == .nothing)
        }
    }

    /// Under the line it belongs to, starting where that line's action menu starts.
    @ViewBuilder private var hint: some View {
        if action.isEmpty {
            // Nothing chosen yet is not a fault: offer somewhere to start.
            Menu {
                ForEach(GestureAction.examples, id: \.name) { example in
                    Button(example.name) { action.take(example.action) }
                }
            } label: {
                // A helper, not a second setting: smaller and quieter than the action menu above it.
                HStack(spacing: 3) {
                    Text("Try an Example")
                    Image(systemName: "chevron.down").imageScale(.small)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.leading, hand == nil ? 0 : 90)
            .accessibilityLabel("Examples for \(name)")
        } else if action.kind == .key, !mayPressKeys {
            // The permission is asked for here, where it is first needed, not at first launch.
            HStack(spacing: 8) {
                Label {
                    Text("Pressing keys needs Accessibility access.").foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                }
                .font(.subheadline)
                Button("Allow…") {
                    GestureAction.requestKeyAccess()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
                .controlSize(.small)
                .accessibilityLabel("Allow Accessibility access for \(name)")
            }
            .padding(.leading, hand == nil ? 0 : 86)
        } else if let blocker = action.blocker {
            // Say what is missing here, not only when the gesture is made.
            Label {
                Text(blocker).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
            }
            .font(.subheadline)
            .padding(.leading, hand == nil ? 0 : 86)
        }
    }
}

/// A well that takes the next key press as the key to send. Drawn as a field, not a
/// button: what it shows is a value, and a button reading "Return" looks like it presses Return.
private struct KeyRecorder: View {
    @Binding var key: KeyStroke?
    @State private var monitor: Any?

    var body: some View {
        Button {
            monitor == nil ? start() : stop()
        } label: {
            Text(monitor != nil ? "Type Shortcut…" : key?.label ?? "Click to Record")
                .foregroundStyle(monitor == nil && key != nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(minWidth: 112, minHeight: 22)
                .padding(.horizontal, 6)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(monitor != nil ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.18)), lineWidth: monitor != nil ? 2 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Click, then press the key or shortcut this gesture should send")
        .onDisappear(perform: stop)
    }

    private func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            key = KeyStroke(event: event)
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

#if EVAL
/// The eval build's own settings: whether and where it records. Kept in the app's defaults, which `Recorder` reads.
private struct EvalSection: View {
    @AppStorage("record") private var record = true
    @AppStorage("evalClips") private var clips = true
    @AppStorage("evalKeepAll") private var keepAll = true
    @AppStorage("evalAllFrames") private var allFrames = true
    @AppStorage("evalFolder") private var folder = ""

    var body: some View {
        Section("Eval build") {
            Toggle(isOn: $record) {
                Text("Record what the camera sees")
                Text("The hand points of every analysed frame, what fired, and what you mark from the menu's Eval submenu. scripts/eval.sh replays it against the current rules.")
            }
            Toggle(isOn: $clips) {
                Text("Keep video too")
                Text("What the camera saw, in ten-second clips. Nothing kept is ever removed, so point this at a disk with room.")
            }
            .disabled(!record)
            Toggle(isOn: $keepAll) {
                Text("Keep video with no hand in it")
                Text("Off: only video around a hand, fire or mark is kept, from 30 seconds before, and the rest is deleted.")
            }
            .disabled(!record || !clips)
            Toggle(isOn: $allFrames) {
                Text("Film every camera frame")
                Text("Off: only the frames Mudra analyses, about four a second while no hand is in view.")
            }
            .disabled(!record || !clips)
            LabeledContent("Save to") {
                HStack {
                    Text(folder.isEmpty ? "Application Support/Mudra/eval" : (folder as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Button("Choose…", action: choose)
                    if !folder.isEmpty { Button("Default") { folder = "" } }
                    Button("Show") {
                        try? FileManager.default.createDirectory(at: Recorder.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(Recorder.folder)
                    }
                }
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Record Here"
        panel.directoryURL = Recorder.folder
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}
#endif
