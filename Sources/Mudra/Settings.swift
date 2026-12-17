import AppKit

enum ActionKind: String, Codable, CaseIterable, Identifiable {
    // Saved by name: only ever add to the end.
    case url, command, key, nothing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .url: return "Open URL"
        case .command: return "Run Command"
        case .key: return "Press Key"
        case .nothing: return "Do Nothing"
        }
    }
}

struct KeyStroke: Codable, Equatable {
    var keyCode: UInt16
    /// NSEvent.ModifierFlags raw value, limited to command, option, control and shift.
    var modifiers: UInt
    var label: String

    static let returnKey = KeyStroke(keyCode: 36, modifiers: 0, label: "Return")
    static let escape = KeyStroke(keyCode: 53, modifiers: 0, label: "Esc")

    init(keyCode: UInt16, modifiers: UInt, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }

    init(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let named: [UInt16: String] = [
            36: "Return", 76: "Enter", 53: "Esc", 48: "Tab", 49: "Space", 51: "Delete", 117: "Forward Delete",
            123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
            115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        ]
        var label = ""
        if flags.contains(.control) { label += "⌃" }
        if flags.contains(.option) { label += "⌥" }
        if flags.contains(.shift) { label += "⇧" }
        if flags.contains(.command) { label += "⌘" }
        label += named[event.keyCode] ?? (event.charactersIgnoringModifiers ?? "?").uppercased()
        self.init(keyCode: event.keyCode, modifiers: flags.rawValue, label: label)
    }
}

/// What a gesture sets off. All three values are kept so switching the kind
/// in Settings does not lose what was typed for another.
struct GestureAction: Codable, Equatable {
    var kind = ActionKind.url
    var url = ""
    var command = ""
    var key: KeyStroke?

    init(kind: ActionKind = .url, url: String = "", command: String = "", key: KeyStroke? = nil) {
        self.kind = kind
        self.url = url
        self.command = command
        self.key = key
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? values.decode(ActionKind.self, forKey: .kind)) ?? .url
        url = (try? values.decode(String.self, forKey: .url)) ?? ""
        command = (try? values.decode(String.self, forKey: .command)) ?? ""
        key = try? values.decode(KeyStroke.self, forKey: .key)
    }
}

extension GestureAction {
    /// Nothing has been filled in for the kind that is chosen.
    var isEmpty: Bool {
        switch kind {
        case .url: return url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .command: return command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .key: return key == nil
        case .nothing: return false
        }
    }

    /// Starting points offered where an action is still empty. Each works on any Mac as it stands,
    /// shows that it worked, and loses nothing if a gesture is misread: nothing here types into
    /// the app in front, locks the screen or needs an app that may not be installed.
    static let examples: [(name: String, action: GestureAction)] = [
        ("Say “Hello”", GestureAction(kind: .command, command: "say Hello from Mudra")),
        ("Open Notes", GestureAction(kind: .command, command: "open -a Notes")),
        ("Open the Downloads Folder", GestureAction(kind: .command, command: "open ~/Downloads")),
        ("Open a Website", GestureAction(kind: .url, url: "https://www.apple.com")),
        ("Show Mission Control (⌃↑)", GestureAction(kind: .key, key: KeyStroke(keyCode: 126, modifiers: NSEvent.ModifierFlags.control.rawValue, label: "⌃↑"))),
    ]

    /// Takes an example's kind and value, keeping what was typed for the other kinds.
    mutating func take(_ example: GestureAction) {
        kind = example.kind
        switch example.kind {
        case .url: url = example.url
        case .command: command = example.command
        case .key: key = example.key
        case .nothing: break
        }
    }
}

/// Which hands set a gesture off.
enum Hands: Equatable {
    case either, left, right, each

    /// `isLeft` is nil when the camera could not tell the hands apart.
    func allows(_ isLeft: Bool?) -> Bool {
        switch self {
        case .either: return true
        case .left: return isLeft == true
        case .right: return isLeft == false
        case .each: return isLeft != nil
        }
    }
}

struct GestureSetting: Codable, Equatable {
    var enabled = false
    /// The action for either hand, or for the right hand when `perHand` is on.
    var action = GestureAction()
    var perHand = false
    var leftAction = GestureAction(kind: .nothing)

    init(enabled: Bool = false, action: GestureAction = GestureAction()) {
        self.enabled = enabled
        self.action = action
    }

    func action(isLeft: Bool?) -> GestureAction {
        perHand && isLeft == true ? leftAction : action
    }

