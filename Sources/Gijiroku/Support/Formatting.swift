import Foundation

enum Fmt {
    /// 75 → "01:15", 3725 → "1:02:05"
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }

    /// 3725 → "62分"
    static func minutes(_ seconds: TimeInterval) -> String {
        L("\(max(1, Int((seconds / 60).rounded())))分")
    }

    static let idFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        return f
    }()

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let isoMinuteFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f
    }()

    static let listFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d (E) HH:mm"
        return f
    }()
}

enum AppPaths {
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Gijiroku", isDirectory: true)
    }

    static var recordings: URL { support.appendingPathComponent("Recordings", isDirectory: true) }
    static var workerEnvironment: URL { support.appendingPathComponent("worker-venv", isDirectory: true) }

    static func ensure(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}
