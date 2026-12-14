import Foundation

/// Appends to ~/Library/Logs/Mudra/mudra.log.
enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Mudra/mudra.log")

    private static let handle: FileHandle? = {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        // It is written to for months: past 1 MB, keep only the newest quarter.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 1_000_000,
           let data = try? Data(contentsOf: url) {
            let tail = data.suffix(250_000)
            let start = tail.firstIndex(of: 0x0A).map { $0 + 1 } ?? tail.startIndex
            try? tail[start...].write(to: url, options: .atomic)
        }
        let handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
        return handle
    }()
    private static let queue = DispatchQueue(label: "mudra.log")
    /// Local time with its offset, so the log reads like the clock in the menu bar.
    private static let stamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        return formatter
    }()

    static func write(_ message: String) {
        queue.async {
            handle?.write(Data("\(stamp.string(from: Date())) \(message)\n".utf8))
        }
    }
}
