import Foundation

/// Plain text log in Documents (visible in the Files app), plus a crash log.
enum Log {
    static let url: URL = {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return d.appendingPathComponent("onyx-log.txt")
    }()
    private static let lock = NSLock()
    private static var crashFD: Int32 = -1

    static func start() {
        let prev = url.deletingLastPathComponent().appendingPathComponent("onyx-log-previous.txt")
        try? FileManager.default.removeItem(at: prev)
        try? FileManager.default.moveItem(at: url, to: prev)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        crashFD = open(url.path, O_WRONLY | O_APPEND)
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        write("Onyx \(v) (build \(b)) starting")
        NSSetUncaughtExceptionHandler { e in
            Log.write("CRASH exception: \(e.name.rawValue) \(e.reason ?? "")\n\(e.callStackSymbols.joined(separator: "\n"))")
        }
        for s in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP] {
            signal(s) { sig in
                let msg = "CRASH signal \(sig)\n"
                msg.withCString { p in _ = Darwin.write(Log.crashFD, p, strlen(p)) }
                Thread.callStackSymbols.joined(separator: "\n").withCString { p in _ = Darwin.write(Log.crashFD, p, strlen(p)) }
                signal(sig, SIG_DFL)
                raise(sig)
            }
        }
    }

    static func write(_ s: String) {
        lock.lock(); defer { lock.unlock() }
        let line = "[\(String(format: "%.2f", ProcessInfo.processInfo.systemUptime))] \(s)\n"
        NSLog("%@", s)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(line.data(using: .utf8)!)
            try? h.close()
        }
    }
}
