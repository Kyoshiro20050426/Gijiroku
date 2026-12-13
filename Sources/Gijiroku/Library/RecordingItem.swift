import Foundation

enum AudioSource: String, Codable, CaseIterable, Identifiable {
    case microphone, system, file
    var id: String { rawValue }

    var label: String {
        switch self {
        case .microphone: L("マイク")
        case .system: L("システム音声")
        case .file: L("ファイル")
        }
    }

    private var baseName: String {
        switch self {
        case .microphone: "mic"
        case .system: "system"
        case .file: "imported"
        }
    }

    /// The working copy on this Mac (16 kHz mono Float32 CAF).
    var fileName: String { baseName + ".caf" }
    /// The copy in the backup folder (lossless FLAC, about a third of the size).
    var backupFileName: String { baseName + ".flac" }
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
            case .recording: L("録音中")
            case .recorded: L("文字起こし待ち")
            case .transcribing: L("文字起こし中")
            case .transcribed: L("要約待ち")
            case .waitingPower: L("電源待ち")
            case .summarizing: L("要約中")
            case .done: L("完了")
            case .failed: L("エラー")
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
    /// Folder of the copy in the backup location.
    var backupPath: String?
    var backupStartedAt: Date?
    /// When every file of the backup was seen uploaded (or at once for a plain folder).
    var uploadConfirmedAt: Date?
    /// When the audio and transcript on this Mac were removed; they are read from the backup since.
    var localDataRemovedAt: Date?

    /// This recording's folder on this Mac. `meta.json` always stays here.
    var folder: URL { AppPaths.recordings.appendingPathComponent(id, isDirectory: true) }
    var backupFolder: URL? { backupPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }
    var isLocalDataRemoved: Bool { localDataRemovedAt != nil && backupFolder != nil }
    /// Where the audio and transcript live now.
    var dataFolder: URL { isLocalDataRemoved ? backupFolder! : folder }
    var trackURLs: [URL] {
        sources.map { dataFolder.appendingPathComponent(isLocalDataRemoved ? $0.backupFileName : $0.fileName) }
    }
    var transcriptURL: URL { dataFolder.appendingPathComponent("transcript.json") }
    var transcriptTextURL: URL { dataFolder.appendingPathComponent("transcript.txt") }
    var metaURL: URL { folder.appendingPathComponent("meta.json") }

    var displayTitle: String { title ?? L("録音 \(Fmt.listFormatter.string(from: createdAt))") }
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