    /// The hands worth watching for; nil when the gesture is off or has nothing to do.
    var hands: Hands? {
        guard enabled else { return nil }
        let right = action.kind != .nothing, left = leftAction.kind != .nothing
        guard perHand else { return right ? .either : nil }
        if right && left { return .each }
        return right ? .right : left ? .left : nil
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? values.decode(Bool.self, forKey: .enabled)) ?? false
        action = (try? values.decode(GestureAction.self, forKey: .action)) ?? GestureAction()
        perHand = (try? values.decode(Bool.self, forKey: .perHand)) ?? false
        leftAction = (try? values.decode(GestureAction.self, forKey: .leftAction)) ?? GestureAction(kind: .nothing)
    }
}

/// Everything the user can change. A key missing from the file takes its default,
/// so a hand-edited or older file still loads.
struct Settings: Codable, Equatable {
    var watching = true
    /// Short enough to feel immediate; the stillness rule in HoldGesture is what keeps it from firing in passing.
    var holdTime = 0.2
    var sound = true
    var hud = true
    /// A camera's unique ID; nil follows the system default.
    var cameraID: String?
    /// Minutes with no hand in view and no keyboard or mouse input before the camera rests; 0 never rests.
    var restAfter = 30.0
    /// The daily look for a newer version; the app's only use of the network.
    var checkForUpdates = true
    /// Set when the first run's welcome has been finished; until then it is shown at launch.
    var welcomeSeen = false
    var gestures = Settings.defaultGestures

    /// Every gesture starts switched off with nothing to do: what a gesture runs is the person's choice,
    /// and a preset for one particular app only raises the question of why it is there.
    static let defaultGestures: [String: GestureSetting] = [
        Pose.openPalm.rawValue: GestureSetting(),
        Pose.peace.rawValue: GestureSetting(),
        Pose.thumbsUp.rawValue: GestureSetting(action: GestureAction(kind: .key, key: .returnKey)),
        Pose.horns.rawValue: GestureSetting(),
        Pose.thumbsDown.rawValue: GestureSetting(action: GestureAction(kind: .key, key: .escape)),
        Pose.littleFinger.rawValue: GestureSetting(),
        Pose.indexFinger.rawValue: GestureSetting(),
    ]

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        watching = (try? values.decode(Bool.self, forKey: .watching)) ?? true
        holdTime = min(1.5, max(0.2, (try? values.decode(Double.self, forKey: .holdTime)) ?? 0.2))
        sound = (try? values.decode(Bool.self, forKey: .sound)) ?? true
        hud = (try? values.decode(Bool.self, forKey: .hud)) ?? true
        cameraID = try? values.decode(String.self, forKey: .cameraID)
        restAfter = max(0, (try? values.decode(Double.self, forKey: .restAfter)) ?? 30)
        checkForUpdates = (try? values.decode(Bool.self, forKey: .checkForUpdates)) ?? true
        // A file from before this was recorded belongs to someone who has been through it.
        welcomeSeen = (try? values.decode(Bool.self, forKey: .welcomeSeen)) ?? true
        gestures = Settings.defaultGestures.merging((try? values.decode([String: GestureSetting].self, forKey: .gestures)) ?? [:]) { $1 }
    }

    subscript(pose: Pose) -> GestureSetting {
        get { gestures[pose.rawValue] ?? GestureSetting() }
        set { gestures[pose.rawValue] = newValue }
    }

    var enabledHands: [Pose: Hands] {
        var hands: [Pose: Hands] = [:]
        for pose in Pose.allCases { hands[pose] = self[pose].hands }
        return hands
    }

    var enabledPoses: Set<Pose> { Set(enabledHands.keys) }
}

/// Loads and saves ~/Library/Application Support/Mudra/settings.json.
final class SettingsStore: ObservableObject {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Mudra/settings.json")

    var onChange: (() -> Void)?
    /// True until the welcome has been finished on this Mac. A file can exist before that:
    /// choosing a camera during the welcome saves one.
    let firstRun: Bool
    /// True when the file was there but could not be read, and was set aside.
    private(set) var unreadable = false
    static let asideURL = url.deletingLastPathComponent().appendingPathComponent("settings.broken.json")

    @Published var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            save()
            onChange?()
        }
    }

    init() {
        let url = Self.url
        guard let data = try? Data(contentsOf: url) else {
            settings = Settings()
            firstRun = true
            return
        }
        if let loaded = try? JSONDecoder().decode(Settings.self, from: data) {
            settings = loaded
            firstRun = !loaded.welcomeSeen
        } else {
            // Keep what was there: it may be a hand edit with a typo in it.
            let aside = Self.asideURL
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
            Log.write("settings.json could not be read; moved to settings.broken.json and started from defaults")
            var fresh = Settings()
            fresh.welcomeSeen = true
            settings = fresh
            firstRun = false
            unreadable = true
        }
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(settings).write(to: Self.url, options: .atomic)
        } catch {
            Log.write("could not save settings: \(error.localizedDescription)")
        }
    }
}
