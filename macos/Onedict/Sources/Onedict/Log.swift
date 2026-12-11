import Foundation

/// File-based diagnostics for the 划词 pipeline (os_log doesn't surface reliably
/// via `log show` for this dev build). Appends to:
///   ~/Library/Application Support/Onedict/diag.log
enum Diag {
    static let swipe = Channel(name: "swipe")
    static let hud = Channel(name: "hud")
    static let file = Channel(name: "file")

    struct Channel {
        let name: String

        private static let url: URL = {
            let dir = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("Onedict", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.appendingPathComponent("diag.log")
        }()

        func log(_ msg: String) {
            let line = "\(Self.stamp()) [\(name)] \(msg)\n"
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: Self.url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: Self.url)
            }
        }

        private static func stamp() -> String {
            let f = DateFormatter()
            f.dateFormat = "HH:mm:ss.SSS"
            return f.string(from: Date())
        }
    }
}
