import AppKit
import CryptoKit
import Foundation
import Security

/// Looks for a newer Mudra and installs it. This is the only part of the app that
/// uses the network: it fetches one small file that names the newest version, and
/// the disk image when the person asks for it. Nothing is sent.
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle, checking, current
        case available(String), downloading(String), installing(String)
        case failed(String)
    }

    private struct Release: Decodable {
        let version: String
        let build: Int
        let url: URL
        let sha256: String
    }

    private struct Problem: Error {
        let text: String
        init(_ text: String) { self.text = text }
    }

    static let feed = URL(string: "https://mudra-updates.adithyan.io/latest.json")!
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    static let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0

    @Published private(set) var state = State.idle
    /// Whether the daily look is switched on, and not held back by the welcome.
    var allowed: () -> Bool = { true }
    /// A newer version was found; the flag says whether it has been announced before.
    var onAvailable: ((String, Bool) -> Void)?
    /// An install that was asked for did not happen; the words say why.
    var onFailure: ((String) -> Void)?

    private var release: Release?
    private var timer: Timer?
    private var lastChecked: Date?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": "Mudra"]
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    /// Looks shortly after launch and then once a day.
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self.lookIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.lookIfDue() }
        timer?.tolerance = 600
    }

    private func lookIfDue() {
        guard allowed() else { return }
        if let lastChecked, Date().timeIntervalSince(lastChecked) < 23 * 3600 { return }
        check(asked: false)
    }

    /// `asked` is a look the person started: only then is a failure worth showing.
    func check(asked: Bool, then done: ((State) -> Void)? = nil) {
        switch state {
        case .checking, .downloading, .installing: return
        default: break
        }
        if asked || state == .idle { state = .checking }
        session.dataTask(with: Self.feed) { data, response, _ in
            let release = data.flatMap { try? JSONDecoder().decode(Release.self, from: $0) }
            DispatchQueue.main.async {
                // An install that began while this was on its way is not to be disturbed.
                switch self.state {
                case .downloading, .installing: return
                default: break
                }
                // The download may only come from where the version file came from, and the
                // version is shown to the person, so it may only look like a version.
                guard (response as? HTTPURLResponse)?.statusCode == 200, let release,
                      release.url.scheme == "https", release.url.host == Self.feed.host,
                      release.version.range(of: "^[0-9][0-9.]{0,11}$", options: .regularExpression) != nil else {
                    // Being offline is ordinary; say so only when asked.
                    if asked {
                        self.state = .failed("Could not check for updates. Is this Mac online?")
                    } else if self.state == .checking {
                        self.state = .idle
                    }
                    done?(self.state)
                    return
                }
                self.lastChecked = Date()
                if release.build > Self.build {
                    self.release = release
                    self.state = .available(release.version)
                    let announced = UserDefaults.standard.string(forKey: "announcedUpdate") == release.version
                    UserDefaults.standard.set(release.version, forKey: "announcedUpdate")
                    Log.write("Mudra \(release.version) is available")
                    self.onAvailable?(release.version, announced)
                } else {
                    self.state = .current
                }
                done?(self.state)
            }
        }.resume()
    }

    /// Downloads the newer version, checks it is really Mudra, swaps it in and starts it.
    func install() {
        guard case .available(let version) = state, let release else { return }
        let app = Bundle.main.bundleURL
        guard !Relocation.misplaced, FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            let text = Relocation.misplaced
                ? "Mudra is running from its disk image. Drag it into Applications, open it from there, then update."
                : "Mudra cannot replace itself where it is. Download the new version from mudra.adithyan.io."
            state = .failed(text)
            onFailure?(text)
            return
        }
        state = .downloading(version)
        session.downloadTask(with: release.url) { file, response, _ in
            do {
                guard let file, (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("The download did not finish. Try again later.") }
                DispatchQueue.main.async { self.state = .installing(version) }
                try self.replace(app, withDiskImage: file, release)
                Log.write("installed Mudra \(version); starting it")
                DispatchQueue.main.async { Relocation.relaunch(app) }
            } catch {
                let text = (error as? Problem)?.text ?? "The update could not be installed: \(error.localizedDescription)"
                Log.write("update failed: \(text)")
                DispatchQueue.main.async {
                    self.state = .failed(text)
                    self.onFailure?(text)
                }
            }
        }.resume()
    }

    private func replace(_ app: URL, withDiskImage download: URL, _ release: Release) throws {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("Mudra-update-\(UUID().uuidString)")
        let image = work.appendingPathComponent("Mudra.dmg"), mount = work.appendingPathComponent("image")
        try files.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        try files.moveItem(at: download, to: image)

        let digest = SHA256.hash(data: try Data(contentsOf: image, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
        guard digest == release.sha256.lowercased() else { throw Problem("The download was damaged on the way. Try again later.") }

        // Signed by the same developer, before the disk image is so much as opened.
        guard let team = Self.teamRequirement, Self.valid(image, team, strict: false) else {
            throw Problem("The download is not a genuine copy of Mudra, so it was not opened.")
        }
        guard Self.run("/usr/bin/hdiutil", "attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path) else {
            throw Problem("The downloaded disk image could not be opened.")
        }
        // Copied next to the app first, so the swap itself is one step on one disk.
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: staging) }
        let fresh = staging.appendingPathComponent("Mudra.app")
        do {
            defer { _ = Self.run("/usr/bin/hdiutil", "detach", mount.path, "-force") }
            let source = mount.appendingPathComponent("Mudra.app")
            let kind = try source.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard kind.isSymbolicLink == false, kind.isDirectory == true else { throw Problem("The download is not a genuine copy of Mudra, so it was not installed.") }
            try files.copyItem(at: source, to: fresh)
        }

        // The copy must be signed by whoever signed this one, and be the version that was promised.
        guard let mine = Self.ownRequirement, Self.valid(fresh, mine, strict: true),
              let notarized = Self.requirement("notarized"), Self.valid(fresh, notarized, strict: false) else {
            throw Problem("The download is not a genuine copy of Mudra, so it was not installed.")
        }
        let bundle = Bundle(url: fresh)
        let build = bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        guard build == String(release.build), release.build > Self.build else { throw Problem("The download is not the version that was announced, so it was not installed.") }

        // The old copy is gone after the swap, so the new one has to be able to run here.
        if let minimum = bundle?.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String {
            let parts = minimum.split(separator: ".").compactMap { Int($0) }
            let needed = OperatingSystemVersion(majorVersion: parts.first ?? 0, minorVersion: parts.count > 1 ? parts[1] : 0, patchVersion: parts.count > 2 ? parts[2] : 0)
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(needed) else {
                throw Problem("Mudra \(release.version) needs macOS \(minimum) or later, so it was not installed.")
            }
        }
        #if arch(arm64)
        let processor = NSBundleExecutableArchitectureARM64
        #else
        let processor = NSBundleExecutableArchitectureX86_64
        #endif
        guard bundle?.executableArchitectures?.contains(NSNumber(value: processor)) == true else {
            throw Problem("Mudra \(release.version) does not run on this Mac's processor, so it was not installed.")
        }

        // New metadata only: nothing of the old copy, such as a download flag, is carried over.
        _ = try files.replaceItemAt(app, withItemAt: fresh, options: .usingNewMetadataOnly)
    }

    private static var ownCode: SecStaticCode? {
        var me: SecCode?, mine: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess else { return nil }
        return mine
    }

    /// This running copy's own signing requirement: the same identifier, signed by the
    /// same developer. An unsigned build has none that a download could meet.
    private static var ownRequirement: SecRequirement? {
        var requirement: SecRequirement?
        guard let ownCode, SecCodeCopyDesignatedRequirement(ownCode, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    /// Anything signed with a Developer ID of the team that signed this copy; the disk image is.
    private static var teamRequirement: SecRequirement? {
        var information: CFDictionary?
        guard let ownCode, SecCodeCopySigningInformation(ownCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let team = (information as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
              team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil else { return nil }
        return requirement("anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"")
    }

    private static func requirement(_ text: String) -> SecRequirement? {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    /// True when what is at `url` is intact and meets the requirement.
    private static func valid(_ url: URL, _ requirement: SecRequirement, strict: Bool) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = strict ? SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode) : []
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    private static func run(_ tool: String, _ arguments: String...) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }
}

/// Where the app runs from. Opened straight from the disk image, it cannot start
/// at login or update itself, and macOS may be running a hidden read-only copy.
enum Relocation {
    private static let home = URL(fileURLWithPath: "/Applications/Mudra.app")

    static var misplaced: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }

    /// Copies this app into Applications, over an older copy if there is one, and starts it there.
    static func moveToApplications() throws {
        let files = FileManager.default
        // A copy that is already there and no older is the one to use; never put an older one over it.
        if let theirs = Bundle(url: home)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String, (Int(theirs) ?? 0) >= Updater.build {
            return relaunch(home)
        }
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: home.deletingLastPathComponent(), create: true)
        defer { try? files.removeItem(at: staging) }
        let copy = staging.appendingPathComponent("Mudra.app")
        try files.copyItem(at: Bundle.main.bundleURL, to: copy)
        // The person has already told macOS to open this download; do not have it ask again for the copy.
        let clear = Process()
        clear.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        clear.arguments = ["-dr", "com.apple.quarantine", copy.path]
        clear.standardError = FileHandle.nullDevice
        try? clear.run()
        clear.waitUntilExit()
        if files.fileExists(atPath: home.path) {
            _ = try files.replaceItemAt(home, withItemAt: copy, options: .usingNewMetadataOnly)
        } else {
            try files.moveItem(at: copy, to: home)
        }
        relaunch(home)
    }

    /// Quits, and opens `app` once this copy has gone.
    static func relaunch(_ app: URL) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"", "sh", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try? task.run()
        NSApp.terminate(nil)
    }
}
