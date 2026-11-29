import Foundation

/// A small local trace of what Waly sees while circling, for diagnosing "nothing happened" reports.
/// Lives in ~/Library/Logs/Orion/waly-debug.log, never leaves the Mac, and is trimmed when it grows.
enum WalyDebugLog {
    private static let queue = DispatchQueue(label: "orion.waly-debug-log")
    private static let url: URL? = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
        .appending(path: "Logs/Orion/waly-debug.log")
    /// Only the app writes it; test runs would bury the real attempts.
    private static let enabled = Bundle.main.bundleIdentifier?.hasPrefix("com.orion.app") == true

    static func write(_ line: @autoclosure () -> String) {
        guard enabled else { return }
        let message = line()
        let now = Date()
        queue.async {
            guard let url else { return }
            // Made on the log's own queue each time, so no formatter is shared across threads.
            let stamp = ISO8601DateFormatter()
            stamp.formatOptions = [.withTime, .withColonSeparatorInTime, .withFractionalSeconds]
            let text = "\(stamp.string(from: now)) \(message)\n"
            let directory = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int, size > 200_000 {
                try? FileManager.default.removeItem(at: url)
            }
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(text.utf8))
            } else {
                try? Data(text.utf8).write(to: url)
            }
        }
    }
}
