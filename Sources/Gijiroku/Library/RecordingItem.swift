import Foundation

enum AudioSource: String, Codable, CaseIterable, Identifiable {
    case microphone, system, file
    var id: String { rawValue }

    var label: String {
        switch self {
        case .microphone: "マイク"
        case .system: "システム音声"
        case .file: "ファイル"
        }
    }

    var fileName: String {
        switch self {
        case .microphone: "mic.caf"
        case .system: "system.caf"
        case .file: "imported.caf"
        }
    }
}

/// A summary that waits for AC power (a local engine was chosen while on battery).
struct PendingSummary: Codable, Hashable {
    var engine: EngineChoice
    var template: String
    var queuedAt: Date
}

/// One recording and everything produced from it. Stored as `meta.json` in its own folder.
struct RecordingItem: Codable, Identifiable, Hashable {
    enum Status: String, Codable {
        case recording, recorded, transcribing, transcribed, waitingPower, summarizing, done, failed

        var label: String {
            switch self {
            case .recording: "録音中"
            case .recorded: "文字起こし待ち"
            case .transcribing: "文字起こし中"
            case .transcribed: "要約待ち"
            case .waitingPower: "電源待ち"
            case .summarizing: "要約中"
            case .done: "完了"
            case .failed: "エラー"
            }
        }
    }

    var id: String
    var createdAt: Date
    var duration: TimeInterval = 0
    var sources: [AudioSource]
    var language: String
    var status: Status = .recording
    var title: String?
    var minutesPath: String?
    var engine: String?
    var errorMessage: String?
    var pendingSummary: PendingSummary?
    /// Original file name for imported audio.
    var importedFrom: String?

    var folder: URL { AppPaths.recordings.appendingPathComponent(id, isDirectory: true) }
    var trackURLs: [URL] { sources.map { folder.appendingPathComponent($0.fileName) } }
    var transcriptURL: URL { folder.appendingPathComponent("transcript.json") }
    var transcriptTextURL: URL { folder.appendingPathComponent("transcript.txt") }
    var metaURL: URL { folder.appendingPathComponent("meta.json") }

    var displayTitle: String { title ?? "録音 \(Fmt.listFormatter.string(from: createdAt))" }
    var hasTranscript: Bool { FileManager.default.fileExists(atPath: transcriptURL.path) }
}

/// Transcript JSON written by the Python worker.
struct Transcript: Codable {
    struct Segment: Codable {
        var start: Double
        var end: Double
        var text: String
    }

    var language: String?
    var duration: Double
    var model: String?
    var segments: [Segment]
    var text: String

    /// Lines like "[12:34] text", used as input to the summary.
    var timestampedText: String {
        segments.map { "[\(Fmt.clock($0.start))] \($0.text)" }.joined(separator: "\n")
    }
}
